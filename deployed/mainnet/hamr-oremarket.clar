;; Thunder Hammer ore market (hamr-oremarket). Player-to-player only: the project never sells ore.
;; Sell orders: the maker escrows ore here and asks a HAMR price per unit; any player buys any quantity of it.
;; Buy orders: the maker escrows HAMR here (qty x price + its 1% fee); any ore holder fills it directly.
;; The maker can cancel at any time (never paused) and gets the whole remaining escrow back.
;; Fee = the existing order-book rule: each side pays 1% of the trade value (in HAMR), half (0.5%) to the hamr-node
;; reward pool and half (0.5%) to the fee wallet. No burn (the existing order book has none); all ore that is SPENT in
;; the game is burned elsewhere (forge / repair / Lv6 / commissions).
;; Kinds: 1 iron, 2 gold, 3 crystal, 4 thunder, 5 meteorite, 6 ore6. Prices in HAMR base units (1e-8) per whole ore.
;; The owner can only pause new orders / fills. No function lets anyone but the maker or the counterparty it priced
;; touch escrow.

(define-constant FEE-BPS u100)
(define-constant ERR-NOT-AUTHORIZED (err u2200))
(define-constant ERR-PAUSED (err u2201))
(define-constant ERR-PARAM (err u2202))
(define-constant ERR-NO-ORDER (err u2203))
(define-constant ERR-NOT-MAKER (err u2204))
(define-constant ERR-QTY (err u2205))
(define-constant ERR-SELF (err u2206))
(define-constant ERR-PRICE (err u2207))
(define-constant ERR-NO-ORE (err u2208))

(define-data-var paused bool false)
(define-data-var last-id uint u0)
(define-map orders uint {maker: principal, kind: uint, buy: bool, price: uint, qty: uint, remaining: uint, escrow: uint, created: uint})
;; per-maker views (2026-12-13, read-only helpers for the App): escrow still open and an append-only index of order ids
(define-map open-ore {who: principal, kind: uint} uint)   ;; ore held in the maker's open sell orders
(define-map open-hamr principal uint)                     ;; HAMR held in the maker's open buy orders (incl. the 1% fee part)
(define-map maker-n principal uint)
(define-map maker-id {who: principal, i: uint} uint)
(define-constant IDX20 (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19))
(define-data-var volume uint u0)
(define-data-var fills uint u0)

(define-read-only (fee-of (v uint)) (/ (* v FEE-BPS) u10000))
(define-read-only (get-order (id uint)) (match (map-get? orders id) o (some (merge o {id: id})) none))
(define-read-only (get-last-id) (var-get last-id))
(define-read-only (get-stats) {last-id: (var-get last-id), volume: (var-get volume), fills: (var-get fills), paused: (var-get paused), fee-bps: FEE-BPS})
(define-private (fee-to) (contract-call? .hamr-burner get-fee-wallet))
(define-private (good-kind (k uint)) (and (>= k u1) (<= k u6)))
(define-private (ore-open (who principal) (kind uint)) (default-to u0 (map-get? open-ore {who: who, kind: kind})))
(define-private (hamr-open (who principal)) (default-to u0 (map-get? open-hamr who)))
(define-private (index-order (who principal) (id uint))
  (let ((n (default-to u0 (map-get? maker-n who)))) (map-set maker-id {who: who, i: n} id) (map-set maker-n who (+ n u1))))
;; what `who` has locked in open orders right now
(define-read-only (get-open (who principal))
  {iron: (ore-open who u1), gold: (ore-open who u2), crystal: (ore-open who u3), thunder: (ore-open who u4), hamr: (hamr-open who)})
;; `who`'s orders, 20 per page from index `start` (newest index = maker-count - 1); order is none once filled / cancelled
(define-private (my-row (k uint) (acc {who: principal, start: uint, out: (list 20 {i: uint, id: uint, order: (optional {maker: principal, kind: uint, buy: bool, price: uint, qty: uint, remaining: uint, escrow: uint, created: uint})})}))
  (let ((i (+ (get start acc) k)))
    (match (map-get? maker-id {who: (get who acc), i: i}) id
      (merge acc {out: (unwrap-panic (as-max-len? (append (get out acc) {i: i, id: id, order: (map-get? orders id)}) u20))})
      acc)))
(define-read-only (get-my-orders (who principal) (start uint))
  {count: (default-to u0 (map-get? maker-n who)), rows: (get out (fold my-row IDX20 {who: who, start: start, out: (list)}))})

;; ore leaving escrow (allowance names the exact ore token)
(define-private (ore-pay (kind uint) (amt uint) (to principal))
  (if (is-eq kind u1) (as-contract? ((with-ft .hamr-ore "iron" amt)) (try! (contract-call? .hamr-ore transfer kind amt tx-sender to)))
    (if (is-eq kind u2) (as-contract? ((with-ft .hamr-ore "gold" amt)) (try! (contract-call? .hamr-ore transfer kind amt tx-sender to)))
      (if (is-eq kind u3) (as-contract? ((with-ft .hamr-ore "crystal" amt)) (try! (contract-call? .hamr-ore transfer kind amt tx-sender to)))
        (if (is-eq kind u4) (as-contract? ((with-ft .hamr-ore "thunder" amt)) (try! (contract-call? .hamr-ore transfer kind amt tx-sender to)))
          (if (is-eq kind u5) (as-contract? ((with-ft .hamr-ore "meteorite" amt)) (try! (contract-call? .hamr-ore transfer kind amt tx-sender to)))
            (as-contract? ((with-ft .hamr-ore "ore6" amt)) (try! (contract-call? .hamr-ore transfer kind amt tx-sender to)))))))))
(define-private (h-pay (amt uint) (to principal))
  (if (is-eq amt u0) (ok true)
    (as-contract? ((with-ft .hamr-token "hamr" amt)) (try! (contract-call? .hamr-token transfer amt tx-sender to none)))))
;; fee f paid by tx-sender
(define-private (fee-send (f uint))
  (let ((n (/ f u2)) (d (- f (/ f u2))))
    (if (> n u0) (try! (contract-call? .hamr-node add-reward .hamr-token n)) true)
    (if (> d u0) (try! (contract-call? .hamr-token transfer d tx-sender (fee-to) none)) true)
    (ok true)))
;; fee f paid out of escrow held here
(define-private (fee-pay (f uint))
  (let ((n (/ f u2)) (d (- f (/ f u2))))
    (if (> n u0) (try! (as-contract? ((with-ft .hamr-token "hamr" n)) (try! (contract-call? .hamr-node add-reward .hamr-token n)))) true)
    (if (> d u0) (try! (h-pay d (fee-to))) true)
    (ok true)))

(define-public (place-sell (kind uint) (qty uint) (price uint))
  (let ((id (+ (var-get last-id) u1)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (good-kind kind) (> qty u0) (> price u0)) ERR-PARAM)
    (asserts! (> (fee-of (* qty price)) u0) ERR-PARAM)   ;; the order's 1% fee can't round to 0
    (asserts! (>= (contract-call? .hamr-ore balance-of tx-sender kind) qty) ERR-NO-ORE)
    (try! (contract-call? .hamr-ore transfer kind qty tx-sender current-contract))
    (map-set orders id {maker: tx-sender, kind: kind, buy: false, price: price, qty: qty, remaining: qty, escrow: qty, created: stacks-block-height})
    (map-set open-ore {who: tx-sender, kind: kind} (+ (ore-open tx-sender kind) qty))
    (index-order tx-sender id)
    (var-set last-id id)
    (print {event: "ore-order", id: id, maker: tx-sender, kind: kind, buy: false, price: price, qty: qty})
    (ok id)))

(define-public (place-buy (kind uint) (qty uint) (price uint))
  (let ((id (+ (var-get last-id) u1)) (v (* qty price)) (esc (+ (* qty price) (fee-of (* qty price)))))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (good-kind kind) (> qty u0) (> price u0)) ERR-PARAM)
    (asserts! (> (fee-of (* qty price)) u0) ERR-PARAM)   ;; the order's 1% fee can't round to 0
    (try! (contract-call? .hamr-token transfer esc tx-sender current-contract none))
    (map-set orders id {maker: tx-sender, kind: kind, buy: true, price: price, qty: qty, remaining: qty, escrow: esc, created: stacks-block-height})
    (map-set open-hamr tx-sender (+ (hamr-open tx-sender) esc))
    (index-order tx-sender id)
    (var-set last-id id)
    (print {event: "ore-order", id: id, maker: tx-sender, kind: kind, buy: true, price: price, qty: qty, escrow: esc})
    (ok id)))

;; never paused: whole remaining escrow back to the maker
(define-public (cancel (id uint))
  (let ((o (unwrap! (map-get? orders id) ERR-NO-ORDER)) (maker (get maker o)))
    (asserts! (is-eq maker tx-sender) ERR-NOT-MAKER)
    (map-delete orders id)
    (if (get buy o)
      (map-set open-hamr maker (- (hamr-open maker) (get escrow o)))
      (map-set open-ore {who: maker, kind: (get kind o)} (- (ore-open maker (get kind o)) (get escrow o))))
    (if (get buy o) (try! (h-pay (get escrow o) maker)) (try! (ore-pay (get kind o) (get escrow o) maker)))
    (print {event: "ore-cancel", id: id, maker: maker, refund: (get escrow o), buy: (get buy o)})
    (ok (get escrow o))))

;; taker fills `qty` of order `id` at its price (expect-price guards against a changed order)
(define-public (fill (id uint) (qty uint) (expect-price uint))
  (let ((o (unwrap! (map-get? orders id) ERR-NO-ORDER))
        (taker tx-sender) (maker (get maker o)) (kind (get kind o)) (price (get price o))
        (v (* qty price)) (f (fee-of (* qty price))))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (is-eq price expect-price) ERR-PRICE)
    (asserts! (and (> qty u0) (<= qty (get remaining o))) ERR-QTY)
    (asserts! (> f u0) ERR-QTY)   ;; every fill pays a non-zero 1% (no split-into-dust fee bypass)
    (asserts! (not (is-eq taker maker)) ERR-SELF)
    (let ((left (- (get remaining o) qty)))
      (if (get buy o)
        ;; buy order: taker sells ore to the maker; taker gets v - f from escrow; maker's f comes from escrow too
        (let ((esc-left (- (get escrow o) (+ v f))))
          (asserts! (>= (contract-call? .hamr-ore balance-of taker kind) qty) ERR-NO-ORE)
          (try! (contract-call? .hamr-ore transfer kind qty taker maker))
          (try! (h-pay (- v f) taker))
          (try! (fee-pay (+ f f)))
          (map-set open-hamr maker (- (hamr-open maker) (if (is-eq left u0) (get escrow o) (+ v f))))
          (if (is-eq left u0)
            (begin (map-delete orders id) (try! (h-pay esc-left maker)) true)
            (begin (map-set orders id (merge o {remaining: left, escrow: esc-left})) true)))
        ;; sell order: taker buys ore; pays v to the maker (minus maker fee) + both fees
        (begin
          (try! (contract-call? .hamr-token transfer (- v f) taker maker none))
          (try! (fee-send (+ f f)))
          (try! (ore-pay kind qty taker))
          (map-set open-ore {who: maker, kind: kind} (- (ore-open maker kind) qty))
          (if (is-eq left u0)
            (begin (map-delete orders id) true)
            (begin (map-set orders id (merge o {remaining: left, escrow: left})) true))))
      (var-set volume (+ (var-get volume) v))
      (var-set fills (+ (var-get fills) u1))
      (print {event: "ore-fill", id: id, taker: taker, maker: maker, kind: kind, buy-order: (get buy o), qty: qty, price: price, value: v, fee-each: f, left: left})
      (ok {qty: qty, value: v, fee-each: f, left: left}))))

(define-public (set-paused (on bool))
  (begin (asserts! (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))) ERR-NOT-AUTHORIZED) (ok (var-set paused on))))
