;;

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
(define-constant ERR-NOT-MINER (err u313))
(define-constant ERR-CART-UNLOCKED (err u314))
(define-constant ERR-ALREADY-STOLEN (err u315))
(define-constant ERR-STEAL-SELF (err u316))
(define-constant ERR-STEAL-LIMIT (err u317))
(define-constant ERR-NO-VEIN (err u320))
(define-constant ERR-POOL-EMPTY (err u321))
(define-constant ERR-CHECKED-IN (err u322))
(define-constant ERR-NO-HAMMER (err u323))
(define-constant ERR-REF-MINED (err u324))

(define-data-var halving-interval uint u210000)
(define-data-var adjust-interval uint u2016)
(define-data-var target-spacing uint u60)
(define-data-var initial-reward uint u5000000000)  ;; 50 MINE
(define-data-var target uint u5192296858534827628530496329220096)

(define-data-var cart-lock uint u6)
(define-data-var steal-fee uint u100000000)      ;; 1 MINE
(define-data-var steal-daily-limit uint u3)
(define-data-var shield-price uint u500000000)   ;; 5 MINE
(define-data-var shield-duration uint u100)
(define-data-var vein-interval uint u10)
(define-data-var vein-share uint u10)
(define-data-var checkin-reward uint u100000000)
(define-data-var day-length uint u144)

(define-data-var height uint u0)
(define-data-var last-hash (buff 32) (sha256 0x4d494e452067656e65736973)) ;; sha256("MINE genesis")
(define-data-var epoch-start uint stacks-block-height)
(define-data-var cart-escrow uint u0)
(define-data-var vein-open bool false)
(define-data-var vein-seed (buff 32) 0x)
(define-data-var vein-count uint u0)

(define-map blocks uint {miner: principal, hash: (buff 32), reward: uint, stx-height: uint})
(define-map referrer-of principal principal)
(define-map ref-earnings principal uint)
(define-map ref-count principal uint)
(define-map carts uint {miner: principal, amount: uint, unlock: uint, stolen: bool, claimed: bool})
(define-map steals-on {who: principal, day: uint} uint)
(define-map shield-until principal uint)
(define-map checked-in {who: principal, day: uint} bool)
(define-map stats principal {blocks: uint, mined: uint, steals: uint, stolen-amount: uint, veins: uint, checkins: uint})
(define-map veins uint {winner: principal, reward: uint, stx-height: uint})

(define-read-only (pow-hash (prev (buff 32)) (who principal) (nonce uint))
  (sha256 (sha256 (concat (concat prev (unwrap-panic (to-consensus-buff? who))) (unwrap-panic (to-consensus-buff? nonce))))))

(define-read-only (hash-head (h (buff 32)))
  (buff-to-uint-be (unwrap-panic (as-max-len? (unwrap-panic (slice? h u0 u16)) u16))))

(define-read-only (effective-target (who principal))
  (let ((m (contract-call? .mine-hammer get-multiplier who)))
    (* (/ (var-get target) u100) m)))

(define-read-only (block-reward-at (h uint))
  (let ((halvings (/ h (var-get halving-interval))))
    (if (>= halvings u64) u0 (/ (var-get initial-reward) (pow u2 halvings)))))

(define-read-only (get-pool)
  (- (unwrap-panic (contract-call? .mine-token get-balance current-contract)) (var-get cart-escrow)))

(define-read-only (get-day) (/ burn-block-height (var-get day-length)))

(define-private (stats-of (who principal))
  (default-to {blocks: u0, mined: u0, steals: u0, stolen-amount: u0, veins: u0, checkins: u0} (map-get? stats who)))

(define-private (pay-out (amount uint) (to principal))
  (begin
    (try! (as-contract? ((with-ft .mine-token "mine" amount))
      (try! (contract-call? .mine-token transfer amount tx-sender to none))))
    (ok true)))

(define-private (take-fee (fee uint))
  (let ((half (/ fee u2)))
    (if (> half u0) (try! (contract-call? .mine-token burn half)) true)
    (try! (contract-call? .mine-token transfer (- fee half) tx-sender current-contract none))
    (ok true)))

(define-private (bind (ref principal))
  (begin
    (asserts! (not (is-eq ref tx-sender)) ERR-REF-SELF)
    (asserts! (is-none (map-get? referrer-of tx-sender)) ERR-REF-BOUND)
    (asserts! (is-eq u0 (get blocks (stats-of tx-sender))) ERR-REF-MINED)
    (map-set referrer-of tx-sender ref)
    (map-set ref-count ref (+ u1 (default-to u0 (map-get? ref-count ref))))
    (print {event: "bind-referrer", who: tx-sender, referrer: ref})
    (ok true)))

(define-public (bind-referrer (ref principal)) (bind ref))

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
        (mined (contract-call? .mine-token get-total-mined))
        (base (block-reward-at hgt))
        (reward (if (> (+ mined base) MAX-SUPPLY) (- MAX-SUPPLY mined) base)))
    (match ref r (if (is-none (map-get? referrer-of miner)) (try! (bind r)) true) true)
    (asserts! (< (hash-head h) (effective-target miner)) ERR-BAD-POW)
    (asserts! (> reward u0) ERR-MINING-DONE)
    (let ((referrer (map-get? referrer-of miner))
          (ref-cut (if (is-some referrer) (/ (* reward REF-BPS) u10000) u0))
          (miner-part (- reward ref-cut))
          (new-height (+ hgt u1))
          (s (stats-of miner)))
      (try! (contract-call? .mine-token mint miner-part current-contract))
      (var-set cart-escrow (+ (var-get cart-escrow) miner-part))
      (map-set carts new-height {miner: miner, amount: miner-part, unlock: (+ stacks-block-height (var-get cart-lock)), stolen: false, claimed: false})
      (match referrer rr
        (begin
          (try! (contract-call? .mine-token mint ref-cut rr))
          (map-set ref-earnings rr (+ ref-cut (default-to u0 (map-get? ref-earnings rr)))))
        true)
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
    (asserts! (is-eq who (get miner c)) ERR-NOT-MINER)
    (asserts! (not (get claimed c)) ERR-CART-CLAIMED)
    (asserts! (>= stacks-block-height (get unlock c)) ERR-CART-LOCKED)
    (map-set carts id (merge c {claimed: true}))
    (var-set cart-escrow (- (var-get cart-escrow) (get amount c)))
    (try! (pay-out (get amount c) who))
    (ok (get amount c))))

(define-read-only (steal-chance (thief principal) (victim principal))
  (let ((tl (contract-call? .mine-hammer get-level thief))
        (vl (contract-call? .mine-hammer get-level victim))
        (plus (+ u30 (* u10 tl)))
        (minus (* u10 vl))
        (raw (if (> plus minus) (- plus minus) u0))
        (base (if (< raw u5) u5 (if (> raw u80) u80 raw))))
    (if (> (default-to u0 (map-get? shield-until victim)) stacks-block-height) (/ base u2) base)))

(define-public (steal (id uint))
  (let ((c (unwrap! (map-get? carts id) ERR-NO-CART))
        (thief tx-sender)
        (day (get-day))
        (used (default-to u0 (map-get? steals-on {who: thief, day: day}))))
    (asserts! (not (is-eq thief (get miner c))) ERR-STEAL-SELF)
    (asserts! (not (get claimed c)) ERR-CART-CLAIMED)
    (asserts! (not (get stolen c)) ERR-ALREADY-STOLEN)
    (asserts! (< stacks-block-height (get unlock c)) ERR-CART-UNLOCKED)
    (asserts! (< used (var-get steal-daily-limit)) ERR-STEAL-LIMIT)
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

(define-public (buy-shield)
  (let ((cur (default-to u0 (map-get? shield-until tx-sender)))
        (from (if (> cur stacks-block-height) cur stacks-block-height))
        (until (+ from (var-get shield-duration))))
    (try! (take-fee (var-get shield-price)))
    (map-set shield-until tx-sender until)
    (print {event: "shield", who: tx-sender, until: until})
    (ok until)))

(define-public (grab-vein (nonce uint))
  (let ((who tx-sender)
        (h (pow-hash (var-get vein-seed) who nonce))
        (reward (/ (* (get-pool) (var-get vein-share)) u100)))
    (asserts! (var-get vein-open) ERR-NO-VEIN)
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
        (cap (/ (get-pool) u1000))
        (reward (if (< (var-get checkin-reward) cap) (var-get checkin-reward) cap)))
    (asserts! (> (contract-call? .mine-hammer get-level who) u0) ERR-NO-HAMMER)
    (asserts! (is-none (map-get? checked-in {who: who, day: day})) ERR-CHECKED-IN)
    (asserts! (> reward u0) ERR-POOL-EMPTY)
    (map-set checked-in {who: who, day: day} true)
    (try! (pay-out reward who))
    (let ((s (stats-of who))) (map-set stats who (merge s {checkins: (+ (get checkins s) u1)})))
    (ok reward)))

(define-public (fund-pool (amount uint))
  (contract-call? .mine-token transfer amount tx-sender current-contract none))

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
   supply: (contract-call? .mine-token get-supply-info),
   pool: (get-pool),
   escrow: (var-get cart-escrow),
   vein-open: (var-get vein-open),
   vein-seed: (var-get vein-seed),
   vein-count: (var-get vein-count)})

(define-read-only (get-player-info (who principal))
  {stats: (stats-of who),
   referrer: (map-get? referrer-of who),
   ref-earnings: (default-to u0 (map-get? ref-earnings who)),
   ref-count: (default-to u0 (map-get? ref-count who)),
   shield-until: (default-to u0 (map-get? shield-until who)),
   effective-target: (effective-target who),
   burned: (contract-call? .mine-token get-burned-by who),
   steals-today: (default-to u0 (map-get? steals-on {who: who, day: (get-day)})),
   checked-in-today: (is-some (map-get? checked-in {who: who, day: (get-day)})),
   balance: (unwrap-panic (contract-call? .mine-token get-balance who))})

(define-read-only (get-block (h uint)) (map-get? blocks h))
(define-read-only (get-cart (id uint)) (map-get? carts id))
(define-read-only (get-vein (i uint)) (map-get? veins i))
(define-read-only (get-referrer (who principal)) (map-get? referrer-of who))
(define-read-only (get-game-params)
  {cart-lock: (var-get cart-lock), steal-fee: (var-get steal-fee), steal-daily-limit: (var-get steal-daily-limit),
   shield-price: (var-get shield-price), shield-duration: (var-get shield-duration), vein-interval: (var-get vein-interval),
   vein-share: (var-get vein-share), checkin-reward: (var-get checkin-reward), day-length: (var-get day-length), ref-bps: REF-BPS})

(define-public (configure-mining (halving uint) (adjust uint) (spacing uint) (reward uint) (tgt uint))
  (begin
    (asserts! (is-eq tx-sender OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (var-get height) u0) ERR-STARTED)
    (asserts! (and (> halving u0) (> adjust u0) (> spacing u0) (> reward u0) (<= reward MAX-SUPPLY) (> tgt u0) (<= tgt POW-LIMIT)) ERR-BAD-PARAM)
    (var-set halving-interval halving)
    (var-set adjust-interval adjust)
    (var-set target-spacing spacing)
    (var-set initial-reward reward)
    (var-set target tgt)
    (var-set epoch-start stacks-block-height)
    (ok true)))

(define-public (configure-game (lock uint) (sfee uint) (slimit uint) (sprice uint) (sdur uint) (vint uint) (vshare uint) (creward uint) (dlen uint))
  (begin
    (asserts! (is-eq tx-sender OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (and (> lock u0) (<= lock u1000) (> sfee u0) (> slimit u0) (<= slimit u100) (> sprice u0) (> sdur u0)
                   (> vint u0) (> vshare u0) (<= vshare u50) (<= creward u1000000000) (> dlen u0)) ERR-BAD-PARAM)
    (var-set cart-lock lock) (var-set steal-fee sfee) (var-set steal-daily-limit slimit)
    (var-set shield-price sprice) (var-set shield-duration sdur) (var-set vein-interval vint)
    (var-set vein-share vshare) (var-set checkin-reward creward) (var-set day-length dlen)
    (ok true)))
