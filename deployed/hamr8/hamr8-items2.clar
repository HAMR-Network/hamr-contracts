;; Thunder Hammer burn-only items on the live set (hamr8-items2), testnet, 2026-12-15.
;; Same items, prices, gifts and rules as hamr8-items. New: what players already own on the earlier items contracts
;; (hamr3-items, hamr5-items, hamr8-items) keeps counting here, read live from those contracts (nothing is copied, nothing
;; on them is touched or paused):
;;   rename cards : cards left there count as cards here. Using one here spends this contract's own cards first, then the
;;                  earlier ones (counted in legacy-used); a card used directly on an earlier contract also stops counting,
;;                  so a card can never be used twice.
;;   color bubble : active until the latest of this contract's and the earlier contracts' end heights.
;;   covers       : a cover owned on any earlier contract is owned here; use-cover accepts it.
;; get-items rename-used = cards used through THIS contract; rename-used-all = nickname changes owed across ALL items
;; contracts (the chat server reads only this one): cards used here from this contract's own stock, plus earlier-contract
;; card uses (made there directly or through here) capped at the number of earlier cards ever bought, so an earlier card
;; spent through here and then again directly on its own contract still counts once.
;; hamr8-pool's treasury gifts still land on hamr8-items and show up here the same way.
;; Bought only with HAMR, and 100% of the price is burned by the buyer's own signature (hamr8-token.burn acts on
;; tx-sender), so total-burned and burned-by count it. Nothing goes to the dev wallet. No custody, no minting.
;; Pause only stops new purchases; using cards / switching covers always works.

(define-constant OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u1200))
(define-constant ERR-PAUSED (err u1201))
(define-constant ERR-BAD-PARAM (err u1202))
(define-constant ERR-PRICE-CHANGED (err u1203))
(define-constant ERR-NO-CARD (err u1204))
(define-constant ERR-NO-COVER (err u1205))
(define-constant ERR-COVER-OWNED (err u1206))
(define-constant MAX-PRICE u10000000000) ;; any single price is capped at 100 HAMR
(define-constant MAX-QTY u10)
(define-constant MAX-COVER u32)

(define-data-var paused bool false)
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))

;; prices (8 decimals), defaults; change with set-prices / set-cover
(define-data-var rename-price uint u200000000)    ;; 2 HAMR per card
(define-data-var bubble-price uint u300000000)    ;; 3 HAMR per period
(define-data-var bubble-period uint u1008)        ;; burn blocks per period (~7 days at ~10 min)
(define-map cover-price uint uint)
(map-set cover-price u1 u500000000)  ;; 5 HAMR
(map-set cover-price u2 u500000000)  ;; 5 HAMR
(map-set cover-price u3 u800000000)  ;; 8 HAMR
(map-set cover-price u4 u1000000000) ;; 10 HAMR

(define-map rename-cards principal {owned: uint, used: uint})
(define-map legacy-used principal uint) ;; earlier-contract cards spent through this contract
(define-map bubble-until principal uint)
(define-map cover-owned {who: principal, cover: uint} bool)
(define-map active-cover principal uint)
(define-data-var burned-total uint u0)
(define-map burned-by-item (string-ascii 8) uint)

(define-private (burn-pay (amount uint) (item (string-ascii 8)))
  (begin
    (try! (contract-call? .hamr8-token burn amount))
    (var-set burned-total (+ (var-get burned-total) amount))
    (map-set burned-by-item item (+ amount (default-to u0 (map-get? burned-by-item item))))
    (ok true)))

(define-public (buy-rename-cards (qty uint) (max-unit-price uint))
  (let ((p (var-get rename-price))
        (cur (default-to {owned: u0, used: u0} (map-get? rename-cards tx-sender)))
        (total (* p qty)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (> qty u0) (<= qty MAX-QTY)) ERR-BAD-PARAM)
    (asserts! (<= p max-unit-price) ERR-PRICE-CHANGED)
    (try! (burn-pay total "rename"))
    (map-set rename-cards tx-sender (merge cur {owned: (+ (get owned cur) qty)}))
    (print {event: "item-buy", item: "rename", who: tx-sender, qty: qty, burned: total})
    (ok (+ (get owned cur) qty))))

(define-private (give-cards (to principal) (qty uint))
  (let ((cur (default-to {owned: u0, used: u0} (map-get? rename-cards to))))
    (map-set rename-cards to (merge cur {owned: (+ (get owned cur) qty)}))
    (+ (get owned cur) qty)))
(define-private (give-bubble (to principal) (periods uint))
  (let ((cur (max2 (default-to u0 (map-get? bubble-until to)) (legacy-bubble to)))
        (from (if (> cur burn-block-height) cur burn-block-height))
        (until (+ from (* periods (var-get bubble-period)))))
    (map-set bubble-until to until)
    until))

;; gifts: tx-sender pays (100% burned by tx-sender), `to` receives
(define-public (gift-rename-cards (to principal) (qty uint) (max-unit-price uint))
  (let ((p (var-get rename-price)) (total (* p qty)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (> qty u0) (<= qty MAX-QTY)) ERR-BAD-PARAM)
    (asserts! (<= p max-unit-price) ERR-PRICE-CHANGED)
    (try! (burn-pay total "rename"))
    (print {event: "item-gift", item: "rename", from: tx-sender, to: to, qty: qty, burned: total})
    (ok {owned: (give-cards to qty), burned: total})))
(define-public (gift-bubble (to principal) (periods uint) (max-unit-price uint))
  (let ((p (var-get bubble-price)) (total (* p periods)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (> periods u0) (<= periods MAX-QTY)) ERR-BAD-PARAM)
    (asserts! (<= p max-unit-price) ERR-PRICE-CHANGED)
    (try! (burn-pay total "bubble"))
    (print {event: "item-gift", item: "bubble", from: tx-sender, to: to, periods: periods, burned: total})
    (ok {until: (give-bubble to periods), burned: total})))
(define-read-only (get-prices) {rename: (var-get rename-price), bubble: (var-get bubble-price)})

;; ---------- earlier items contracts (read-only) ----------
(define-private (old-left (who principal))
  (+ (get rename-owned (contract-call? .hamr3-items get-items who))
     (get rename-owned (contract-call? .hamr5-items get-items who))
     (get rename-owned (contract-call? .hamr8-items get-items who))))
(define-read-only (legacy-cards (who principal))
  (let ((l (old-left who)) (u (default-to u0 (map-get? legacy-used who))))
    (if (> l u) (- l u) u0)))
(define-private (max2 (a uint) (b uint)) (if (> a b) a b))
(define-read-only (legacy-bubble (who principal))
  (max2 (get bubble-until (contract-call? .hamr3-items get-items who))
        (max2 (get bubble-until (contract-call? .hamr5-items get-items who))
              (get bubble-until (contract-call? .hamr8-items get-items who)))))
(define-read-only (legacy-cover (who principal) (cover uint))
  (or (contract-call? .hamr8-items has-cover who cover)
      (contract-call? .hamr5-items has-cover who cover)
      (contract-call? .hamr3-items has-cover who cover)))
(define-private (legacy-active-cover (who principal))
  (let ((a8 (get active-cover (contract-call? .hamr8-items get-items who))))
    (if (> a8 u0) a8
      (let ((a5 (get active-cover (contract-call? .hamr5-items get-items who))))
        (if (> a5 u0) a5 (get active-cover (contract-call? .hamr3-items get-items who)))))))

;; nickname changes owed in total (see header)
(define-private (old-stat (who principal))
  (let ((a (contract-call? .hamr3-items get-items who)) (b (contract-call? .hamr5-items get-items who)) (c (contract-call? .hamr8-items get-items who)))
    {left: (+ (get rename-owned a) (get rename-owned b) (get rename-owned c)),
     used: (+ (get rename-used a) (get rename-used b) (get rename-used c))}))
(define-read-only (rename-used-all (who principal))
  (let ((o (old-stat who)) (lu (default-to u0 (map-get? legacy-used who)))
        (here (get used (default-to {owned: u0, used: u0} (map-get? rename-cards who))))
        (old-total (+ (get left o) (get used o)))
        (old-uses (+ (get used o) lu)))
    (+ (- here lu) (if (< old-uses old-total) old-uses old-total))))

;; spends one card (this contract's own first, then an earlier contract's); the chat server applies one nickname change
;; per card used (see BURN-SPEC)
(define-public (use-rename-card)
  (let ((cur (default-to {owned: u0, used: u0} (map-get? rename-cards tx-sender))))
    (if (> (get owned cur) u0)
      (map-set rename-cards tx-sender {owned: (- (get owned cur) u1), used: (+ (get used cur) u1)})
      (begin
        (asserts! (> (legacy-cards tx-sender) u0) ERR-NO-CARD)
        (map-set legacy-used tx-sender (+ u1 (default-to u0 (map-get? legacy-used tx-sender))))
        (map-set rename-cards tx-sender {owned: u0, used: (+ (get used cur) u1)})))
    (print {event: "rename-card-used", who: tx-sender, used: (+ (get used cur) u1)})
    (ok (+ (get used cur) u1))))

(define-public (buy-bubble (periods uint) (max-unit-price uint))
  (let ((p (var-get bubble-price))
        (total (* p periods))
        (cur (max2 (default-to u0 (map-get? bubble-until tx-sender)) (legacy-bubble tx-sender)))
        (from (if (> cur burn-block-height) cur burn-block-height))
        (until (+ from (* periods (var-get bubble-period)))))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (> periods u0) (<= periods MAX-QTY)) ERR-BAD-PARAM)
    (asserts! (<= p max-unit-price) ERR-PRICE-CHANGED)
    (try! (burn-pay total "bubble"))
    (map-set bubble-until tx-sender until)
    (print {event: "item-buy", item: "bubble", who: tx-sender, periods: periods, burned: total, until: until})
    (ok until)))

(define-public (buy-cover (cover uint) (max-price uint))
  (let ((p (unwrap! (map-get? cover-price cover) ERR-NO-COVER)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= p max-price) ERR-PRICE-CHANGED)
    (asserts! (not (has-cover tx-sender cover)) ERR-COVER-OWNED)
    (try! (burn-pay p "cover"))
    (map-set cover-owned {who: tx-sender, cover: cover} true)
    (map-set active-cover tx-sender cover)
    (print {event: "item-buy", item: "cover", who: tx-sender, cover: cover, burned: p})
    (ok cover)))

(define-public (use-cover (cover uint))
  (begin
    (asserts! (or (is-eq cover u0) (has-cover tx-sender cover)) ERR-NO-COVER)
    (ok (map-set active-cover tx-sender cover))))

;; ---------- read-only ----------
(define-read-only (get-items (who principal))
  (let ((rc (default-to {owned: u0, used: u0} (map-get? rename-cards who)))
        (lu (default-to u0 (map-get? legacy-used who)))
        (i3 (contract-call? .hamr3-items get-items who))
        (i5 (contract-call? .hamr5-items get-items who))
        (i8 (contract-call? .hamr8-items get-items who))
        (left (+ (get rename-owned i3) (get rename-owned i5) (get rename-owned i8)))
        (oused (+ (get rename-used i3) (get rename-used i5) (get rename-used i8)))
        (ouses (+ oused lu))
        (bu (max2 (default-to u0 (map-get? bubble-until who))
                  (max2 (get bubble-until i3) (max2 (get bubble-until i5) (get bubble-until i8))))))
    {rename-owned: (+ (get owned rc) (if (> left lu) (- left lu) u0)), rename-used: (get used rc),
     rename-used-all: (+ (- (get used rc) lu) (if (< ouses (+ left oused)) ouses (+ left oused))),
     bubble-until: bu, bubble-active: (> bu burn-block-height), burn-height: burn-block-height,
     active-cover: (match (map-get? active-cover who) c c
                     (if (> (get active-cover i8) u0) (get active-cover i8)
                       (if (> (get active-cover i5) u0) (get active-cover i5) (get active-cover i3))))}))
(define-read-only (has-cover (who principal) (cover uint))
  (or (is-some (map-get? cover-owned {who: who, cover: cover})) (legacy-cover who cover)))
(define-read-only (get-cover-price (cover uint)) (map-get? cover-price cover))
(define-read-only (get-catalog)
  {rename-price: (var-get rename-price), bubble-price: (var-get bubble-price), bubble-period: (var-get bubble-period),
   covers: (list {cover: u1, price: (default-to u0 (map-get? cover-price u1))} {cover: u2, price: (default-to u0 (map-get? cover-price u2))}
                 {cover: u3, price: (default-to u0 (map-get? cover-price u3))} {cover: u4, price: (default-to u0 (map-get? cover-price u4))}
                 {cover: u5, price: (default-to u0 (map-get? cover-price u5))} {cover: u6, price: (default-to u0 (map-get? cover-price u6))}
                 {cover: u7, price: (default-to u0 (map-get? cover-price u7))} {cover: u8, price: (default-to u0 (map-get? cover-price u8))}),
   paused: (var-get paused)})
(define-read-only (get-burn-stats)
  {total: (var-get burned-total),
   rename: (default-to u0 (map-get? burned-by-item "rename")),
   bubble: (default-to u0 (map-get? burned-by-item "bubble")),
   cover: (default-to u0 (map-get? burned-by-item "cover"))})

;; ---------- admin: prices and pause only ----------
(define-public (set-prices (rename uint) (bubble uint) (period uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (> rename u0) (<= rename MAX-PRICE) (> bubble u0) (<= bubble MAX-PRICE) (>= period u6) (<= period u52560)) ERR-BAD-PARAM)
    (var-set rename-price rename) (var-set bubble-price bubble) (var-set bubble-period period)
    (print {event: "items-prices", rename: rename, bubble: bubble, period: period})
    (ok true)))
(define-public (set-cover (cover uint) (price uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= cover u1) (<= cover MAX-COVER) (> price u0) (<= price MAX-PRICE)) ERR-BAD-PARAM)
    (print {event: "items-cover", cover: cover, price: price})
    (ok (map-set cover-price cover price))))
(define-read-only (is-paused) (var-get paused))
(define-public (set-paused (on bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "items-paused", on: on})
    (ok (var-set paused on))))
