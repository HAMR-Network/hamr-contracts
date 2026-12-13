;; Thunder Hammer skins paid in HAMR only (hamr3-skins), 2026-12-11.
;; hamr2-hammer is NOT redeployed (hamr2-core reads it). Its STX skin path (buy-skin) can't be removed, so the deployer
;; parks its prices above the total STX supply (hamr2-hammer.set-skin-price) and new skins are sold here, HAMR only:
;;   50% burned by the buyer's own signature (hamr2-token.burn acts on tx-sender -> counted in total-burned)
;;   50% sent by the buyer straight to the dev wallet (= hamr3-burner's dev-wallet)
;; Skins are cosmetic only (hamr2-core never reads them). Ownership = owned here OR owned on hamr2-hammer, so players who
;; bought a skin with STX keep it. This contract never holds, moves or burns anything the player did not sign for in
;; that same call. No minting. Pause only stops new purchases; switching skins always works.

(define-constant OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u1300))
(define-constant ERR-PAUSED (err u1301))
(define-constant ERR-BAD-PARAM (err u1302))
(define-constant ERR-PRICE-CHANGED (err u1303))
(define-constant ERR-NO-SKIN (err u1304))
(define-constant ERR-SKIN-OWNED (err u1305))
(define-constant MAX-SKIN u8)
(define-constant MAX-PRICE u100000000000) ;; any skin is capped at 1,000 HAMR
(define-constant BURN-BPS u5000)

(define-data-var paused bool false)
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))

;; HAMR prices (8 decimals); change with set-skin-price. Roughly the old STX prices at the hamr3-market rate of 2026-12-11.
(define-map skin-price uint uint)
(map-set skin-price u1 u1200000000)  ;; lava   12 HAMR (was 5 STX)
(map-set skin-price u2 u1200000000)  ;; frost  12 HAMR (was 5 STX)
(map-set skin-price u3 u2000000000)  ;; neon   20 HAMR (was 8 STX)
(map-set skin-price u4 u3000000000)  ;; dragon 30 HAMR (was 12 STX)

(define-map skin-owned {who: principal, skin: uint} bool)
(define-map active-skin principal uint)
(define-data-var burned-total uint u0)
(define-data-var dev-total uint u0)
(define-data-var sold uint u0)

(define-read-only (has-skin (who principal) (skin uint))
  (or (is-some (map-get? skin-owned {who: who, skin: skin}))
      (contract-call? .hamr2-hammer has-skin who skin)))
(define-read-only (owned-here (who principal) (skin uint)) (is-some (map-get? skin-owned {who: who, skin: skin})))

(define-public (buy-skin-with-hamr (skin uint) (max-price uint))
  (let ((price (unwrap! (map-get? skin-price skin) ERR-NO-SKIN))
        (burn (- price (/ price u2)))
        (dev (/ price u2))
        (wallet (contract-call? .hamr3-burner get-dev-wallet)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (asserts! (not (has-skin tx-sender skin)) ERR-SKIN-OWNED)
    (try! (contract-call? .hamr2-token burn burn))
    (if (> dev u0) (try! (contract-call? .hamr2-token transfer dev tx-sender wallet none)) true)
    (map-set skin-owned {who: tx-sender, skin: skin} true)
    (map-set active-skin tx-sender skin)
    (var-set burned-total (+ (var-get burned-total) burn))
    (var-set dev-total (+ (var-get dev-total) dev))
    (var-set sold (+ (var-get sold) u1))
    (print {event: "skin-buy-hamr", who: tx-sender, skin: skin, paid: price, burned: burn, dev: dev, to: wallet})
    (ok {skin: skin, paid: price, burned: burn, dev: dev})))

;; 0 = default look. A skin owned on hamr2-hammer (or 0) is also set there so old clients stay in sync.
(define-public (use-skin (skin uint))
  (begin
    (asserts! (or (is-eq skin u0) (has-skin tx-sender skin)) ERR-NO-SKIN)
    (if (or (is-eq skin u0) (contract-call? .hamr2-hammer has-skin tx-sender skin))
      (try! (contract-call? .hamr2-hammer use-skin skin))
      true)
    (ok (map-set active-skin tx-sender skin))))

;; skin to draw: the one picked here; if never picked here, the one picked on hamr2-hammer
(define-read-only (get-skin (who principal))
  (match (map-get? active-skin who) s s (contract-call? .hamr2-hammer get-skin who)))
(define-read-only (get-skin-price (skin uint)) (map-get? skin-price skin))
(define-private (row (s uint))
  {skin: s, hamr: (default-to u0 (map-get? skin-price s))})
(define-read-only (get-skin-table)
  (map row (list u1 u2 u3 u4 u5 u6 u7 u8)))
(define-read-only (get-owned (who principal))
  {s1: (has-skin who u1), s2: (has-skin who u2), s3: (has-skin who u3), s4: (has-skin who u4),
   s5: (has-skin who u5), s6: (has-skin who u6), s7: (has-skin who u7), s8: (has-skin who u8), active: (get-skin who)})
(define-read-only (get-stats)
  {burned: (var-get burned-total), dev: (var-get dev-total), sold: (var-get sold), burn-bps: BURN-BPS,
   dev-wallet: (contract-call? .hamr3-burner get-dev-wallet), paused: (var-get paused)})

;; ---------- admin: prices and pause only ----------
(define-public (set-skin-price (skin uint) (price uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= skin u1) (<= skin MAX-SKIN) (> price u0) (<= price MAX-PRICE)) ERR-BAD-PARAM)
    (print {event: "skin-price", skin: skin, price: price})
    (ok (map-set skin-price skin price))))
(define-read-only (is-paused) (var-get paused))
(define-public (set-paused (on bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "skins-paused", on: on})
    (ok (var-set paused on))))
