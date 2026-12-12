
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
(map-set price-mine u2 u10000000000)   ;; 100 MINE
(map-set price-mine u3 u30000000000)   ;; 300 MINE
(map-set price-mine u4 u100000000000)  ;; 1000 MINE
(map-set price-mine u5 u300000000000)  ;; 3000 MINE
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
    (asserts! (is-none (map-get? hammer-of tx-sender)) ERR-ALREADY-CLAIMED)
    (try! (nft-mint? hammer id tx-sender))
    (var-set last-id id)
    (map-set hammer-of tx-sender id)
    (map-set level-of id u1)
    (map-set player-at id tx-sender)
    (map-set claimed-at tx-sender stacks-block-height)
    (print {event: "hammer-claim", who: tx-sender, id: id})
    (ok id)))

(define-private (next-level-of (who principal))
  (let ((id (unwrap! (map-get? hammer-of who) ERR-NO-HAMMER))
        (lvl (default-to u1 (map-get? level-of id))))
    (asserts! (< lvl MAX-LEVEL) ERR-MAX-LEVEL)
    (ok {id: id, next: (+ lvl u1)})))

(define-public (upgrade-with-mine)
  (let ((n (try! (next-level-of tx-sender)))
        (price (unwrap! (map-get? price-mine (get next n)) ERR-BAD-PARAM)))
    (try! (contract-call? .mine-token-v2 transfer price tx-sender (var-get dev-wallet) none))
    (map-set level-of (get id n) (get next n))
    (print {event: "hammer-upgrade", who: tx-sender, level: (get next n), paid-mine: price, to: (var-get dev-wallet)})
    (ok (get next n))))

(define-public (upgrade-with-stx)
  (let ((n (try! (next-level-of tx-sender)))
        (price (unwrap! (map-get? price-stx (get next n)) ERR-BAD-PARAM)))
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
    (asserts! (is-eq tx-sender OWNER) ERR-NOT-AUTHORIZED)
    (print {event: "dev-wallet", wallet: w})
    (ok (var-set dev-wallet w))))
(define-public (set-multiplier (lvl uint) (m uint))
  (begin
    (asserts! (is-eq tx-sender OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= lvl u1) (<= lvl MAX-LEVEL) (>= m u100) (<= m u1000)) ERR-BAD-PARAM)
    (ok (map-set multiplier lvl m))))
(define-public (set-price (lvl uint) (mine-price uint) (stx-price uint))
  (begin
    (asserts! (is-eq tx-sender OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= lvl u2) (<= lvl MAX-LEVEL)) ERR-BAD-PARAM)
    (map-set price-mine lvl mine-price)
    (ok (map-set price-stx lvl stx-price))))
