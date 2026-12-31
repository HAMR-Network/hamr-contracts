;; Thunder Hammer "Genesis Hammer" (hamr-genesis).
;; The first 1,000 distinct miners, in order of their FIRST claim of mined HAMR on hamr-claim, may claim for free the title
;; "Genesis Hammerer" and the "Genesis" hammer skin. Cosmetic only; no core / token / hammer contract reads this.
;; Ranks come from a trustless cursor over hamr-claim's first-claim order (anyone may advance it with sync; a height with
;; no block stops the scan, so the cursor never runs ahead of the chain). The cap of 1,000 is fixed.
;; One-time carry-over (owner, before seal-import, at most IMPORT-CAP rows, nothing after the seal): the ranks and claims of
;; the earlier campaign, each with its rank number (ranks only go up, each miner once, within the cap of 1,000) and its
;; title / skin on-off. New ranks continue after the carried ones.
;; Apart from that import nobody (not even the deployer) can assign, revoke, transfer or sell a rank or a claim, and this
;; contract never touches any token or STX.

(define-constant CAP u1000)
(define-constant SCAN-FROM u0)             ;; the first block this contract scans is SCAN-FROM + 1
(define-constant ERR-NOT-ELIGIBLE (err u1601))
(define-constant ERR-ALREADY-CLAIMED (err u1602))
(define-constant ERR-BEHIND (err u1603))   ;; ranking cursor still behind the chain: call sync, then claim
(define-constant ERR-NOT-CLAIMED (err u1604))
(define-constant ERR-NOT-AUTHORIZED (err u1605))
(define-constant ERR-SEALED (err u1606))      ;; import sealed, or its cap used up
(define-constant ERR-BAD-ROW (err u1607))     ;; rank not above the last one / above CAP, miner already ranked, or title/skin without a claim
(define-constant IMPORT-CAP u1000) ;; @CFG max carried ranks
;; one scan step per element: up to 200 blocks per sync / claim
(define-constant STEPS (list u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19 u20 u21 u22 u23 u24 u25 u26 u27 u28 u29 u30 u31 u32 u33 u34 u35 u36 u37 u38 u39 u40 u41 u42 u43 u44 u45 u46 u47 u48 u49 u50 u51 u52 u53 u54 u55 u56 u57 u58 u59 u60 u61 u62 u63 u64 u65 u66 u67 u68 u69 u70 u71 u72 u73 u74 u75 u76 u77 u78 u79 u80 u81 u82 u83 u84 u85 u86 u87 u88 u89 u90 u91 u92 u93 u94 u95 u96 u97 u98 u99 u100 u101 u102 u103 u104 u105 u106 u107 u108 u109 u110 u111 u112 u113 u114 u115 u116 u117 u118 u119 u120 u121 u122 u123 u124 u125 u126 u127 u128 u129 u130 u131 u132 u133 u134 u135 u136 u137 u138 u139 u140 u141 u142 u143 u144 u145 u146 u147 u148 u149 u150 u151 u152 u153 u154 u155 u156 u157 u158 u159 u160 u161 u162 u163 u164 u165 u166 u167 u168 u169 u170 u171 u172 u173 u174 u175 u176 u177 u178 u179 u180 u181 u182 u183 u184 u185 u186 u187 u188 u189 u190 u191 u192 u193 u194 u195 u196 u197 u198 u199 u200))

(define-data-var cursor uint SCAN-FROM)    ;; last block height already ranked
(define-data-var ranked uint u0)           ;; distinct miners ranked so far (<= CAP)
(define-data-var claimed-count uint u0)

(define-map rank-of principal {rank: uint, first-block: uint})
(define-map miner-at-rank uint principal)
(define-map claims principal {rank: uint, at: uint, title: bool, skin: bool})
(define-data-var carried-ranks uint u0)
(define-data-var carried-claims uint u0)
(define-data-var import-sealed bool false)
(define-private (is-owner) (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))))

;; ---------- one-time carry-over (owner, before seal) ----------
(define-private (carry-one (r {who: principal, rank: uint, first-block: uint, claimed: bool, title: bool, skin: bool}) (acc (response uint uint)))
  (match acc n
    (let ((who (get who r)) (rk (get rank r)))
      (asserts! (< (var-get carried-ranks) IMPORT-CAP) ERR-SEALED)
      (asserts! (and (> rk (var-get ranked)) (<= rk CAP)) ERR-BAD-ROW)
      (asserts! (or (get claimed r) (not (or (get title r) (get skin r)))) ERR-BAD-ROW)
      (asserts! (map-insert rank-of who {rank: rk, first-block: (get first-block r)}) ERR-BAD-ROW)
      (map-set miner-at-rank rk who)
      (var-set ranked rk)
      (var-set carried-ranks (+ (var-get carried-ranks) u1))
      (if (get claimed r)
        (begin
          (map-set claims who {rank: rk, at: stacks-block-height, title: (get title r), skin: (get skin r)})
          (var-set claimed-count (+ (var-get claimed-count) u1))
          (var-set carried-claims (+ (var-get carried-claims) u1)))
        true)
      (print {event: "genesis-carry", who: who, rank: rk, claimed: (get claimed r)})
      (ok (+ n u1)))
    e (err e)))
(define-public (import-ranks (rows (list 50 {who: principal, rank: uint, first-block: uint, claimed: bool, title: bool, skin: bool})))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get import-sealed)) ERR-SEALED)
    (fold carry-one rows (ok u0))))
;; closes the carry-over forever (owner any time; anyone once the cap is used up)
(define-public (seal-import)
  (begin
    (asserts! (or (>= (var-get carried-ranks) IMPORT-CAP) (is-owner)) ERR-NOT-AUTHORIZED)
    (print {event: "genesis-import-sealed", carried: (var-get carried-ranks)})
    (ok (var-set import-sealed true))))

;; ---------- ranking ----------
(define-private (miner-of (h uint))
  (contract-call? .hamr-claim claimer-of h))

(define-private (scan-step (i uint) (acc {h: uint, done: bool}))
  (if (or (get done acc) (>= (var-get ranked) CAP))
    acc
    (let ((h (+ (get h acc) u1)))
      (match (miner-of h) m
        (begin
          (if (is-none (map-get? rank-of m))
            (let ((r (+ (var-get ranked) u1)))
              (map-set rank-of m {rank: r, first-block: h})
              (map-set miner-at-rank r m)
              (var-set ranked r)
              (print {event: "genesis-rank", miner: m, rank: r, first-block: h})
              true)
            true)
          {h: h, done: false})
        (merge acc {done: true})))))

;; returns true when the cursor reached the chain tip (or the cap)
(define-private (sync-inner)
  (let ((res (fold scan-step STEPS {h: (var-get cursor), done: false})))
    (var-set cursor (get h res))
    (or (get done res) (>= (var-get ranked) CAP) (is-none (miner-of (+ (get h res) u1))))))

;; anyone may advance the ranking; it only reads hamr-claim's first-claim order
(define-public (sync) (ok (begin (sync-inner) (var-get cursor))))

;; free claim by the miner's own signature; first scans up to 200 new blocks
(define-public (claim)
  (let ((who tx-sender) (tip (sync-inner)))
    (asserts! (is-none (map-get? claims who)) ERR-ALREADY-CLAIMED)
    (match (map-get? rank-of who) r
      (begin
        (map-set claims who {rank: (get rank r), at: stacks-block-height, title: true, skin: true})
        (var-set claimed-count (+ (var-get claimed-count) u1))
        (print {event: "genesis-claim", who: who, rank: (get rank r)})
        (ok {rank: (get rank r), first-block: (get first-block r)}))
      (if (and (< (var-get ranked) CAP) (not tip)) ERR-BEHIND ERR-NOT-ELIGIBLE))))

;; show / hide the title and the skin (the claim itself is permanent)
(define-public (equip (title bool) (skin bool))
  (let ((c (unwrap! (map-get? claims tx-sender) ERR-NOT-CLAIMED)))
    (map-set claims tx-sender (merge c {title: title, skin: skin}))
    (ok {title: title, skin: skin})))

;; ---------- read-only ----------
(define-read-only (core-height) (contract-call? .hamr-claim get-claimers))
(define-read-only (get-status (who principal))
  (let ((top (core-height)) (r (map-get? rank-of who)))
    {cap: CAP, ranked: (var-get ranked), remaining: (- CAP (var-get ranked)), claimed: (var-get claimed-count),
     cursor: (var-get cursor), core-height: top, synced: (or (>= (var-get cursor) top) (>= (var-get ranked) CAP)),
     rank: (match r x (some (get rank x)) none), first-block: (match r x (some (get first-block x)) none),
     claim: (map-get? claims who)}))
(define-read-only (get-claim (who principal)) (map-get? claims who))
(define-read-only (get-rank (who principal)) (map-get? rank-of who))
(define-read-only (miner-at (rank uint)) (map-get? miner-at-rank rank))
(define-read-only (get-stats)
  {cap: CAP, ranked: (var-get ranked), claimed: (var-get claimed-count), cursor: (var-get cursor),
   carried-ranks: (var-get carried-ranks), carried-claims: (var-get carried-claims), import-cap: IMPORT-CAP, import-sealed: (var-get import-sealed)})
