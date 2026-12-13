;; Thunder Hammer mining core v5 (hamr7-core), testnet, 2026-12-13. Continues hamr5-core (height / last hash / difficulty
;; from the v5 snapshot) on the v5 token, reading hamr7-hammer (Lv6 = 8x, affixes). New in v5:
;;  * Ore drops: every mined block gets ONE ore roll (iron 55% / gold 15% / crystal 4% / thunder 1% / nothing 25%).
;;    The roll uses sha256(id-header-hash of the Stacks block that CONTAINS the mining tx ++ the block's PoW hash): it is
;;    unknown when the tx is sent and can't be re-rolled. It is settled one Stacks block later, automatically by the
;;    next mine (2 per mine) or by anyone via settle-drops. Ore is minted to the miner by hamr7-ore (no other source).
;;  * Crit affix: on settlement, with the hammer's crit chance (1% / 2%), the miner's block share is paid AGAIN from the
;;    existing game pool (capped at 1% of the pool). Nothing extra is minted.
;;  * Raid affix adds points to steal chance; vein affix makes vein / pool-vein grabs easier (+10% / +20% target).
;;  * quest-pay: hamr7-quests pays commission rewards from the existing game pool (no minting).
;; Old players keep their age (activity-start reads hamr5-core, which reads hamr2-core).
;; Security review 2026-12-13 (docs/security-review-hamr7.md):
;;  * Raids are commit-reveal: steal only commits (fee paid, daily quota used, cart marked); the roll uses the
;;    id-header-hash of the Stacks block that CONTAINS the steal tx, so it is unknown when the tx is sent and a
;;    post-condition abort can no longer be used to retry a failed roll for free. settle-raid (anyone, never paused)
;;    reveals it one Stacks block later; claim-cart settles a pending raid first.
;;  * The first difficulty epoch continues hamr5-core's epoch start time (Bitcoin-style continuous retarget).
;;  * get-stats: cheap per-player stats read (hamr7-pass uses it instead of get-player-info).

;; (from hamr2-core) steal is direct-call only (no revert-on-loss wrapper), raid/shield callers pass the max fee they accept,
;; fee caps, emergency pause for new actions (claim-cart never paused), owner checks use contract-caller.
;; The owner has no function that mints, moves or burns player tokens, carts or the reward pool.

(define-constant OWNER tx-sender)
(define-constant MAX-SUPPLY u2100000000000000)
(define-constant POW-LIMIT u21267647932558653966460912964485513216)
(define-constant REF-BPS u500)
;; snapshot of hamr5-core (values filled in by scripts/snapshot_v5.mjs + gen_hamr6.mjs)
(define-constant START-HEIGHT u3291) ;; @SNAP hamr5-core height at the snapshot
(define-constant START-HASH 0x00008bfc85f22cc60fc27a584a3399e5b52b6b4da560d52c9fc363ce3d458b7c) ;; @SNAP hamr5-core last-hash
(define-constant START-TARGET u1298074214633706907132624082278560) ;; @SNAP hamr5-core target
(define-constant START-EPOCH-HEIGHT u2867) ;; @SNAP hamr5-core epoch-height
(define-constant DROP-THUNDER u100)                       ;; rolls out of 10,000
(define-constant DROP-CRYSTAL u500)
(define-constant DROP-GOLD u2000)
(define-constant DROP-IRON u7500)
(define-constant CRIT-POOL-CAP u100)                      ;; crit extra <= 1% of the game pool
(define-constant ERR-NOT-SETTLEABLE (err u336))
(define-constant POOL-WAR-BONUS u5)
(define-constant POOL-VEIN-INTERVAL u30)
(define-constant POOL-VEIN-SHARE u5)      ;; % of the game pool
(define-constant POOL-VEIN-TTL u50)       ;; HAMR blocks
(define-constant ERR-SAME-POOL (err u333))
(define-constant ERR-NO-POOL-VEIN (err u334))
(define-constant ERR-NOT-IN-POOL (err u335))

(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-BAD-POW (err u301))
(define-constant ERR-MINING-DONE (err u302))
(define-constant ERR-STARTED (err u303))
(define-constant ERR-BAD-PARAM (err u304))
(define-constant ERR-REF-SELF (err u305))
(define-constant ERR-REF-BOUND (err u306))
(define-constant ERR-NO-CART (err u310))
(define-constant ERR-CART-LOCKED (err u311))
(define-constant ERR-CART-CLAIMED (err u312))
(define-constant ERR-NOT-HAMRR (err u313))
(define-constant ERR-CART-UNLOCKED (err u314))
(define-constant ERR-ALREADY-STOLEN (err u315))
(define-constant ERR-STEAL-SELF (err u316))
(define-constant ERR-STEAL-LIMIT (err u317))
(define-constant ERR-NO-VEIN (err u320))
(define-constant ERR-POOL-EMPTY (err u321))
(define-constant ERR-CHECKED-IN (err u322))
(define-constant ERR-NO-HAMMER (err u323))
(define-constant ERR-REF-HAMRD (err u324))
(define-constant ERR-NO-BLOCKS (err u325))
(define-constant ERR-NO-RECENT (err u326))
(define-constant ERR-HAMMER-LOW (err u327))
(define-constant ERR-COOLDOWN (err u328))
(define-constant RECENT-MAX u10)
(define-constant ERR-NO-REFERRER (err u329))
(define-constant ERR-DIRECT-ONLY (err u330))
(define-constant ERR-PAUSED (err u331))
(define-constant ERR-FEE-CHANGED (err u332))
(define-constant ERR-NO-RAID (err u337))
(define-constant ERR-RAID-PENDING (err u338))
(define-constant MAX-GAME-FEE u10000000000) ;; raid fee / shield price can never exceed 100 HAMR
(define-constant MAX-CART-LOCK u60)         ;; raid window (Stacks blocks) can never exceed 60
(define-constant MAX-STEAL-QUOTA u10)       ;; raids per day per level can never exceed 10
(define-constant MAX-VEIN-SHARE u20)        ;; a vein pays at most 20% of the game pool
(define-constant MIN-COOLDOWN u20)          ;; new accounts always wait >= 20 Stacks blocks before raids / veins / check-ins
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
;; emergency switch: stops mining, raids, shields, veins and check-ins. claim-cart is NEVER paused, so mined rewards can always be collected.
(define-data-var paused bool false)
(define-read-only (is-paused) (var-get paused))

(define-data-var halving-interval uint u210000)
(define-data-var adjust-interval uint u2016)
(define-data-var target-spacing uint u60)
(define-data-var initial-reward uint u5000000000)  ;; 50 HAMR
(define-data-var target uint START-TARGET)

(define-data-var cart-lock uint u6)
(define-data-var steal-fee uint u100000000)      ;; 1 HAMR
(define-data-var shield-price uint u500000000)   ;; 5 HAMR
(define-data-var shield-duration uint u100)
(define-data-var vein-interval uint u10)
(define-data-var vein-share uint u10)
(define-data-var checkin-reward uint u100000000)
(define-data-var day-length uint u144)
;; anti-abuse (v2)
(define-data-var new-cooldown uint u144)   ;; stacks blocks after first activity
(define-data-var checkin-window uint u144) ;; recent window, in HAMR blocks
(define-data-var checkin-full uint u5)     ;; blocks in window for full check-in reward
(define-map steal-quota uint uint)
(map-set steal-quota u2 u1)
(map-set steal-quota u3 u2)
(map-set steal-quota u4 u3)
(map-set steal-quota u5 u4)
(map-set steal-quota u6 u5)

(define-data-var height uint START-HEIGHT)
(define-data-var last-hash (buff 32) START-HASH)
(define-data-var epoch-height uint START-EPOCH-HEIGHT) ;; first block height of the current difficulty epoch
;; continue the old chain's epoch clock when hamr5-core is still in the snapshot epoch (Bitcoin-style continuous retarget)
(define-data-var epoch-start uint
  (let ((old (contract-call? .hamr5-core get-mining-info)))
    (if (and (is-eq (get epoch-height old) START-EPOCH-HEIGHT) (<= (get epoch-start old) stacks-block-height)) (get epoch-start old) stacks-block-height)))
(define-data-var cart-escrow uint u0)
(define-data-var vein-open bool false)
(define-data-var vein-seed (buff 32) 0x)
(define-data-var vein-count uint u0)

(define-map blocks uint {miner: principal, hash: (buff 32), reward: uint, stx-height: uint, part: uint, crit: uint})
(define-map drops uint {kind: uint, crit-paid: uint})
(define-data-var next-settle uint (+ START-HEIGHT u1))
(define-data-var crit-total uint u0)
(define-data-var quest-total uint u0)
(define-map ref-earnings principal uint)
(define-map carts uint {miner: principal, amount: uint, unlock: uint, stolen: bool, claimed: bool})
(define-map steals-on {who: principal, day: uint} uint)
(define-map shield-until principal uint)
(define-map checked-in {who: principal, day: uint} bool)
(define-map stats principal {blocks: uint, mined: uint, steals: uint, stolen-amount: uint, veins: uint, checkins: uint})
(define-map veins uint {winner: principal, reward: uint, stx-height: uint})
(define-map first-mined principal uint)
(define-map recent-blocks principal (list 10 uint))
(define-data-var pvein (optional {pool: principal, seed: (buff 32), at: uint}) none)
(define-data-var pvein-count uint u0)
(define-map pool-war {season: uint, pool: principal} {raids: uint, wins: uint, amount: uint})
(define-map pool-veins uint {pool: principal, winner: principal, reward: uint, stx-height: uint})
;; pending raids (commit-reveal): cart id -> raid committed at Stacks block `at`
(define-map raids uint {thief: principal, at: uint, chance: uint, war: bool, pool: (optional principal), settled: bool, success: bool, amount: uint, roll: uint})
(define-data-var low-to-pool uint u0)   ;; total HAMR moved to the game pool by low-durability blocks

(define-read-only (pow-hash (prev (buff 32)) (who principal) (nonce uint))
  (sha256 (sha256 (concat (concat prev (unwrap-panic (to-consensus-buff? who))) (unwrap-panic (to-consensus-buff? nonce))))))

(define-read-only (hash-head (h (buff 32)))
  (buff-to-uint-be (unwrap-panic (as-max-len? (unwrap-panic (slice? h u0 u16)) u16))))

(define-read-only (effective-target (who principal))
  (let ((m (contract-call? .hamr7-hammer get-multiplier who)))
    (* (/ (var-get target) u100) m)))

;; vein / pool-vein grabs: the vein affix raises the target by its % (easier)
(define-read-only (vein-target (who principal))
  (/ (* (effective-target who) (+ u100 (get vein (contract-call? .hamr7-hammer get-bonus who)))) u100))

(define-read-only (block-reward-at (h uint))
  (let ((halvings (/ h (var-get halving-interval))))
    (if (>= halvings u64) u0 (/ (var-get initial-reward) (pow u2 halvings)))))

(define-read-only (get-pool)
  (- (unwrap-panic (contract-call? .hamr7-token get-balance current-contract)) (var-get cart-escrow)))

(define-read-only (get-day) (/ burn-block-height (var-get day-length)))

(define-private (stats-of (who principal))
  (default-to {blocks: u0, mined: u0, steals: u0, stolen-amount: u0, veins: u0, checkins: u0} (map-get? stats who)))

(define-private (min-opt (a (optional uint)) (b (optional uint)))
  (match a x (match b y (some (if (< x y) x y)) (some x)) b))
;; earliest of: old core activity, v4 hammer, first v4 block (old players keep their age, no new cooldown)
(define-read-only (activity-start (who principal))
  (min-opt (contract-call? .hamr5-core activity-start who)
           (min-opt (contract-call? .hamr7-hammer get-claimed-at who) (map-get? first-mined who))))

(define-read-only (cooldown-left (who principal))
  (match (activity-start who) st
    (let ((end (+ st (var-get new-cooldown))))
      (if (> end stacks-block-height) (- end stacks-block-height) u0))
    (var-get new-cooldown)))

(define-private (count-recent (h uint) (acc {top: uint, win: uint, n: uint}))
  (if (> (+ h (get win acc)) (get top acc)) (merge acc {n: (+ (get n acc) u1)}) acc))

(define-read-only (recent-count (who principal))
  (get n (fold count-recent (default-to (list) (map-get? recent-blocks who))
               {top: (var-get height), win: (var-get checkin-window), n: u0})))

(define-read-only (checkin-quote (who principal))
  (let ((cap (/ (get-pool) u1000))
        (base (if (< (var-get checkin-reward) cap) (var-get checkin-reward) cap))
        (n (recent-count who))
        (full (var-get checkin-full))
        (used (if (< n full) n full)))
    (/ (* base used) full)))

(define-read-only (steal-quota-of (who principal))
  (default-to u0 (map-get? steal-quota (contract-call? .hamr7-hammer get-level who))))

(define-private (push-recent (who principal) (h uint))
  (let ((lst (default-to (list) (map-get? recent-blocks who)))
        (trimmed (if (>= (len lst) RECENT-MAX) (default-to (list) (slice? lst u1 RECENT-MAX)) lst)))
    (map-set recent-blocks who (unwrap-panic (as-max-len? (append trimmed h) u10)))))

(define-private (pay-out (amount uint) (to principal))
  (begin
    (try! (as-contract? ((with-ft .hamr7-token "hamr" amount))
      (try! (contract-call? .hamr7-token transfer amount tx-sender to none))))
    (ok true)))

;; steal / shield fee: 1/3 burned, 1/3 reward pool, 1/3 dev wallet (pool takes the rounding remainder)
(define-private (take-fee (fee uint))
  (let ((third (/ fee u3))
        (pool-part (- fee (* third u2))))
    (if (> third u0) (try! (contract-call? .hamr7-token burn third)) true)
    (if (> third u0) (try! (contract-call? .hamr7-token transfer third tx-sender (contract-call? .hamr7-hammer get-dev-wallet) none)) true)
    (try! (contract-call? .hamr7-token transfer pool-part tx-sender current-contract none))
    (print {event: "fee-split", fee: fee, burned: third, dev: third, pool: pool-part})
    (ok true)))

;; invites live in mine-referral (shared with the hammer contract); binding goes through it
(define-public (bind-referrer (ref principal)) (contract-call? .mine-referral bind ref))

(define-private (retarget)
  (let ((expected (* (- (var-get height) (var-get epoch-height)) (var-get target-spacing)))
        (raw (- stacks-block-height (var-get epoch-start)))
        (actual (if (< raw (/ expected u4)) (/ expected u4) (if (> raw (* expected u4)) (* expected u4) raw)))
        (old (var-get target))
        (scaled (if (> old u1267650600228229401496703205376) (* (/ old expected) actual) (/ (* old actual) expected)))
        (new (if (> scaled POW-LIMIT) POW-LIMIT (if (is-eq scaled u0) u1 scaled))))
    (var-set target new)
    (var-set epoch-start stacks-block-height)
    (var-set epoch-height (var-get height))
    (print {event: "retarget", old: old, new: new, actual: raw, expected: expected})
    new))

(define-public (mine (nonce uint) (ref (optional principal)))
  (let ((miner tx-sender)
        (h (pow-hash (var-get last-hash) miner nonce))
        (hgt (var-get height))
        (mined (contract-call? .hamr7-token get-total-mined))
        (base (block-reward-at hgt))
        (reward (if (> (+ mined base) MAX-SUPPLY) (- MAX-SUPPLY mined) base)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (settle-step)
    (settle-step)
    (match ref r (if (contract-call? .mine-referral is-member miner) true (begin (try! (contract-call? .mine-referral bind r)) true)) true)
    (asserts! (contract-call? .mine-referral is-member miner) ERR-NO-REFERRER)
    (asserts! (< (hash-head h) (effective-target miner)) ERR-BAD-POW)
    (asserts! (> reward u0) ERR-MINING-DONE)
    (let ((s (stats-of miner))
          (referrer (contract-call? .mine-referral get-referrer miner))
          (veteran (or (> (get blocks s) u0) (is-some (contract-call? .hamr5-core activity-start miner))))
          (ref-cut (if (and (is-some referrer) veteran) (/ (* reward REF-BPS) u10000) u0))
          (share (- reward ref-cut))
          (hm (try! (contract-call? .hamr7-hammer on-mine miner share)))   ;; durability: fails if no / broken hammer
          (to-pool (if (get low hm) (/ share u2) u0))
          (miner-part (- share to-pool))
          (new-height (+ hgt u1)))
      (try! (contract-call? .hamr7-token mint share current-contract))   ;; to-pool stays here as game pool (not escrowed)
      (var-set cart-escrow (+ (var-get cart-escrow) miner-part))
      (if (> to-pool u0) (var-set low-to-pool (+ (var-get low-to-pool) to-pool)) true)
      (map-set carts new-height {miner: miner, amount: miner-part, unlock: (+ stacks-block-height (var-get cart-lock)), stolen: false, claimed: false})
      (match referrer rr
        (if (> ref-cut u0)
          (begin
            (try! (contract-call? .hamr7-token mint ref-cut rr))
            (map-set ref-earnings rr (+ ref-cut (default-to u0 (map-get? ref-earnings rr)))))
          true)
        true)
      (if (is-none (map-get? first-mined miner)) (map-set first-mined miner stacks-block-height) true)
      (push-recent miner new-height)
      (map-set stats miner (merge s {blocks: (+ (get blocks s) u1), mined: (+ (get mined s) miner-part)}))
      (map-set blocks new-height {miner: miner, hash: h, reward: reward, stx-height: stacks-block-height, part: miner-part, crit: (get crit hm)})
      (var-set last-hash h)
      (var-set height new-height)
      (try! (contract-call? .hamr7-node on-block miner new-height))
      (if (is-eq u0 (mod new-height (var-get adjust-interval))) (begin (retarget) true) true)
      (if (and (is-eq u0 (mod new-height (var-get vein-interval))) (not (var-get vein-open)))
          (begin (var-set vein-open true) (var-set vein-seed h) (print {event: "vein-open", seed: h, at: new-height}) true)
          true)
      (if (is-eq u0 (mod new-height POOL-VEIN-INTERVAL))
        (match (contract-call? .hamr7-node active-pool-of miner) p
          (if (pool-vein-live)
            true
            (begin (var-set pvein (some {pool: p, seed: h, at: new-height})) (print {event: "pool-vein-open", pool: p, seed: h, at: new-height}) true))
          true)
        true)
      (print {event: "block", height: new-height, miner: miner, hash: h, reward: reward, referrer: referrer, ref-cut: ref-cut,
              hammer: (get id hm), dur: (get dur hm), low: (get low hm), to-pool: to-pool})
      (ok {height: new-height, reward: reward, miner-part: miner-part, ref-cut: ref-cut, low: (get low hm), to-pool: to-pool, dur: (get dur hm)}))))

;; ---------- pool veins (only members of the pool it opened for; paid from the existing game pool) ----------
(define-read-only (pool-vein-live)
  (match (var-get pvein) v (< (var-get height) (+ (get at v) POOL-VEIN-TTL)) false))
(define-read-only (get-pool-vein)
  {vein: (var-get pvein), live: (pool-vein-live), reward: (/ (* (get-pool) POOL-VEIN-SHARE) u100), count: (var-get pvein-count),
   interval: POOL-VEIN-INTERVAL, ttl: POOL-VEIN-TTL, share: POOL-VEIN-SHARE})
(define-public (grab-pool-vein (nonce uint))
  (let ((who tx-sender)
        (v (unwrap! (var-get pvein) ERR-NO-POOL-VEIN))
        (h (pow-hash (get seed v) who nonce))
        (reward (/ (* (get-pool) POOL-VEIN-SHARE) u100)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (pool-vein-live) ERR-NO-POOL-VEIN)
    (asserts! (is-eq (contract-call? .hamr7-node active-pool-of who) (some (get pool v))) ERR-NOT-IN-POOL)
    (asserts! (is-eq u0 (cooldown-left who)) ERR-COOLDOWN)
    (asserts! (< (hash-head h) (vein-target who)) ERR-BAD-POW)
    (asserts! (> reward u0) ERR-POOL-EMPTY)
    (var-set pvein none)
    (var-set pvein-count (+ (var-get pvein-count) u1))
    (map-set pool-veins (var-get pvein-count) {pool: (get pool v), winner: who, reward: reward, stx-height: stacks-block-height})
    (try! (pay-out reward who))
    (let ((s (stats-of who))) (map-set stats who (merge s {veins: (+ (get veins s) u1)})))
    (print {event: "pool-vein-grab", who: who, pool: (get pool v), reward: reward})
    (ok reward)))
(define-read-only (get-pool-war (season uint) (pool principal))
  (default-to {raids: u0, wins: u0, amount: u0} (map-get? pool-war {season: season, pool: pool})))
(define-read-only (get-pool-vein-record (i uint)) (map-get? pool-veins i))

;; ---------- ore drops + crit settlement ----------
(define-read-only (settleable (h uint))
  (match (map-get? blocks h) b (and (< (get stx-height b) stacks-block-height) (is-none (map-get? drops h))) false))
(define-private (roll-of (s (buff 32)) (from uint))
  (mod (buff-to-uint-be (unwrap-panic (as-max-len? (unwrap-panic (slice? s from (+ from u8))) u8))) u10000))
(define-read-only (drop-kind (roll uint))
  (if (< roll DROP-THUNDER) u4 (if (< roll DROP-CRYSTAL) u3 (if (< roll DROP-GOLD) u2 (if (< roll DROP-IRON) u1 u0)))))
(define-private (settle-inner (h uint))
  (let ((b (unwrap! (map-get? blocks h) ERR-NOT-SETTLEABLE)))
    (asserts! (settleable h) ERR-NOT-SETTLEABLE)
    (let ((hh (unwrap! (get-stacks-block-info? id-header-hash (get stx-height b)) ERR-NOT-SETTLEABLE))
          (s (sha256 (concat hh (get hash b))))
          (kind (drop-kind (roll-of s u0)))
          (crit-hit (< (roll-of s u8) (get crit b)))
          (cap (/ (* (get-pool) CRIT-POOL-CAP) u10000))
          (extra (if crit-hit (if (< (get part b) cap) (get part b) cap) u0)))
      (map-set drops h {kind: kind, crit-paid: extra})
      (if (> kind u0) (try! (contract-call? .hamr7-ore mint kind u1 (get miner b))) true)
      (if (> extra u0)
        (begin (try! (pay-out extra (get miner b))) (var-set crit-total (+ (var-get crit-total) extra)) true)
        true)
      (print {event: "drop", height: h, miner: (get miner b), ore: kind, crit: extra})
      (ok {kind: kind, crit: extra}))))
;; settle the oldest unsettled block if it can be settled now (called twice at the start of every mine)
(define-private (settle-step)
  (let ((c (var-get next-settle)))
    (if (and (<= c (var-get height)) (match (map-get? blocks c) b (< (get stx-height b) stacks-block-height) false))
      (begin (match (settle-inner c) r true e true) (var-set next-settle (+ c u1)) true)
      true)))
(define-private (settle-one (h uint) (n uint)) (match (settle-inner h) r (+ n u1) e n))
;; anyone may settle any mined blocks (drops always go to the block's miner)
(define-public (settle-drops (hs (list 20 uint))) (ok (fold settle-one hs u0)))
(define-read-only (get-drop (h uint)) (map-get? drops h))
(define-read-only (get-drop-info)
  {next-settle: (var-get next-settle), crit-total: (var-get crit-total), quest-total: (var-get quest-total),
   table: {thunder: DROP-THUNDER, crystal: (- DROP-CRYSTAL DROP-THUNDER), gold: (- DROP-GOLD DROP-CRYSTAL), iron: (- DROP-IRON DROP-GOLD), none: (- u10000 DROP-IRON)},
   crit-pool-cap-bps: CRIT-POOL-CAP})

;; ---------- commissions: hamr7-quests pays rewards from the existing game pool ----------
(define-public (quest-pay (who principal) (amount uint))
  (begin
    (asserts! (is-eq contract-caller .hamr7-quests) ERR-NOT-AUTHORIZED)
    (asserts! (and (> amount u0) (<= amount (get-pool))) ERR-POOL-EMPTY)
    (try! (pay-out amount who))
    (var-set quest-total (+ (var-get quest-total) amount))
    (ok amount)))

(define-public (claim-cart (id uint))
  (let ((c0 (unwrap! (map-get? carts id) ERR-NO-CART))
        (who tx-sender))
    (asserts! (is-eq who (get miner c0)) ERR-NOT-HAMRR)
    (asserts! (not (get claimed c0)) ERR-CART-CLAIMED)
    (asserts! (>= stacks-block-height (get unlock c0)) ERR-CART-LOCKED)
    (if (raid-pending id) (begin (try! (settle-raid-inner id)) true) true)   ;; a pending raid is revealed first
    (let ((c (unwrap! (map-get? carts id) ERR-NO-CART)))
    (map-set carts id (merge c {claimed: true}))
    (var-set cart-escrow (- (var-get cart-escrow) (get amount c)))
    (try! (pay-out (get amount c) who))
    (ok (get amount c)))))

(define-read-only (steal-chance (thief principal) (victim principal))
  (let ((tl (contract-call? .hamr7-hammer get-level thief))
        (vl (contract-call? .hamr7-hammer get-level victim))
        (plus (+ u30 (* u10 tl) (get steal (contract-call? .hamr7-hammer get-bonus thief))))
        (minus (* u10 vl))
        (raw (if (> plus minus) (- plus minus) u0))
        (base (if (< raw u5) u5 (if (> raw u80) u80 raw))))
    (if (> (default-to u0 (map-get? shield-until victim)) stacks-block-height) (/ base u2) base)))

;; raid roll for a committed raid: seed = id-header-hash of the block that contains the steal tx (unknown when sent)
(define-read-only (raid-roll (id uint))
  (match (map-get? raids id) r
    (if (< (get at r) stacks-block-height)
      (match (get-stacks-block-info? id-header-hash (get at r)) seed
        (some (mod (hash-head (sha256 (concat (concat seed (unwrap-panic (to-consensus-buff? (get thief r)))) (unwrap-panic (to-consensus-buff? id))))) u100))
        none)
      none)
    none))
(define-read-only (raid-pending (id uint)) (match (map-get? raids id) r (not (get settled r)) false))
(define-read-only (get-raid (id uint)) (map-get? raids id))

;; commit: pays the fee, uses one daily raid, marks the cart. The outcome is revealed by settle-raid one block later.
(define-public (steal (id uint) (max-fee uint))
  (let ((c (unwrap! (map-get? carts id) ERR-NO-CART))
        (thief tx-sender)
        (day (get-day))
        (used (default-to u0 (map-get? steals-on {who: thief, day: day})))
        (tpool (contract-call? .hamr7-node active-pool-of thief))
        (vpool (contract-call? .hamr7-node active-pool-of (get miner c)))
        (war (and (is-some tpool) (is-some vpool) (not (is-eq tpool vpool)))))
    (asserts! (is-eq contract-caller tx-sender) ERR-DIRECT-ONLY)
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= (var-get steal-fee) max-fee) ERR-FEE-CHANGED)
    (asserts! (>= (contract-call? .hamr7-hammer get-level thief) u2) ERR-HAMMER-LOW)
    (asserts! (is-eq u0 (cooldown-left thief)) ERR-COOLDOWN)
    (asserts! (not (is-eq thief (get miner c))) ERR-STEAL-SELF)
    (asserts! (not (get claimed c)) ERR-CART-CLAIMED)
    (asserts! (not (get stolen c)) ERR-ALREADY-STOLEN)
    (asserts! (< stacks-block-height (get unlock c)) ERR-CART-UNLOCKED)
    (asserts! (< used (steal-quota-of thief)) ERR-STEAL-LIMIT)
    (asserts! (not (and (is-some tpool) (is-eq tpool vpool))) ERR-SAME-POOL)   ;; no raids inside your own pool
    (try! (take-fee (var-get steal-fee)))
    (map-set steals-on {who: thief, day: day} (+ used u1))
    (let ((chance (+ (steal-chance thief (get miner c)) (if war POOL-WAR-BONUS u0))))
      (map-set carts id (merge c {stolen: true}))
      (map-set raids id {thief: thief, at: stacks-block-height, chance: chance, war: war, pool: tpool, settled: false, success: false, amount: u0, roll: u0})
      (print {event: "steal", thief: thief, victim: (get miner c), cart: id, chance: chance, pending: true, reveal-after: stacks-block-height, pool-war: war})
      (ok {pending: true, chance: chance, at: stacks-block-height}))))

(define-private (settle-raid-inner (id uint))
  (let ((r (unwrap! (map-get? raids id) ERR-NO-RAID))
        (c (unwrap! (map-get? carts id) ERR-NO-CART))
        (roll (unwrap! (raid-roll id) ERR-RAID-PENDING))
        (thief (get thief r))
        (ok-steal (< roll (get chance r)))
        (amt (if ok-steal (/ (get amount c) u10) u0)))
    (asserts! (not (get settled r)) ERR-NO-RAID)
    (map-set raids id (merge r {settled: true, success: ok-steal, amount: amt, roll: roll}))
    (map-set carts id (merge c {amount: (- (get amount c) amt)}))
    (if (> amt u0)
        (begin
          (var-set cart-escrow (- (var-get cart-escrow) amt))
          (try! (pay-out amt thief))
          (let ((s (stats-of thief)))
            (map-set stats thief (merge s {steals: (+ (get steals s) u1), stolen-amount: (+ (get stolen-amount s) amt)}))))
        true)
    (if (get war r)
      (match (get pool r) tp
        (let ((k {season: (contract-call? .hamr7-node current-season), pool: tp}) (w (get-pool-war (contract-call? .hamr7-node current-season) tp)))
          (map-set pool-war k {raids: (+ (get raids w) u1), wins: (+ (get wins w) (if ok-steal u1 u0)), amount: (+ (get amount w) amt)}))
        true)
      true)
    (print {event: "steal-settle", thief: thief, victim: (get miner c), cart: id, roll: roll, chance: (get chance r), success: ok-steal, amount: amt, pool-war: (get war r)})
    (ok {success: ok-steal, amount: amt, roll: roll, chance: (get chance r)})))

;; reveal a committed raid (anyone, never paused; the result is fixed by the commit block, whoever settles it)
(define-public (settle-raid (id uint)) (settle-raid-inner id))

(define-public (buy-shield (max-price uint))
  (let ((cur (default-to u0 (map-get? shield-until tx-sender)))
        (from (if (> cur stacks-block-height) cur stacks-block-height))
        (until (+ from (var-get shield-duration))))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= (var-get shield-price) max-price) ERR-FEE-CHANGED)
    (try! (take-fee (var-get shield-price)))
    (map-set shield-until tx-sender until)
    (print {event: "shield", who: tx-sender, until: until})
    (ok until)))

(define-public (grab-vein (nonce uint))
  (let ((who tx-sender)
        (h (pow-hash (var-get vein-seed) who nonce))
        (reward (/ (* (get-pool) (var-get vein-share)) u100)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (var-get vein-open) ERR-NO-VEIN)
    (asserts! (is-eq u0 (cooldown-left who)) ERR-COOLDOWN)
    (asserts! (< (hash-head h) (vein-target who)) ERR-BAD-POW)
    (asserts! (> reward u0) ERR-POOL-EMPTY)
    (var-set vein-open false)
    (var-set vein-count (+ (var-get vein-count) u1))
    (map-set veins (var-get vein-count) {winner: who, reward: reward, stx-height: stacks-block-height})
    (try! (pay-out reward who))
    (let ((s (stats-of who))) (map-set stats who (merge s {veins: (+ (get veins s) u1)})))
    (print {event: "vein-grab", who: who, reward: reward})
    (ok reward)))

(define-public (checkin)
  (let ((who tx-sender)
        (day (get-day))
        (reward (checkin-quote who)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (> (contract-call? .hamr7-hammer get-level who) u0) ERR-NO-HAMMER)
    (asserts! (is-eq u0 (cooldown-left who)) ERR-COOLDOWN)
    (asserts! (> (get blocks (stats-of who)) u0) ERR-NO-BLOCKS)
    (asserts! (> (recent-count who) u0) ERR-NO-RECENT)
    (asserts! (is-none (map-get? checked-in {who: who, day: day})) ERR-CHECKED-IN)
    (asserts! (> reward u0) ERR-POOL-EMPTY)
    (map-set checked-in {who: who, day: day} true)
    (try! (pay-out reward who))
    (let ((s (stats-of who))) (map-set stats who (merge s {checkins: (+ (get checkins s) u1)})))
    (print {event: "checkin", who: who, reward: reward, recent: (recent-count who)})
    (ok reward)))

(define-public (fund-pool (amount uint))
  (contract-call? .hamr7-token transfer amount tx-sender current-contract none))

(define-read-only (get-mining-info)
  {height: (var-get height),
   last-hash: (var-get last-hash),
   target: (var-get target),
   reward: (block-reward-at (var-get height)),
   halving-interval: (var-get halving-interval),
   next-halving: (* (+ u1 (/ (var-get height) (var-get halving-interval))) (var-get halving-interval)),
   adjust-interval: (var-get adjust-interval),
   target-spacing: (var-get target-spacing),
   epoch-start: (var-get epoch-start),
   stx-height: stacks-block-height,
   supply: (contract-call? .hamr7-token get-supply-info),
   pool: (get-pool),
   escrow: (var-get cart-escrow),
   vein-open: (var-get vein-open),
   vein-seed: (var-get vein-seed),
   vein-count: (var-get vein-count),
   pool-vein: (get-pool-vein),
   low-to-pool: (var-get low-to-pool),
   start-height: START-HEIGHT,
   epoch-height: (var-get epoch-height),
   paused: (var-get paused)})

(define-read-only (get-player-info (who principal))
  {stats: (stats-of who),
   referrer: (contract-call? .mine-referral get-referrer who),
   member: (contract-call? .mine-referral is-member who),
   invite-code: (contract-call? .mine-referral get-code who),
   ref-earnings: (default-to u0 (map-get? ref-earnings who)),
   ref-count: (contract-call? .mine-referral get-ref-count who),
   shield-until: (default-to u0 (map-get? shield-until who)),
   effective-target: (effective-target who),
   burned: (contract-call? .hamr7-token get-burned-by who),
   steals-today: (default-to u0 (map-get? steals-on {who: who, day: (get-day)})),
   checked-in-today: (is-some (map-get? checked-in {who: who, day: (get-day)})),
   activity-start: (activity-start who),
   cooldown-left: (cooldown-left who),
   recent-blocks: (recent-count who),
   checkin-quote: (checkin-quote who),
   steal-quota: (steal-quota-of who),
   balance: (unwrap-panic (contract-call? .hamr7-token get-balance who))})

(define-read-only (get-stats (who principal)) (stats-of who))
(define-read-only (get-block (h uint)) (map-get? blocks h))
(define-read-only (get-cart (id uint)) (map-get? carts id))
(define-read-only (get-vein (i uint)) (map-get? veins i))
(define-read-only (get-referrer (who principal)) (contract-call? .mine-referral get-referrer who))
(define-read-only (get-game-params)
  {cart-lock: (var-get cart-lock), steal-fee: (var-get steal-fee), steal-quota: (list (default-to u0 (map-get? steal-quota u1)) (default-to u0 (map-get? steal-quota u2)) (default-to u0 (map-get? steal-quota u3)) (default-to u0 (map-get? steal-quota u4)) (default-to u0 (map-get? steal-quota u5)) (default-to u0 (map-get? steal-quota u6))),
   shield-price: (var-get shield-price), shield-duration: (var-get shield-duration), vein-interval: (var-get vein-interval),
   vein-share: (var-get vein-share), checkin-reward: (var-get checkin-reward), day-length: (var-get day-length), ref-bps: REF-BPS,
   new-cooldown: (var-get new-cooldown), checkin-window: (var-get checkin-window), checkin-full: (var-get checkin-full)})

;; no configure-mining in v4: 50 HAMR / 210,000-block halving / 2,016-block retarget / 60 spacing are fixed (not shortened on testnet)

(define-public (configure-game (lock uint) (sfee uint) (sprice uint) (sdur uint) (vint uint) (vshare uint) (creward uint) (dlen uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    ;; tight bounds (security review): the owner can't stretch the raid window, enlarge veins or shorten the day enough to
    ;; turn raids into a way of draining other players' carts
    (asserts! (and (> lock u0) (<= lock MAX-CART-LOCK) (> sfee u0) (<= sfee MAX-GAME-FEE) (> sprice u0) (<= sprice MAX-GAME-FEE) (> sdur u0)
                   (> vint u0) (> vshare u0) (<= vshare MAX-VEIN-SHARE) (<= creward u1000000000) (>= dlen u144)) ERR-BAD-PARAM)
    (var-set cart-lock lock) (var-set steal-fee sfee)
    (var-set shield-price sprice) (var-set shield-duration sdur) (var-set vein-interval vint)
    (var-set vein-share vshare) (var-set checkin-reward creward) (var-set day-length dlen)
    (ok true)))

(define-public (configure-guard (cooldown uint) (window uint) (full uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= cooldown MIN-COOLDOWN) (<= cooldown u10000) (> window u0) (<= window u100000) (> full u0) (<= full RECENT-MAX)) ERR-BAD-PARAM)
    (var-set new-cooldown cooldown) (var-set checkin-window window) (var-set checkin-full full)
    (ok true)))

(define-public (set-paused (on bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "paused", on: on})
    (ok (var-set paused on))))

(define-public (set-steal-quota (lvl uint) (n uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= lvl u1) (<= lvl u6) (<= n MAX-STEAL-QUOTA)) ERR-BAD-PARAM)
    (ok (map-set steal-quota lvl n))))
