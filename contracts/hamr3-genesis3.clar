;; Thunder Hammer "Genesis Hammer" campaign (hamr3-genesis), 2026-12-12.
;; The first 1,000 distinct miners, in order of their FIRST HAMR block (counted from HAMR block #1, so existing miners count),
;; may claim for free: the title "Genesis Hammerer" and the "Genesis" hammer skin. Cosmetic only; hamr2-core never reads this.
;; Ranking is trustless: anyone (and every claim) advances a cursor over hamr2-core blocks in height order; a miner not seen
;; before gets the next rank. Ranking stops at 1,000. Nobody (not even the deployer) can assign, revoke, transfer or sell a rank
;; or a claim: there are no admin functions at all, and this contract never touches any token or STX.

(define-constant CAP u1000)
(define-constant ERR-NOT-ELIGIBLE (err u1601))
(define-constant ERR-ALREADY-CLAIMED (err u1602))
(define-constant ERR-BEHIND (err u1603))       ;; ranking cursor still behind the chain: call sync, then claim
(define-constant ERR-NOT-CLAIMED (err u1604))
;; one scan step per element: 50 blocks per sync / claim
(define-constant STEPS (list u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19 u20 u21 u22 u23 u24 u25
  u26 u27 u28 u29 u30 u31 u32 u33 u34 u35 u36 u37 u38 u39 u40 u41 u42 u43 u44 u45 u46 u47 u48 u49 u50))

(define-data-var cursor uint u0)   ;; last hamr2-core block height already ranked
(define-data-var ranked uint u0)   ;; distinct miners ranked so far (<= CAP)
(define-data-var claimed-count uint u0)

(define-map rank-of principal {rank: uint, first-block: uint})
(define-map miner-at-rank uint principal)
(define-map claims principal {rank: uint, at: uint, title: bool, skin: bool})

(define-private (core-height) (get height (contract-call? .hamr2-core get-mining-info)))

(define-private (scan-step (i uint) (acc {h: uint, top: uint}))
  (let ((h (+ (get h acc) u1)))
    (if (or (> h (get top acc)) (>= (var-get ranked) CAP))
      acc
      (begin
        (match (contract-call? .hamr2-core get-block h) b
          (let ((m (get miner b)))
            (if (is-none (map-get? rank-of m))
              (let ((r (+ (var-get ranked) u1)))
                (map-set rank-of m {rank: r, first-block: h})
                (map-set miner-at-rank r m)
                (var-set ranked r)
                (print {event: "genesis-rank", miner: m, rank: r, first-block: h})
                true)
              true))
          true)
        (merge acc {h: h})))))

(define-private (sync-inner)
  (let ((res (fold scan-step STEPS {h: (var-get cursor), top: (core-height)})))
    (var-set cursor (get h res))
    (get h res)))

;; anyone may advance the ranking; it only reads hamr2-core blocks
(define-public (sync) (ok (sync-inner)))

;; free claim by the miner's own signature; first scans up to 50 new blocks
(define-public (claim)
  (let ((who tx-sender) (cur (sync-inner)))
    (asserts! (is-none (map-get? claims who)) ERR-ALREADY-CLAIMED)
    (match (map-get? rank-of who) r
      (begin
        (map-set claims who {rank: (get rank r), at: stacks-block-height, title: true, skin: true})
        (var-set claimed-count (+ (var-get claimed-count) u1))
        (print {event: "genesis-claim", who: who, rank: (get rank r)})
        (ok {rank: (get rank r), first-block: (get first-block r)}))
      (if (and (< (var-get ranked) CAP) (< cur (core-height))) ERR-BEHIND ERR-NOT-ELIGIBLE))))

;; show / hide the title and the skin (the claim itself is permanent)
(define-public (equip (title bool) (skin bool))
  (let ((c (unwrap! (map-get? claims tx-sender) ERR-NOT-CLAIMED)))
    (map-set claims tx-sender (merge c {title: title, skin: skin}))
    (ok {title: title, skin: skin})))

;; ---------- read-only ----------
;; Kept cheap on purpose: every contract-call into hamr2-core loads its code (~21 KB of read_length) and Hiro caps read-only
;; calls at 200 KB, so blocks not yet ranked are previewed by the app with hamr2-core get-block calls, not here.
(define-read-only (get-status (who principal))
  (let ((top (core-height)) (r (map-get? rank-of who)))
    {cap: CAP, ranked: (var-get ranked), remaining: (- CAP (var-get ranked)), claimed: (var-get claimed-count),
     cursor: (var-get cursor), core-height: top, synced: (>= (var-get cursor) top),
     rank: (match r x (some (get rank x)) none), first-block: (match r x (some (get first-block x)) none),
     claim: (map-get? claims who)}))

(define-read-only (get-claim (who principal)) (map-get? claims who))
(define-read-only (get-rank (who principal)) (map-get? rank-of who))
(define-read-only (miner-at (rank uint)) (map-get? miner-at-rank rank))
(define-read-only (get-stats)
  {cap: CAP, ranked: (var-get ranked), claimed: (var-get claimed-count), cursor: (var-get cursor), core-height: (core-height)})
