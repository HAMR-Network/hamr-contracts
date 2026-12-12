;; Thunder Hammer hammer NFT, security release (hamr2-hammer), 2026-12-10.
;; Changes: buyers pass the price they saw (max-price / expect-price), emergency pause for new actions only,
;; owner checks use contract-caller. The owner can never move, burn or re-level anyone's hammer.

(impl-trait 'SP2PABAF9FTAJYNFZH93XENAJ8FVY99RRM50D2JG9.nft-trait.nft-trait)

(define-constant OWNER tx-sender)
(define-data-var dev-wallet principal tx-sender)
(define-constant MAX-LEVEL u5)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-ALREADY-CLAIMED (err u201))
(define-constant ERR-NO-HAMMER (err u202))
(define-constant ERR-MAX-LEVEL (err u203))
(define-constant ERR-SOULBOUND (err u204))
(define-constant ERR-BAD-PARAM (err u205))
(define-constant ERR-NO-SKIN (err u206))
(define-constant ERR-SKIN-OWNED (err u207))
(define-constant ERR-NOT-LISTED (err u208))
(define-constant ERR-NOT-SELLER (err u209))
(define-constant ERR-HAS-HAMMER (err u210))
(define-constant ERR-BUY-SELF (err u211))
(define-constant ERR-PRICE (err u212))
(define-constant ERR-NO-REFERRER (err u213))
(define-constant TRADE-FEE-BPS u500) ;; 5% of every hammer resale to the dev wallet
(define-constant ERR-PAUSED (err u214))
(define-constant ERR-PRICE-CHANGED (err u215))
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
;; emergency switch: stops new claims, upgrades, skin purchases, new listings and purchases. Cancelling a listing and switching skins always work.
(define-data-var paused bool false)
(define-read-only (is-paused) (var-get paused))

(define-non-fungible-token hammer uint)
(define-data-var last-id uint u0)
(define-map hammer-of principal uint)
(define-map level-of uint uint)
(define-map player-at uint principal)
(define-map claimed-at principal uint)

(define-map multiplier uint uint)
(map-set multiplier u1 u100)
(map-set multiplier u2 u150)
(map-set multiplier u3 u200)
(map-set multiplier u4 u300)
(map-set multiplier u5 u500)
(define-map price-mine uint uint)
(define-map price-stx uint uint)
(map-set price-mine u2 u10000000000)   ;; 100 HAMR
(map-set price-mine u3 u30000000000)   ;; 300 HAMR
(map-set price-mine u4 u100000000000)  ;; 1000 HAMR
(map-set price-mine u5 u300000000000)  ;; 3000 HAMR
(map-set price-stx u2 u10000000)       ;; 10 STX
(map-set price-stx u3 u30000000)       ;; 30 STX
(map-set price-stx u4 u100000000)      ;; 100 STX
(map-set price-stx u5 u300000000)      ;; 300 STX

;; ---------- SIP-009 ----------
(define-read-only (get-last-token-id) (ok (var-get last-id)))
(define-read-only (get-token-uri (id uint)) (ok none))
(define-read-only (get-owner (id uint)) (ok (nft-get-owner? hammer id)))
(define-public (transfer (id uint) (sender principal) (recipient principal))
  ERR-SOULBOUND)

(define-public (claim)
  (let ((id (+ (var-get last-id) u1)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (is-none (map-get? hammer-of tx-sender)) ERR-ALREADY-CLAIMED)
    (asserts! (contract-call? .mine-referral is-member tx-sender) ERR-NO-REFERRER)
    (try! (nft-mint? hammer id tx-sender))
    (var-set last-id id)
    (map-set hammer-of tx-sender id)
    (map-set level-of id u1)
    (map-set player-at id tx-sender)
    (map-insert claimed-at tx-sender stacks-block-height)
    (print {event: "hammer-claim", who: tx-sender, id: id})
    (ok id)))

(define-private (next-level-of (who principal))
  (let ((id (unwrap! (map-get? hammer-of who) ERR-NO-HAMMER))
        (lvl (default-to u1 (map-get? level-of id))))
    (asserts! (< lvl MAX-LEVEL) ERR-MAX-LEVEL)
    (ok {id: id, next: (+ lvl u1)})))

(define-public (upgrade-with-mine (max-price uint))
  (let ((n (try! (next-level-of tx-sender)))
        (price (unwrap! (map-get? price-mine (get next n)) ERR-BAD-PARAM)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (try! (contract-call? .hamr2-token transfer price tx-sender (var-get dev-wallet) none))
    (map-set level-of (get id n) (get next n))
    (print {event: "hammer-upgrade", who: tx-sender, level: (get next n), paid-mine: price, to: (var-get dev-wallet)})
    (ok (get next n))))

(define-public (upgrade-with-stx (max-price uint))
  (let ((n (try! (next-level-of tx-sender)))
        (price (unwrap! (map-get? price-stx (get next n)) ERR-BAD-PARAM)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (try! (stx-transfer? price tx-sender (var-get dev-wallet)))
    (map-set level-of (get id n) (get next n))
    (print {event: "hammer-upgrade", who: tx-sender, level: (get next n), paid-stx: price, to: (var-get dev-wallet)})
    (ok (get next n))))

(define-read-only (get-level (who principal))
  (match (map-get? hammer-of who) id (default-to u1 (map-get? level-of id)) u0))
(define-read-only (get-multiplier (who principal))
  (default-to u100 (map-get? multiplier (get-level who))))
(define-read-only (get-player (index uint)) (map-get? player-at index))
(define-read-only (get-player-count) (var-get last-id))
(define-read-only (get-claimed-at (who principal)) (map-get? claimed-at who))
(define-read-only (get-hammer-info (who principal))
  (let ((lvl (get-level who)))
    {level: lvl,
     id: (map-get? hammer-of who),
     multiplier: (get-multiplier who),
     next-price-mine: (map-get? price-mine (+ lvl u1)),
     next-price-stx: (map-get? price-stx (+ lvl u1))}))
(define-read-only (get-level-table)
  (list
    {level: u1, mult: (default-to u0 (map-get? multiplier u1)), mine: u0, stx: u0}
    {level: u2, mult: (default-to u0 (map-get? multiplier u2)), mine: (default-to u0 (map-get? price-mine u2)), stx: (default-to u0 (map-get? price-stx u2))}
    {level: u3, mult: (default-to u0 (map-get? multiplier u3)), mine: (default-to u0 (map-get? price-mine u3)), stx: (default-to u0 (map-get? price-stx u3))}
    {level: u4, mult: (default-to u0 (map-get? multiplier u4)), mine: (default-to u0 (map-get? price-mine u4)), stx: (default-to u0 (map-get? price-stx u4))}
    {level: u5, mult: (default-to u0 (map-get? multiplier u5)), mine: (default-to u0 (map-get? price-mine u5)), stx: (default-to u0 (map-get? price-stx u5))}))

(define-read-only (get-dev-wallet) (var-get dev-wallet))
(define-public (set-dev-wallet (w principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "dev-wallet", wallet: w})
    (ok (var-set dev-wallet w))))
(define-public (set-multiplier (lvl uint) (m uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= lvl u1) (<= lvl MAX-LEVEL) (>= m u100) (<= m u1000)) ERR-BAD-PARAM)
    (ok (map-set multiplier lvl m))))
(define-public (set-price (lvl uint) (mine-price uint) (stx-price uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= lvl u2) (<= lvl MAX-LEVEL)) ERR-BAD-PARAM)
    (map-set price-mine lvl mine-price)
    (ok (map-set price-stx lvl stx-price))))

;; ---------- skins: cosmetic only (no mining power), paid in STX, 100% to the dev wallet ----------
;; skins belong to the account (not the hammer) and stay with the account if the hammer is sold
(define-map skin-price uint uint)
(map-set skin-price u1 u5000000)   ;; lava   5 STX
(map-set skin-price u2 u5000000)   ;; frost  5 STX
(map-set skin-price u3 u8000000)   ;; neon   8 STX
(map-set skin-price u4 u12000000)  ;; dragon 12 STX
(define-map skin-owned {who: principal, skin: uint} bool)
(define-map active-skin principal uint)

(define-public (buy-skin (skin uint) (max-price uint))
  (let ((price (unwrap! (map-get? skin-price skin) ERR-NO-SKIN)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (asserts! (is-none (map-get? skin-owned {who: tx-sender, skin: skin})) ERR-SKIN-OWNED)
    (try! (stx-transfer? price tx-sender (var-get dev-wallet)))
    (map-set skin-owned {who: tx-sender, skin: skin} true)
    (map-set active-skin tx-sender skin)
    (print {event: "skin-buy", who: tx-sender, skin: skin, paid-stx: price, to: (var-get dev-wallet)})
    (ok skin)))

;; 0 = default look of the hammer level
(define-public (use-skin (skin uint))
  (begin
    (asserts! (or (is-eq skin u0) (is-some (map-get? skin-owned {who: tx-sender, skin: skin}))) ERR-NO-SKIN)
    (ok (map-set active-skin tx-sender skin))))

(define-read-only (get-skin (who principal)) (default-to u0 (map-get? active-skin who)))
(define-read-only (has-skin (who principal) (skin uint)) (is-some (map-get? skin-owned {who: who, skin: skin})))
(define-read-only (get-skin-table)
  (list {skin: u1, stx: (default-to u0 (map-get? skin-price u1))} {skin: u2, stx: (default-to u0 (map-get? skin-price u2))}
        {skin: u3, stx: (default-to u0 (map-get? skin-price u3))} {skin: u4, stx: (default-to u0 (map-get? skin-price u4))}))
(define-public (set-paused (on bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "paused", on: on})
    (ok (var-set paused on))))
(define-public (set-skin-price (skin uint) (price uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= skin u1) (<= skin u8) (> price u0)) ERR-BAD-PARAM)
    (ok (map-set skin-price skin price))))

;; ---------- hammer resale (only through this shop; SIP-009 transfer stays disabled so the 5% fee always applies) ----------
;; rule: one hammer per account. A buyer who already has a hammer must sell theirs first.
;; the seller ends up with no hammer (they may claim a new free Lv1 later).
;; cooldown: an account's activity start is its FIRST hammer / first block, so a fresh account that buys a hammer is in the new-account cooldown.
(define-map listing uint {seller: principal, price: uint, in-stx: bool})

(define-public (list-hammer (price uint) (in-stx bool))
  (let ((id (unwrap! (map-get? hammer-of tx-sender) ERR-NO-HAMMER)))
    (asserts! (> price u0) ERR-PRICE)
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (map-set listing id {seller: tx-sender, price: price, in-stx: in-stx})
    (print {event: "hammer-list", id: id, seller: tx-sender, price: price, in-stx: in-stx, level: (default-to u1 (map-get? level-of id))})
    (ok id)))

(define-public (cancel-listing)
  (let ((id (unwrap! (map-get? hammer-of tx-sender) ERR-NO-HAMMER)))
    (asserts! (is-some (map-get? listing id)) ERR-NOT-LISTED)
    (ok (map-delete listing id))))

(define-public (buy-hammer (id uint) (expect-price uint) (expect-stx bool))
  (let ((l (unwrap! (map-get? listing id) ERR-NOT-LISTED))
        (seller (get seller l))
        (buyer tx-sender)
        (price (get price l))
        (fee (/ (* price TRADE-FEE-BPS) u10000))
        (to-seller (- price fee)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (is-eq price expect-price) (is-eq (get in-stx l) expect-stx)) ERR-PRICE-CHANGED)
    (asserts! (not (is-eq buyer seller)) ERR-BUY-SELF)
    (asserts! (is-eq (map-get? hammer-of seller) (some id)) ERR-NOT-LISTED)
    (asserts! (is-none (map-get? hammer-of buyer)) ERR-HAS-HAMMER)
    (asserts! (contract-call? .mine-referral is-member buyer) ERR-NO-REFERRER)
    (if (get in-stx l)
      (begin
        (if (> fee u0) (try! (stx-transfer? fee buyer (var-get dev-wallet))) true)
        (try! (stx-transfer? to-seller buyer seller)))
      (begin
        (if (> fee u0) (try! (contract-call? .hamr2-token transfer fee buyer (var-get dev-wallet) none)) true)
        (try! (contract-call? .hamr2-token transfer to-seller buyer seller none))))
    (try! (nft-transfer? hammer id seller buyer))
    (map-delete listing id)
    (map-delete hammer-of seller)
    (map-set hammer-of buyer id)
    (map-set player-at id buyer)
    (map-insert claimed-at buyer stacks-block-height)
    (print {event: "hammer-sale", id: id, seller: seller, buyer: buyer, price: price, in-stx: (get in-stx l), fee: fee, to-seller: to-seller, dev: (var-get dev-wallet), level: (default-to u1 (map-get? level-of id))})
    (ok {fee: fee, to-seller: to-seller})))

(define-read-only (get-listing (id uint))
  (match (map-get? listing id) l
    (if (is-eq (map-get? hammer-of (get seller l)) (some id))
      (some (merge l {id: id, level: (default-to u1 (map-get? level-of id))}))
      none)
    none))
(define-read-only (get-trade-fee-bps) TRADE-FEE-BPS)
