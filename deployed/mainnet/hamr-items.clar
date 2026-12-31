;; Thunder Hammer burn-only items (hamr-items): rename cards, colored chat bubble time, red packet covers.
;; Bought only with HAMR; 100% of the price is burned by the buyer's own signature (hamr-token.burn acts on tx-sender).
;; Nothing goes to the fee wallet. No custody, no minting. Gifts: the payer burns, another player receives.
;; Extension modules registered in hamr-admin (time-locked) may grant rename cards / bubble time (module-grant-*).
;; Pause only stops new purchases; using cards / switching covers always works.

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
(define-private (is-owner) (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))))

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
(define-map bubble-until principal uint)
(define-map cover-owned {who: principal, cover: uint} bool)
(define-map active-cover principal uint)
(define-data-var burned-total uint u0)
(define-map burned-by-item (string-ascii 8) uint)

(define-private (burn-pay (amount uint) (item (string-ascii 8)))
  (begin
    (try! (contract-call? .hamr-token burn amount))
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
  (let ((cur (default-to u0 (map-get? bubble-until to)))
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

;; extension modules only (hamr-admin registry, time-locked); qty / periods 1..MAX-QTY per call
(define-public (module-grant-cards (to principal) (qty uint))
  (begin
    (asserts! (contract-call? .hamr-admin is-module contract-caller) ERR-NOT-AUTHORIZED)
    (asserts! (and (> qty u0) (<= qty MAX-QTY)) ERR-BAD-PARAM)
    (print {event: "item-module-grant", item: "rename", module: contract-caller, to: to, qty: qty})
    (ok (give-cards to qty))))
(define-public (module-grant-bubble (to principal) (periods uint))
  (begin
    (asserts! (contract-call? .hamr-admin is-module contract-caller) ERR-NOT-AUTHORIZED)
    (asserts! (and (> periods u0) (<= periods MAX-QTY)) ERR-BAD-PARAM)
    (print {event: "item-module-grant", item: "bubble", module: contract-caller, to: to, periods: periods})
    (ok (give-bubble to periods))))

;; spends one card; the chat server applies one nickname change per card used (see BURN-SPEC)
(define-public (use-rename-card)
  (let ((cur (default-to {owned: u0, used: u0} (map-get? rename-cards tx-sender))))
    (asserts! (> (get owned cur) u0) ERR-NO-CARD)
    (map-set rename-cards tx-sender {owned: (- (get owned cur) u1), used: (+ (get used cur) u1)})
    (print {event: "rename-card-used", who: tx-sender, used: (+ (get used cur) u1)})
    (ok (+ (get used cur) u1))))

(define-public (buy-bubble (periods uint) (max-unit-price uint))
  (let ((p (var-get bubble-price))
        (total (* p periods))
        (cur (default-to u0 (map-get? bubble-until tx-sender)))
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
    (asserts! (is-none (map-get? cover-owned {who: tx-sender, cover: cover})) ERR-COVER-OWNED)
    (try! (burn-pay p "cover"))
    (map-set cover-owned {who: tx-sender, cover: cover} true)
    (map-set active-cover tx-sender cover)
    (print {event: "item-buy", item: "cover", who: tx-sender, cover: cover, burned: p})
    (ok cover)))

(define-public (use-cover (cover uint))
  (begin
    (asserts! (or (is-eq cover u0) (is-some (map-get? cover-owned {who: tx-sender, cover: cover}))) ERR-NO-COVER)
    (ok (map-set active-cover tx-sender cover))))

;; ---------- read-only ----------
(define-read-only (get-items (who principal))
  (let ((rc (default-to {owned: u0, used: u0} (map-get? rename-cards who)))
        (bu (default-to u0 (map-get? bubble-until who))))
    {rename-owned: (get owned rc), rename-used: (get used rc),
     bubble-until: bu, bubble-active: (> bu burn-block-height), burn-height: burn-block-height,
     active-cover: (default-to u0 (map-get? active-cover who))}))
(define-read-only (has-cover (who principal) (cover uint)) (is-some (map-get? cover-owned {who: who, cover: cover})))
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
