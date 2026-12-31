;; Thunder Hammer (HAMR) mining pools (teams), hamr-pool.
;; Separate from nodes: hamr-node keeps staking + the node share of market fees. This contract is only a team game.
;; - Anyone may create a pool by burning CREATE-FEE = 100 HAMR (hamr-token.burn by the creator, counted as burned).
;;   The creator becomes its owner and first member.
;; - One pool per player at a time. Join any open pool by paying its entry fee:
;;   1 HAMR + 0.1 HAMR x current members, at most 20 HAMR (free for the pool's own owner).
;;   50% is burned by the joiner (hamr-token.burn), 50% goes to the pool treasury. Never refunded. Leave any time.
;; - Pool blocks come from claims: when a player claims mined HAMR, hamr-claim (the ONLY caller of on-blocks) passes
;;   the address's cumulative mined-block count from the signed voucher; a repeated or lower count is refused. The
;;   increase is added at once to the player's current pool (total, the player's contribution, and the current
;;   season's points). When you join, your current claimed count is the base. Seasons = hamr-node seasons
;;   (10,080 Stacks blocks); points count in the season in which they are claimed. sync / sync-many stay for older
;;   read paths (with claims they have nothing left to add).
;; - Rewards are cosmetic only (titles / frames shown by the App from the on-chain ranking). Nothing is minted here and
;;   this contract never pays HAMR out to anyone.
;; - Treasury: the owner may only spend it on in-game items for its own members through hamr-items
;;   (gift-rename-cards / gift-bubble), which burn 100% of the price. No withdraw, no transfer, no admin access.
;; - Admin power: blank an abusive pool name / bio. Nothing else; there is no pause and no asset function.

(define-constant CREATE-FEE u10000000000)   ;; 100 HAMR, burned 100%
(define-constant JOIN-BASE u100000000)      ;; 1 HAMR
(define-constant JOIN-STEP u10000000)       ;; +0.1 HAMR per current member
(define-constant JOIN-CAP u2000000000)      ;; at most 20 HAMR
(define-constant IDX20 (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19))

(define-constant ERR-NOT-AUTHORIZED (err u2900))
(define-constant ERR-PARAM (err u2901))
(define-constant ERR-IN-POOL (err u2902))       ;; already in a pool (leave first)
(define-constant ERR-NO-POOL (err u2903))       ;; pool does not exist
(define-constant ERR-CLOSED (err u2904))        ;; pool is closed (its owner left)
(define-constant ERR-SAME-POOL (err u2905))
(define-constant ERR-NOT-MEMBER (err u2906))
(define-constant ERR-FEE-CHANGED (err u2907))
(define-constant ERR-NOT-OWNER (err u2908))
(define-constant ERR-OWNER-LEAVE (err u2909))   ;; owner must hand over first while others are in the pool
(define-constant ERR-TREASURY (err u2910))
(define-constant ERR-NOT-CLAIM (err u2911))     ;; caller is not hamr-claim
(define-constant ERR-DUP (err u2912))           ;; block count not higher than already credited (replay / double count)

(define-data-var pool-count uint u0)
(define-data-var member-count uint u0)
(define-data-var total-treasury uint u0)
(define-data-var total-burned uint u0)      ;; create fees + entry-fee burn halves

(define-map pools uint {owner: principal, name: (string-utf8 24), avatar: uint, bio: (string-utf8 80), members: uint, blocks: uint, created: uint})
(define-map members principal {pool: uint, joined: uint, base: uint})
(define-map contrib {pool: uint, who: principal} uint)
(define-map season-pts {season: uint, pool: uint} uint)
(define-map seasons uint uint)
(define-map treasury uint uint)
(define-map pool-n uint uint)
(define-map pool-at {pool: uint, i: uint} principal)
(define-map pool-seen {pool: uint, who: principal} bool)

;; ---------- read-only ----------
(define-read-only (current-season) (contract-call? .hamr-node current-season))
(define-map mined-total principal uint)   ;; cumulative claimed blocks per address (from hamr-claim)
(define-private (core-blocks (who principal)) (default-to u0 (map-get? mined-total who)))
(define-read-only (is-open (id uint))
  (match (map-get? pools id) p (is-eq (some id) (get pool (map-get? members (get owner p)))) false))
(define-read-only (join-fee (id uint))
  (let ((f (+ JOIN-BASE (* JOIN-STEP (default-to u0 (get members (map-get? pools id)))))))
    (if (> f JOIN-CAP) JOIN-CAP f)))
(define-read-only (get-treasury (id uint)) (default-to u0 (map-get? treasury id)))
(define-read-only (get-pool-pts (s uint) (id uint)) (default-to u0 (map-get? season-pts {season: s, pool: id})))
(define-read-only (get-season-total (s uint)) (default-to u0 (map-get? seasons s)))
(define-read-only (get-contrib (id uint) (who principal)) (default-to u0 (map-get? contrib {pool: id, who: who})))
(define-read-only (get-member (who principal)) (map-get? members who))
;; blocks mined since the member's last sync (not yet counted for the pool)
(define-read-only (pending-of (who principal))
  (match (map-get? members who) m (- (core-blocks who) (get base m)) u0))
(define-read-only (get-config)
  {create-fee: CREATE-FEE, join-base: JOIN-BASE, join-step: JOIN-STEP, join-cap: JOIN-CAP, pool-count: (var-get pool-count),
   member-count: (var-get member-count), total-treasury: (var-get total-treasury), total-burned: (var-get total-burned),
   season: (current-season), height: stacks-block-height})
(define-read-only (get-pool (id uint))
  (match (map-get? pools id) p
    (some (merge p {id: id, open: (is-open id), treasury: (get-treasury id), join-fee: (join-fee id),
                    season-pts: (get-pool-pts (current-season) id)}))
    none))
;; 20 pools per page from id `start` (ids start at 1)
(define-private (pool-row (k uint) (acc {start: uint, s: uint, out: (list 20 {id: uint, owner: principal, name: (string-utf8 24), avatar: uint, members: uint, blocks: uint, pts: uint, open: bool})}))
  (let ((id (+ (get start acc) k)))
    (match (map-get? pools id) p
      (merge acc {out: (unwrap-panic (as-max-len? (append (get out acc)
        {id: id, owner: (get owner p), name: (get name p), avatar: (get avatar p), members: (get members p), blocks: (get blocks p),
         pts: (get-pool-pts (get s acc) id), open: (is-open id)}) u20))})
      acc)))
(define-read-only (get-pools (start uint) (s uint))
  {count: (var-get pool-count), rows: (get out (fold pool-row IDX20 {start: start, s: s, out: (list)}))})
;; members of pool `id`, 20 per page from index `start`; active = still in this pool; pending = blocks not yet synced
(define-private (pm-row (k uint) (acc {id: uint, start: uint, out: (list 20 {i: uint, who: principal, active: bool, joined: uint, contrib: uint, pending: uint})}))
  (let ((i (+ (get start acc) k)))
    (match (map-get? pool-at {pool: (get id acc), i: i}) w
      (let ((m (map-get? members w)) (act (is-eq (get pool m) (some (get id acc)))))
        (merge acc {out: (unwrap-panic (as-max-len? (append (get out acc)
          {i: i, who: w, active: act, joined: (if act (default-to u0 (get joined m)) u0), contrib: (get-contrib (get id acc) w),
           pending: (if act (pending-of w) u0)}) u20))}))
      acc)))
(define-read-only (get-pool-members (id uint) (start uint))
  {count: (default-to u0 (map-get? pool-n id)), members: (default-to u0 (get members (map-get? pools id))),
   rows: (get out (fold pm-row IDX20 {id: id, start: start, out: (list)}))})
(define-read-only (get-info (who principal))
  (let ((m (map-get? members who)))
    {member: m, pool: (match m x (get-pool (get pool x)) none), pending: (pending-of who),
     contrib: (match m x (get-contrib (get pool x) who) u0), core-blocks: (core-blocks who), claimed-blocks: (core-blocks who), season: (current-season)}))

;; ---------- internal ----------
(define-private (sync-inner (who principal))
  (match (map-get? members who) m
    (let ((now (core-blocks who)) (d (- now (get base m))) (id (get pool m)))
      (if (is-eq d u0) u0
        (let ((p (unwrap-panic (map-get? pools id))) (s (current-season)))
          (map-set members who (merge m {base: now}))
          (map-set contrib {pool: id, who: who} (+ d (get-contrib id who)))
          (map-set pools id (merge p {blocks: (+ d (get blocks p))}))
          (map-set season-pts {season: s, pool: id} (+ d (get-pool-pts s id)))
          (map-set seasons s (+ d (get-season-total s)))
          (print {event: "pool-sync", pool: id, who: who, blocks: d, season: s})
          d)))
    u0))
(define-private (drop-member (who principal))
  (match (map-get? members who) m
    (let ((p (unwrap-panic (map-get? pools (get pool m)))))
      (map-set pools (get pool m) (merge p {members: (- (get members p) u1)}))
      (map-delete members who)
      (var-set member-count (- (var-get member-count) u1))
      true)
    true))
(define-private (add-member (who principal) (id uint))
  (let ((p (unwrap-panic (map-get? pools id))))
    (if (map-insert pool-seen {pool: id, who: who} true)
      (let ((n (default-to u0 (map-get? pool-n id)))) (map-set pool-at {pool: id, i: n} who) (map-set pool-n id (+ n u1)) true)
      true)
    (map-set pools id (merge p {members: (+ (get members p) u1)}))
    (map-set members who {pool: id, joined: stacks-block-height, base: (core-blocks who)})
    (var-set member-count (+ (var-get member-count) u1))
    true))
(define-private (valid-info (name (string-utf8 24)) (avatar uint))
  (and (> (len name) u0) (<= avatar u1000)))

;; ---------- public ----------
;; Create a pool (burns 100 HAMR). You must not be in another pool.
(define-public (create-pool (name (string-utf8 24)) (avatar uint) (bio (string-utf8 80)))
  (let ((who tx-sender) (id (+ (var-get pool-count) u1)))
    (asserts! (valid-info name avatar) ERR-PARAM)
    (asserts! (is-none (map-get? members who)) ERR-IN-POOL)
    (try! (contract-call? .hamr-token burn CREATE-FEE))
    (var-set total-burned (+ (var-get total-burned) CREATE-FEE))
    (map-set pools id {owner: who, name: name, avatar: avatar, bio: bio, members: u0, blocks: u0, created: stacks-block-height})
    (var-set pool-count id)
    (add-member who id)
    (print {event: "pool-create", id: id, owner: who, name: name, burned: CREATE-FEE})
    (ok id)))

;; Join (or switch to) an open pool, paying its entry fee (<= max-fee). Your blocks so far count for your old pool.
(define-public (join-pool (id uint) (max-fee uint))
  (let ((who tx-sender) (p (unwrap! (map-get? pools id) ERR-NO-POOL)) (old (map-get? members tx-sender))
        (own (is-eq who (get owner p)))
        (fee (if own u0 (join-fee id))) (keep (/ fee u2)) (burn-part (- fee (/ fee u2))))
    (asserts! (not (is-eq (some id) (get pool old))) ERR-SAME-POOL)
    (asserts! (or own (is-open id)) ERR-CLOSED)
    (asserts! (<= fee max-fee) ERR-FEE-CHANGED)
    ;; an owner whose own pool still has other members must hand it over before switching away
    (match old o
      (let ((op (unwrap-panic (map-get? pools (get pool o)))))
        (asserts! (or (not (is-eq who (get owner op))) (<= (get members op) u1)) ERR-OWNER-LEAVE) true)
      true)
    (if (> burn-part u0) (try! (contract-call? .hamr-token burn burn-part)) true)
    (if (> keep u0) (try! (contract-call? .hamr-token transfer keep who current-contract none)) true)
    (map-set treasury id (+ keep (get-treasury id)))
    (var-set total-treasury (+ (var-get total-treasury) keep))
    (var-set total-burned (+ (var-get total-burned) burn-part))
    (let ((synced (sync-inner who)))
      (drop-member who)
      (add-member who id)
      (print {event: "pool-join", who: who, pool: id, from: (get pool old), synced: synced, fee: fee, burned: burn-part, treasury: keep})
      (ok {fee: fee, synced: synced}))))

;; Leave your pool (no refund). An owner may leave only as the last member (the pool then closes) or after handing over.
(define-public (leave-pool)
  (let ((who tx-sender) (m (unwrap! (map-get? members tx-sender) ERR-NOT-MEMBER)) (p (unwrap-panic (map-get? pools (get pool m)))))
    (asserts! (or (not (is-eq who (get owner p))) (<= (get members p) u1)) ERR-OWNER-LEAVE)
    (let ((synced (sync-inner who)))
      (drop-member who)
      (print {event: "pool-leave", who: who, pool: (get pool m), synced: synced})
      (ok synced))))

;; hamr-claim calls this inside a claim with the address's CUMULATIVE claimed-block count (signed voucher).
(define-public (on-blocks (who principal) (total uint))
  (begin
    (asserts! (is-eq contract-caller .hamr-claim) ERR-NOT-CLAIM)
    (asserts! (> total (core-blocks who)) ERR-DUP)
    (map-set mined-total who total)
    (ok (sync-inner who))))

;; Count blocks mined since the last sync for one member / up to 20 members (anyone may call).
(define-public (sync (who principal)) (ok (sync-inner who)))
(define-private (sync-add (who principal) (acc uint)) (+ acc (sync-inner who)))
(define-public (sync-many (whos (list 20 principal))) (ok (fold sync-add whos u0)))

(define-public (set-pool-info (id uint) (name (string-utf8 24)) (avatar uint) (bio (string-utf8 80)))
  (let ((p (unwrap! (map-get? pools id) ERR-NO-POOL)))
    (asserts! (is-eq tx-sender (get owner p)) ERR-NOT-OWNER)
    (asserts! (valid-info name avatar) ERR-PARAM)
    (map-set pools id (merge p {name: name, avatar: avatar, bio: bio}))
    (print {event: "pool-info", id: id, name: name, avatar: avatar})
    (ok true)))

;; Hand the pool to another current member.
(define-public (transfer-owner (id uint) (to principal))
  (let ((p (unwrap! (map-get? pools id) ERR-NO-POOL)))
    (asserts! (is-eq tx-sender (get owner p)) ERR-NOT-OWNER)
    (asserts! (is-eq (some id) (get pool (map-get? members to))) ERR-NOT-MEMBER)
    (asserts! (not (is-eq to tx-sender)) ERR-PARAM)
    (map-set pools id (merge p {owner: to}))
    (print {event: "pool-owner", id: id, from: tx-sender, to: to})
    (ok true)))

;; Treasury: only items for the pool's own members, burned 100% by hamr-items. kind 1 = rename cards, 2 = chat bubble.
(define-public (treasury-gift (id uint) (member principal) (kind uint) (qty uint) (max-unit-price uint))
  (let ((p (unwrap! (map-get? pools id) ERR-NO-POOL))
        (prices (contract-call? .hamr-items get-prices))
        (cost (* qty (if (is-eq kind u1) (get rename prices) (get bubble prices))))
        (tr (get-treasury id)))
    (asserts! (is-eq tx-sender (get owner p)) ERR-NOT-OWNER)
    (asserts! (is-eq (some id) (get pool (map-get? members member))) ERR-NOT-MEMBER)
    (asserts! (or (is-eq kind u1) (is-eq kind u2)) ERR-PARAM)
    (asserts! (and (> cost u0) (<= cost tr)) ERR-TREASURY)
    (map-set treasury id (- tr cost))
    (var-set total-treasury (- (var-get total-treasury) cost))
    (if (is-eq kind u1)
      (begin (try! (as-contract? ((with-ft .hamr-token "hamr" cost)) (try! (contract-call? .hamr-items gift-rename-cards member qty max-unit-price)))) true)
      (begin (try! (as-contract? ((with-ft .hamr-token "hamr" cost)) (try! (contract-call? .hamr-items gift-bubble member qty max-unit-price)))) true))
    (print {event: "pool-treasury-gift", id: id, member: member, kind: kind, qty: qty, burned: cost})
    (ok {burned: cost, treasury: (- tr cost)})))

;; moderation: blank an abusive pool name / bio (touches no asset; the owner can set a new name)
(define-public (clear-pool-info (id uint))
  (let ((p (unwrap! (map-get? pools id) ERR-NO-POOL)))
    (asserts! (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))) ERR-NOT-AUTHORIZED)
    (map-set pools id (merge p {name: u"-", bio: u""}))
    (print {event: "pool-info-cleared", id: id})
    (ok true)))
