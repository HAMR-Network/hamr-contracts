;; hamr7-chat (v5, 2026-12-13; was hamr5): hamr3-chat redeployed on the v4 token (hamr7-token) and v4 core/hammer/burner; logic unchanged.
;; Thunder Hammer paid chat promos (hamr7-chat), 2026-12-12.
;;   kind 1 = horn (loudspeaker): the message is highlighted in the group and shown as a banner across the app for a short time
;;   kind 2 = pin  (pinned): the message is pinned at the top of the group chat for 1 hour
;; The buyer pays in HAMR and 100% is burned by the buyer's own signature (hamr2-token.burn acts on tx-sender, so it
;; counts in total-burned and burned-by). Nothing goes to the dev wallet. No custody, no minting, no admin access to funds.
;; The purchase is bound to the message text: msg-hash = sha256(utf-8 text). The chat Worker shows the horn / pin only
;; after it has read this transaction on-chain (success, this contract, function buy, sender = poster, hash = sha256(text)),
;; and each receipt id can be used once.
;; Pause only stops new purchases. The owner can only change prices (capped at 100 HAMR) and pause.

(define-constant OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u1400))
(define-constant ERR-PAUSED (err u1401))
(define-constant ERR-BAD-PARAM (err u1402))
(define-constant ERR-PRICE-CHANGED (err u1403))
(define-constant MAX-PRICE u10000000000) ;; any price is capped at 100 HAMR
(define-constant KIND-HORN u1)
(define-constant KIND-PIN u2)

(define-data-var paused bool false)
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))

(define-data-var horn-price uint u500000000) ;; 5 HAMR
(define-data-var pin-price uint u300000000)  ;; 3 HAMR
(define-data-var last-id uint u0)
(define-data-var burned-total uint u0)
(define-map burned-by-kind uint uint)
(define-map receipts uint {who: principal, kind: uint, hash: (buff 32), price: uint, time: uint})

(define-read-only (price-of (kind uint))
  (if (is-eq kind KIND-HORN) (some (var-get horn-price)) (if (is-eq kind KIND-PIN) (some (var-get pin-price)) none)))

(define-public (buy (kind uint) (msg-hash (buff 32)) (max-price uint))
  (let ((price (unwrap! (price-of kind) ERR-BAD-PARAM))
        (id (+ (var-get last-id) u1)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (try! (contract-call? .hamr7-token burn price))
    (map-set receipts id {who: tx-sender, kind: kind, hash: msg-hash, price: price, time: stacks-block-time})
    (var-set last-id id)
    (var-set burned-total (+ (var-get burned-total) price))
    (map-set burned-by-kind kind (+ price (default-to u0 (map-get? burned-by-kind kind))))
    (print {event: "chat-promo", id: id, who: tx-sender, kind: kind, hash: msg-hash, burned: price})
    (ok {id: id, kind: kind, burned: price})))

;; ---------- read-only ----------
(define-read-only (get-receipt (id uint)) (map-get? receipts id))
(define-read-only (get-config)
  {horn-price: (var-get horn-price), pin-price: (var-get pin-price), paused: (var-get paused), last-id: (var-get last-id),
   burned: (var-get burned-total), burned-horn: (default-to u0 (map-get? burned-by-kind KIND-HORN)),
   burned-pin: (default-to u0 (map-get? burned-by-kind KIND-PIN))})
(define-read-only (is-paused) (var-get paused))

;; ---------- admin: prices and pause only ----------
(define-public (set-prices (horn uint) (pin uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (> horn u0) (<= horn MAX-PRICE) (> pin u0) (<= pin MAX-PRICE)) ERR-BAD-PARAM)
    (var-set horn-price horn) (var-set pin-price pin)
    (print {event: "chat-prices", horn: horn, pin: pin})
    (ok true)))
(define-public (set-paused (on bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "chat-paused", on: on})
    (ok (var-set paused on))))
