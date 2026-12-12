;; Thunder Hammer mining core, security release (hamr2-core), 2026-12-10.
;; Changes vs hamr-core: steal is direct-call only (no revert-on-loss wrapper), raid/shield callers pass the max fee they accept,
;; fee caps, emergency pause for new actions (claim-cart never paused), owner checks use contract-caller.
;; The owner has no function that mints, moves or burns player tokens, carts or the reward pool.

(define-constant OWNER tx-sender)
(define-constant MAX-SUPPLY u2100000000000000)
(define-constant POW-LIMIT u21267647932558653966460912964485513216)
(define-constant REF-BPS u500)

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
(define-constant MAX-GAME-FEE u10000000000) ;; raid fee / shield price can never exceed 100 HAMR
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
;; emergency switch: stops mining, raids, shields, veins and check-ins. claim-cart is NEVER paused, so mined rewards can always be collected.
(define-data-var paused bool false)
(define-read-only (is-paused) (var-get paused))

(define-data-var halving-interval uint u210000)
(define-data-var adjust-interval uint u2016)
(define-data-var target-spacing uint u60)
(define-data-var initial-reward uint u5000000000)  ;; 50 HAMR
(define-data-var target uint u5192296858534827628530496329220096)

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

(define-data-var height uint u0)
(define-data-var last-hash (buff 32) (sha256 0x48414d522067656e65736973)) ;; sha256("HAMR genesis")
(define-data-var epoch-start uint stacks-block-height)
(define-data-var cart-escrow uint u0)
(define-data-var vein-open bool false)
(define-data-var vein-seed (buff 32) 0x)
(define-data-var vein-count uint u0)

(define-map blocks uint {miner: principal, hash: (buff 32), reward: uint, stx-height: uint})
(define-map ref-earnings principal uint)
(define-map carts uint {miner: principal, amount: uint, unlock: uint, stolen: bool, claimed: bool})
(define-map steals-on {who: principal, day: uint} uint)
(define-map shield-until principal uint)
(define-map checked-in {who: principal, day: uint} bool)
(define-map stats principal {blocks: uint, mined: uint, steals: uint, stolen-amount: uint, veins: uint, checkins: uint})
(define-map veins uint {winner: principal, reward: uint, stx-height: uint})
(define-map first-mined principal uint)
(define-map recent-blocks principal (list 10 uint))

(define-read-only (pow-hash (prev (buff 32)) (who principal) (nonce uint))
  (sha256 (sha256 (concat (concat prev (unwrap-panic (to-consensus-buff? who))) (unwrap-panic (to-consensus-buff? nonce))))))

(define-read-only (hash-head (h (buff 32)))
  (buff-to-uint-be (unwrap-panic (as-max-len? (unwrap-panic (slice? h u0 u16)) u16))))

(define-read-only (effective-target (who principal))
  (let ((m (contract-call? .hamr2-hammer get-multiplier who)))
    (* (/ (var-get target) u100) m)))

(define-read-only (block-reward-at (h uint))
  (let ((halvings (/ h (var-get halving-interval))))
    (if (>= halvings u64) u0 (/ (var-get initial-reward) (pow u2 halvings)))))

(define-read-only (get-pool)
  (- (unwrap-panic (contract-call? .hamr2-token get-balance current-contract)) (var-get cart-escrow)))

(define-read-only (get-day) (/ burn-block-height (var-get day-length)))

(define-private (stats-of (who principal))
  (default-to {blocks: u0, mined: u0, steals: u0, stolen-amount: u0, veins: u0, checkins: u0} (map-get? stats who)))

(define-read-only (activity-start (who principal))
  (let ((a (contract-call? .hamr2-hammer get-claimed-at who))
        (b (map-get? first-mined who)))
    (match a x (match b y (some (if (< x y) x y)) (some x)) b)))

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
  (default-to u0 (map-get? steal-quota (contract-call? .hamr2-hammer get-level who))))

(define-private (push-recent (who principal) (h uint))
  (let ((lst (default-to (list) (map-get? recent-blocks who)))
        (trimmed (if (>= (len lst) RECENT-MAX) (default-to (list) (slice? lst u1 RECENT-MAX)) lst)))
    (map-set recent-blocks who (unwrap-panic (as-max-len? (append trimmed h) u10)))))

(define-private (pay-out (amount uint) (to principal))
  (begin
    (try! (as-contract? ((with-ft .hamr2-token "hamr" amount))
      (try! (contract-call? .hamr2-token transfer amount tx-sender to none))))
    (ok true)))

;; steal / shield fee: 1/3 burned, 1/3 reward pool, 1/3 dev wallet (pool takes the rounding remainder)
(define-private (take-fee (fee uint))
  (let ((third (/ fee u3))
        (pool-part (- fee (* third u2))))
    (if (> third u0) (try! (contract-call? .hamr2-token burn third)) true)
    (if (> third u0) (try! (contract-call? .hamr2-token transfer third tx-sender (contract-call? .hamr2-hammer get-dev-wallet) none)) true)
    (try! (contract-call? .hamr2-token transfer pool-part tx-sender current-contract none))
    (print {event: "fee-split", fee: fee, burned: third, dev: third, pool: pool-part})
    (ok true)))

;; invites live in mine-referral (shared with the hammer contract); binding goes through it
(define-public (bind-referrer (ref principal)) (contract-call? .mine-referral bind ref))

(define-private (retarget)
  (let ((expected (* (var-get adjust-interval) (var-get target-spacing)))
        (raw (- stacks-block-height (var-get epoch-start)))
        (actual (if (< raw (/ expected u4)) (/ expected u4) (if (> raw (* expected u4)) (* expected u4) raw)))
        (old (var-get target))
        (scaled (if (> old u1267650600228229401496703205376) (* (/ old expected) actual) (/ (* old actual) expected)))
        (new (if (> scaled POW-LIMIT) POW-LIMIT (if (is-eq scaled u0) u1 scaled))))
    (var-set target new)
    (var-set epoch-start stacks-block-height)
    (print {event: "retarget", old: old, new: new, actual: raw, expected: expected})
    new))

(define-public (mine (nonce uint) (ref (optional principal)))
  (let ((miner tx-sender)
        (h (pow-hash (var-get last-hash) miner nonce))
        (hgt (var-get height))
        (mined (contract-call? .hamr2-token get-total-mined))
        (base (block-reward-at hgt))
        (reward (if (> (+ mined base) MAX-SUPPLY) (- MAX-SUPPLY mined) base)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (match ref r (if (contract-call? .mine-referral is-member miner) true (begin (try! (contract-call? .mine-referral bind r)) true)) true)
    (asserts! (contract-call? .mine-referral is-member miner) ERR-NO-REFERRER)
    (asserts! (< (hash-head h) (effective-target miner)) ERR-BAD-POW)
    (asserts! (> reward u0) ERR-MINING-DONE)
    (let ((s (stats-of miner))
          (referrer (contract-call? .mine-referral get-referrer miner))
          (ref-cut (if (and (is-some referrer) (> (get blocks s) u0)) (/ (* reward REF-BPS) u10000) u0))
          (miner-part (- reward ref-cut))
          (new-height (+ hgt u1)))
      (try! (contract-call? .hamr2-token mint miner-part current-contract))
      (var-set cart-escrow (+ (var-get cart-escrow) miner-part))
      (map-set carts new-height {miner: miner, amount: miner-part, unlock: (+ stacks-block-height (var-get cart-lock)), stolen: false, claimed: false})
      (match referrer rr
        (if (> ref-cut u0)
          (begin
            (try! (contract-call? .hamr2-token mint ref-cut rr))
            (map-set ref-earnings rr (+ ref-cut (default-to u0 (map-get? ref-earnings rr)))))
          true)
        true)
      (if (is-none (map-get? first-mined miner)) (map-set first-mined miner stacks-block-height) true)
      (push-recent miner new-height)
      (map-set stats miner (merge s {blocks: (+ (get blocks s) u1), mined: (+ (get mined s) miner-part)}))
      (map-set blocks new-height {miner: miner, hash: h, reward: reward, stx-height: stacks-block-height})
      (var-set last-hash h)
      (var-set height new-height)
      (if (is-eq u0 (mod new-height (var-get adjust-interval))) (begin (retarget) true) true)
      (if (and (is-eq u0 (mod new-height (var-get vein-interval))) (not (var-get vein-open)))
          (begin (var-set vein-open true) (var-set vein-seed h) (print {event: "vein-open", seed: h, at: new-height}) true)
          true)
      (print {event: "block", height: new-height, miner: miner, hash: h, reward: reward, referrer: referrer, ref-cut: ref-cut})
      (ok {height: new-height, reward: reward, miner-part: miner-part, ref-cut: ref-cut}))))

(define-public (claim-cart (id uint))
  (let ((c (unwrap! (map-get? carts id) ERR-NO-CART))
        (who tx-sender))
    (asserts! (is-eq who (get miner c)) ERR-NOT-HAMRR)
    (asserts! (not (get claimed c)) ERR-CART-CLAIMED)
    (asserts! (>= stacks-block-height (get unlock c)) ERR-CART-LOCKED)
    (map-set carts id (merge c {claimed: true}))
    (var-set cart-escrow (- (var-get cart-escrow) (get amount c)))
    (try! (pay-out (get amount c) who))
    (ok (get amount c))))

(define-read-only (steal-chance (thief principal) (victim principal))
  (let ((tl (contract-call? .hamr2-hammer get-level thief))
        (vl (contract-call? .hamr2-hammer get-level victim))
        (plus (+ u30 (* u10 tl)))
        (minus (* u10 vl))
        (raw (if (> plus minus) (- plus minus) u0))
        (base (if (< raw u5) u5 (if (> raw u80) u80 raw))))
    (if (> (default-to u0 (map-get? shield-until victim)) stacks-block-height) (/ base u2) base)))

(define-public (steal (id uint) (max-fee uint))
  (let ((c (unwrap! (map-get? carts id) ERR-NO-CART))
        (thief tx-sender)
        (day (get-day))
        (used (default-to u0 (map-get? steals-on {who: thief, day: day}))))
    ;; direct calls only: a wrapper contract could otherwise abort the whole tx whenever the roll fails (free retries)
    (asserts! (is-eq contract-caller tx-sender) ERR-DIRECT-ONLY)
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= (var-get steal-fee) max-fee) ERR-FEE-CHANGED)
    (asserts! (>= (contract-call? .hamr2-hammer get-level thief) u2) ERR-HAMMER-LOW)
    (asserts! (is-eq u0 (cooldown-left thief)) ERR-COOLDOWN)
    (asserts! (not (is-eq thief (get miner c))) ERR-STEAL-SELF)
    (asserts! (not (get claimed c)) ERR-CART-CLAIMED)
    (asserts! (not (get stolen c)) ERR-ALREADY-STOLEN)
    (asserts! (< stacks-block-height (get unlock c)) ERR-CART-UNLOCKED)
    (asserts! (< used (steal-quota-of thief)) ERR-STEAL-LIMIT)
    (try! (take-fee (var-get steal-fee)))
    (map-set steals-on {who: thief, day: day} (+ used u1))
    (let ((seed (unwrap-panic (get-stacks-block-info? id-header-hash (- stacks-block-height u1))))
          (roll (mod (hash-head (sha256 (concat (concat seed (unwrap-panic (to-consensus-buff? thief))) (unwrap-panic (to-consensus-buff? id))))) u100))
          (chance (steal-chance thief (get miner c)))
          (ok-steal (< roll chance))
          (amt (if ok-steal (/ (get amount c) u10) u0)))
      (map-set carts id (merge c {stolen: true, amount: (- (get amount c) amt)}))
      (if (> amt u0)
          (begin
            (var-set cart-escrow (- (var-get cart-escrow) amt))
            (try! (pay-out amt thief))
            (let ((s (stats-of thief)))
              (map-set stats thief (merge s {steals: (+ (get steals s) u1), stolen-amount: (+ (get stolen-amount s) amt)}))))
          true)
      (print {event: "steal", thief: thief, victim: (get miner c), cart: id, roll: roll, chance: chance, success: ok-steal, amount: amt})
      (ok {success: ok-steal, amount: amt, roll: roll, chance: chance}))))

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
    (asserts! (< (hash-head h) (effective-target who)) ERR-BAD-POW)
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
    (asserts! (> (contract-call? .hamr2-hammer get-level who) u0) ERR-NO-HAMMER)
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
  (contract-call? .hamr2-token transfer amount tx-sender current-contract none))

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
   supply: (contract-call? .hamr2-token get-supply-info),
   pool: (get-pool),
   escrow: (var-get cart-escrow),
   vein-open: (var-get vein-open),
   vein-seed: (var-get vein-seed),
   vein-count: (var-get vein-count),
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
   burned: (contract-call? .hamr2-token get-burned-by who),
   steals-today: (default-to u0 (map-get? steals-on {who: who, day: (get-day)})),
   checked-in-today: (is-some (map-get? checked-in {who: who, day: (get-day)})),
   activity-start: (activity-start who),
   cooldown-left: (cooldown-left who),
   recent-blocks: (recent-count who),
   checkin-quote: (checkin-quote who),
   steal-quota: (steal-quota-of who),
   balance: (unwrap-panic (contract-call? .hamr2-token get-balance who))})

(define-read-only (get-block (h uint)) (map-get? blocks h))
(define-read-only (get-cart (id uint)) (map-get? carts id))
(define-read-only (get-vein (i uint)) (map-get? veins i))
(define-read-only (get-referrer (who principal)) (contract-call? .mine-referral get-referrer who))
(define-read-only (get-game-params)
  {cart-lock: (var-get cart-lock), steal-fee: (var-get steal-fee), steal-quota: (list (default-to u0 (map-get? steal-quota u1)) (default-to u0 (map-get? steal-quota u2)) (default-to u0 (map-get? steal-quota u3)) (default-to u0 (map-get? steal-quota u4)) (default-to u0 (map-get? steal-quota u5))),
   shield-price: (var-get shield-price), shield-duration: (var-get shield-duration), vein-interval: (var-get vein-interval),
   vein-share: (var-get vein-share), checkin-reward: (var-get checkin-reward), day-length: (var-get day-length), ref-bps: REF-BPS,
   new-cooldown: (var-get new-cooldown), checkin-window: (var-get checkin-window), checkin-full: (var-get checkin-full)})

(define-public (configure-mining (halving uint) (adjust uint) (spacing uint) (reward uint) (tgt uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (var-get height) u0) ERR-STARTED)
    (asserts! (and (> halving u0) (> adjust u0) (> spacing u0) (> reward u0) (<= reward MAX-SUPPLY) (> tgt u0) (<= tgt POW-LIMIT)) ERR-BAD-PARAM)
    (var-set halving-interval halving)
    (var-set adjust-interval adjust)
    (var-set target-spacing spacing)
    (var-set initial-reward reward)
    (var-set target tgt)
    (var-set epoch-start stacks-block-height)
    (ok true)))

(define-public (configure-game (lock uint) (sfee uint) (sprice uint) (sdur uint) (vint uint) (vshare uint) (creward uint) (dlen uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (> lock u0) (<= lock u1000) (> sfee u0) (<= sfee MAX-GAME-FEE) (> sprice u0) (<= sprice MAX-GAME-FEE) (> sdur u0)
                   (> vint u0) (> vshare u0) (<= vshare u50) (<= creward u1000000000) (> dlen u0)) ERR-BAD-PARAM)
    (var-set cart-lock lock) (var-set steal-fee sfee)
    (var-set shield-price sprice) (var-set shield-duration sdur) (var-set vein-interval vint)
    (var-set vein-share vshare) (var-set checkin-reward creward) (var-set day-length dlen)
    (ok true)))

(define-public (configure-guard (cooldown uint) (window uint) (full uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (<= cooldown u10000) (> window u0) (<= window u100000) (> full u0) (<= full RECENT-MAX)) ERR-BAD-PARAM)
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
    (asserts! (and (>= lvl u1) (<= lvl u5) (<= n u100)) ERR-BAD-PARAM)
    (ok (map-set steal-quota lvl n))))
