;; Thunder Hammer (HAMR) node = mining pool, v4 (hamr8-node), testnet, 2026-12-12.
;; Same rules as hamr4-node, on the v4 token (hamr8-token), with two changes:
;;  - Blocks are credited automatically: hamr8-core calls on-block in the mining tx (only hamr8-core may call it), so there
;;    is no credit-blocks / heights list any more. A block counts for the miner's pool if the miner is a member and the
;;    pool is an active node at that moment.
;;  - Treasury spending: the pool owner (the node) may spend its pool treasury ONLY on in-game items for its own members
;;    through hamr8-items (gift-rename-cards / gift-bubble); those items burn 100% of the price. There is still no way to
;;    withdraw or transfer treasury HAMR to any address.
;;
;; Every node is a mining pool. Rules (all fixed at deploy time):
;; - Become a node by staking at least MIN-STAKE = 4,000 HAMR; a node may top up without any upper limit.
;;   At most MAX-NODES = 2,100 nodes. When all seats are taken, a newcomer must stake MORE than the smallest node;
;;   that node is displaced: its whole stake moves into its own exit queue (never confiscated) and it keeps every reward
;;   it earned. Among equal smallest stakes the most recent joiner is displaced.
;; - Exit: all, or part leaving >= 4,000 HAMR. The HAMR waits EXIT-DELAY = 10,080 Stacks blocks, then only the owner can
;;   withdraw it.
;; - Each node has a pool page (name, avatar, bio). Any player may join ONE pool at a time (own signature) and leave
;;   any time. A block mined by a member (hamr2-core block record) after joining counts for that pool once someone
;;   submits its height (credit-blocks, join-pool, leave-pool; anyone may submit, each block counts once).
;; - Market fees (hamr8-market / hamr8-orderbook send 0.5% of each trade here) are the ONLY reward source; nothing is
;;   minted. Each deposit is split:
;;     60% (STAKE-PART-BPS) by node weight = sqrt(stake)  (diminishing: 4x the stake earns 2x the weight)
;;     40% into the current season's activity pot, paid after the season closes in proportion to each pool's
;;         credited member blocks in that season (pts / total-pts). A season with no credited blocks rolls its pot
;;         into the current season (rollover, anyone may call).
;;   With no node, the stake part waits as "undistributed" and goes to the nodes at the next deposit / distribute.
;; - Season = SEASON-LEN = 10,080 Stacks blocks from deploy; blocks of a season may be credited until GRACE = 1,440
;;   blocks after it ends; its activity pot is claimable from then on.
;; - Only the node itself can claim its rewards or withdraw its exit; payouts always go to that node.
;; - Admin powers: pause NEW stakes / new pools, register a reward asset, clear an abusive pool name/bio.
;;   No admin function moves, freezes or confiscates any stake, exit or reward. Pause never blocks exit / withdraw /
;;   claim / join / leave.
;; - Testnet only, unaudited. No yield promise: rewards depend entirely on market activity.

(use-trait ft .hamr-ft-trait.sip-010-trait)

(define-constant OWNER tx-sender)
(define-constant STX-KEY current-contract)            ;; reward-asset key for STX
(define-constant MIN-STAKE u400000000000)            ;; 4,000 HAMR (8 decimals); no upper limit per node
(define-constant MAX-NODES u2100)
(define-constant EXIT-DELAY u10080)                   ;; Stacks blocks
(define-constant PREC u1000000000000)                 ;; 1e12 accumulator precision
(define-constant STAKE-PART-BPS u6000)                ;; 60% by sqrt(stake), 40% by season pool blocks
(define-constant SEASON-LEN u10080)                   ;; Stacks blocks per season
(define-constant GRACE u1440)                         ;; credit window after a season ends
(define-constant GENESIS stacks-block-height)          ;; season 0 starts at deploy
;; guild entry fee: grows with the pool's member count; 50% burned (hamr8-token.burn by the joiner), 50% to the pool
;; treasury. Treasury HAMR has NO payout path in this contract (no withdraw, no transfer to anyone, owner included);
;; spending it on members' in-game items needs a future items contract that accepts a recipient.
(define-constant JOIN-BASE u100000000)                ;; 1 HAMR
(define-constant JOIN-STEP u10000000)                 ;; +0.1 HAMR per current member
(define-constant JOIN-CAP u2000000000)                ;; at most 20 HAMR
(define-constant MAX-UINT u340282366920938463463374607431768211455)
(define-constant IDX50 (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19 u20 u21 u22 u23 u24 u25 u26 u27 u28 u29 u30 u31 u32 u33 u34 u35 u36 u37 u38 u39 u40 u41 u42 u43 u44 u45 u46 u47 u48 u49))
(define-constant OUT42 (list u0 u50 u100 u150 u200 u250 u300 u350 u400 u450 u500 u550 u600 u650 u700 u750 u800 u850 u900 u950 u1000 u1050 u1100 u1150 u1200 u1250 u1300 u1350 u1400 u1450 u1500 u1550 u1600 u1650 u1700 u1750 u1800 u1850 u1900 u1950 u2000 u2050))

(define-constant ERR-NOT-AUTHORIZED (err u1700))
(define-constant ERR-PAUSED (err u1701))
(define-constant ERR-AMOUNT (err u1702))
(define-constant ERR-BELOW-MIN (err u1703))
(define-constant ERR-SEATS-FULL (err u1704))
(define-constant ERR-NOT-NODE (err u1705))
(define-constant ERR-REMAINDER (err u1706))
(define-constant ERR-NO-EXIT (err u1707))
(define-constant ERR-EXIT-LOCKED (err u1708))
(define-constant ERR-ASSET (err u1709))
(define-constant ERR-EXISTS (err u1710))
(define-constant ERR-NOTHING (err u1711))
(define-constant ERR-TOO-MANY (err u1712))
(define-constant ERR-POOL-INACTIVE (err u1713))
(define-constant ERR-SAME-POOL (err u1714))
(define-constant ERR-NOT-MEMBER (err u1715))
(define-constant ERR-SEASON-OPEN (err u1716))
(define-constant ERR-CLAIMED (err u1717))
(define-constant ERR-FEE-CHANGED (err u1718))

(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))

(define-data-var paused bool false)          ;; stops new stakes / top-ups / new pools only
;; one-way switch (security review 2026-12-13): once the reward-asset list is sealed nobody can register another token,
;; so no new token contract can ever be routed through this contract or the markets that require a node asset
(define-data-var assets-sealed bool false)
(define-constant ERR-ASSETS-SEALED (err u1722))
(define-read-only (is-assets-sealed) (var-get assets-sealed))
(define-data-var total-active uint u0)       ;; sum of node stakes
(define-data-var total-weight uint u0)       ;; sum of sqrt(stake)
(define-data-var total-exiting uint u0)
(define-data-var node-count uint u0)
(define-data-var member-count uint u0)
(define-data-var total-treasury uint u0)   ;; HAMR held for all pool treasuries
(define-data-var total-join-burned uint u0)
(define-map treasury principal uint)

(define-map nodes principal {stake: uint, weight: uint, joined: uint, seat: uint})
(define-map seats uint {who: principal, stake: uint, joined: uint})
(define-map exits principal {amount: uint, unlock: uint})
(define-map pools principal {name: (string-utf8 24), avatar: uint, bio: (string-utf8 80), members: uint, blocks: uint, created: uint})
(define-map members principal {pool: principal, joined: uint})
;; per-pool member index (append-only, each address once per pool; read-only helper for the App)
(define-map pool-n principal uint)
(define-map pool-at {pool: principal, i: uint} principal)
(define-map pool-seen {pool: principal, who: principal} bool)
(define-constant IDX20 (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19))
(define-map credited uint principal)                          ;; core block height -> pool it counted for
(define-map season-pts {season: uint, pool: principal} uint)
(define-map seasons uint {pts: uint})
(define-map pots {asset: principal, season: uint} {pot: uint, paid: uint})
(define-map season-claims {asset: principal, season: uint, who: principal} uint)

(define-map assets principal {symbol: (string-ascii 12), acc: uint, carry: uint, undistributed: uint, total-in: uint, total-claimed: uint})
(define-data-var asset-keys (list 10 principal) (list))
(define-map accounts {asset: principal, who: principal} {snap: uint, owed: uint})

(map-set assets STX-KEY {symbol: "STX", acc: u0, carry: u0, undistributed: u0, total-in: u0, total-claimed: u0})
(map-set assets .hamr8-token {symbol: "HAMR", acc: u0, carry: u0, undistributed: u0, total-in: u0, total-claimed: u0})
(var-set asset-keys (list .hamr8-token STX-KEY))

;; ---------- read-only ----------
(define-read-only (weight-of (amt uint)) (sqrti amt))
(define-read-only (current-season) (/ (- stacks-block-height GENESIS) SEASON-LEN))
(define-read-only (season-of (h uint)) (if (< h GENESIS) u0 (/ (- h GENESIS) SEASON-LEN)))
(define-read-only (season-end (s uint)) (+ GENESIS (* (+ s u1) SEASON-LEN)))
(define-read-only (season-closed (s uint)) (>= stacks-block-height (+ (season-end s) GRACE)))
(define-private (credit-open (s uint)) (< stacks-block-height (+ (season-end s) GRACE)))

(define-read-only (get-config)
  {min-stake: MIN-STAKE, max-nodes: MAX-NODES, exit-delay: EXIT-DELAY, prec: PREC, stake-part-bps: STAKE-PART-BPS,
   season-len: SEASON-LEN, grace: GRACE, genesis: GENESIS, season: (current-season), paused: (var-get paused), owner: OWNER,
   total-active: (var-get total-active), total-weight: (var-get total-weight), total-exiting: (var-get total-exiting),
   node-count: (var-get node-count), member-count: (var-get member-count), total-treasury: (var-get total-treasury),
   total-join-burned: (var-get total-join-burned), join-base: JOIN-BASE, join-step: JOIN-STEP, join-cap: JOIN-CAP, stx-key: STX-KEY, height: stacks-block-height})
(define-read-only (get-stx-key) STX-KEY)
(define-read-only (get-node (who principal)) (map-get? nodes who))
(define-read-only (get-stake (who principal)) (default-to u0 (get stake (map-get? nodes who))))
(define-read-only (get-weight (who principal)) (default-to u0 (get weight (map-get? nodes who))))
(define-read-only (is-node (who principal)) (is-some (map-get? nodes who)))
(define-read-only (get-exit (who principal)) (map-get? exits who))
(define-read-only (get-seat (i uint)) (map-get? seats i))
(define-read-only (get-member (who principal)) (map-get? members who))
(define-read-only (get-credited (h uint)) (map-get? credited h))
(define-read-only (get-asset (key principal)) (map-get? assets key))
(define-read-only (get-asset-keys) (var-get asset-keys))
(define-read-only (is-reward-asset (key principal)) (is-some (map-get? assets key)))
(define-read-only (get-share-bps (who principal))
  (let ((t (var-get total-weight))) (if (is-eq t u0) u0 (/ (* (get-weight who) u10000) t))))
(define-read-only (get-season (s uint))
  {season: s, pts: (default-to u0 (get pts (map-get? seasons s))), end: (season-end s), closed: (season-closed s)})
(define-read-only (get-pool-pts (s uint) (p principal)) (default-to u0 (map-get? season-pts {season: s, pool: p})))
(define-read-only (get-pot (key principal) (s uint)) (default-to {pot: u0, paid: u0} (map-get? pots {asset: key, season: s})))

(define-read-only (join-fee (p principal))
  (let ((f (+ JOIN-BASE (* JOIN-STEP (default-to u0 (get members (map-get? pools p)))))))
    (if (> f JOIN-CAP) JOIN-CAP f)))
(define-read-only (get-treasury (p principal)) (default-to u0 (map-get? treasury p)))
(define-read-only (get-pool (p principal))
  (match (map-get? pools p) info
    (some (merge info {owner: p, active: (is-node p), stake: (get-stake p), weight: (get-weight p),
                       season-pts: (get-pool-pts (current-season) p), treasury: (get-treasury p), join-fee: (join-fee p)}))
    none))

;; one page of 50 seats starting at `start` (0, 50, 100 ...)
(define-private (page-row (i uint) (acc {base: uint, out: (list 50 {seat: uint, who: principal, stake: uint, pts: uint, members: uint, blocks: uint, name: (string-utf8 24), avatar: uint})}))
  (let ((k (+ (get base acc) i)))
    (match (map-get? seats k) s
      (let ((p (default-to {name: u"", avatar: u0, bio: u"", members: u0, blocks: u0, created: u0} (map-get? pools (get who s)))))
        (merge acc {out: (unwrap-panic (as-max-len? (append (get out acc)
          {seat: k, who: (get who s), stake: (get stake s), pts: (get-pool-pts (current-season) (get who s)),
           members: (get members p), blocks: (get blocks p), name: (get name p), avatar: (get avatar p)}) u50))}))
      acc)))
(define-read-only (get-seats (start uint)) (get out (fold page-row IDX50 {base: start, out: (list)})))

;; smallest node (the one a newcomer would displace when all seats are full). Scans every seat.
(define-private (scan-inner (i uint) (acc {base: uint, n: uint, best: (optional principal), bstake: uint, bjoined: uint}))
  (let ((k (+ (get base acc) i)))
    (if (>= k (get n acc)) acc
      (match (map-get? seats k) s
        (if (or (< (get stake s) (get bstake acc))
                (and (is-eq (get stake s) (get bstake acc)) (>= (get joined s) (get bjoined acc))))
          (merge acc {best: (some (get who s)), bstake: (get stake s), bjoined: (get joined s)})
          acc)
        acc))))
(define-private (scan-outer (b uint) (acc {base: uint, n: uint, best: (optional principal), bstake: uint, bjoined: uint}))
  (if (>= b (get n acc)) acc (fold scan-inner IDX50 (merge acc {base: b}))))
(define-read-only (get-min-node)
  (let ((r (fold scan-outer OUT42 {base: u0, n: (var-get node-count), best: none, bstake: MAX-UINT, bjoined: u0})))
    {who: (get best r), stake: (if (is-some (get best r)) (get bstake r) u0)}))
(define-read-only (required-stake)
  (if (< (var-get node-count) MAX-NODES)
    MIN-STAKE
    (let ((m (+ (get stake (get-min-node)) u1))) (if (> m MIN-STAKE) m MIN-STAKE))))

;; claimable stake-part reward of `who` in asset `key`
(define-read-only (pending-reward (key principal) (who principal))
  (match (map-get? assets key) a
    (let ((ac (default-to {snap: u0, owed: u0} (map-get? accounts {asset: key, who: who}))))
      (+ (get owed ac) (/ (* (get-weight who) (- (get acc a) (get snap ac))) PREC)))
    u0))
(define-private (pending-row (key principal) (who principal))
  {asset: key, symbol: (default-to "" (get symbol (map-get? assets key))), amount: (pending-reward key who)})
(define-read-only (get-pending-rewards (who principal))
  (map pending-row (var-get asset-keys) (list who who who who who who who who who who)))

;; activity-pot share of pool `who` for season `s` in asset `key` (0 if not closed yet or already claimed)
(define-read-only (season-share (key principal) (s uint) (who principal))
  (let ((tot (default-to u0 (get pts (map-get? seasons s)))) (pts (get-pool-pts s who)))
    (if (or (is-eq tot u0) (is-eq pts u0) (is-some (map-get? season-claims {asset: key, season: s, who: who}))) u0
      (/ (* (get pot (get-pot key s)) pts) tot))))
(define-private (season-row (key principal) (x {s: uint, who: principal}))
  {asset: key, symbol: (default-to "" (get symbol (map-get? assets key))), amount: (season-share key (get s x) (get who x)),
   claimed: (default-to u0 (map-get? season-claims {asset: key, season: (get s x), who: (get who x)}))})
(define-read-only (get-season-rewards (who principal) (s uint))
  (let ((x {s: s, who: who}))
    {season: s, closed: (season-closed s), pts: (get-pool-pts s who),
     total: (default-to u0 (get pts (map-get? seasons s))),
     rewards: (map season-row (var-get asset-keys) (list x x x x x x x x x x))}))

;; members of pool `p`, 20 per page from index `start`; active = still a member of this pool now
(define-private (pm-row (k uint) (acc {p: principal, start: uint, out: (list 20 {i: uint, who: principal, active: bool, joined: uint})}))
  (let ((i (+ (get start acc) k)))
    (match (map-get? pool-at {pool: (get p acc), i: i}) w
      (let ((m (map-get? members w)))
        (merge acc {out: (unwrap-panic (as-max-len? (append (get out acc)
          {i: i, who: w, active: (is-eq (get pool m) (some (get p acc))), joined: (default-to u0 (get joined m))}) u20))}))
      acc)))
(define-read-only (get-pool-members (p principal) (start uint))
  {count: (default-to u0 (map-get? pool-n p)), members: (default-to u0 (get members (map-get? pools p))),
   rows: (get out (fold pm-row IDX20 {p: p, start: start, out: (list)}))})

(define-read-only (get-node-info (who principal))
  {node: (map-get? nodes who), exit: (map-get? exits who), share-bps: (get-share-bps who), rewards: (get-pending-rewards who),
   pool: (get-pool who), member: (map-get? members who), season: (current-season), height: stacks-block-height})

;; ---------- reward accounting ----------
(define-private (settle-one (key principal) (st {who: principal, w: uint}))
  (match (map-get? assets key) a
    (let ((who (get who st)) (ac (default-to {snap: u0, owed: u0} (map-get? accounts {asset: key, who: who}))))
      (map-set accounts {asset: key, who: who}
        {snap: (get acc a), owed: (+ (get owed ac) (/ (* (get w st) (- (get acc a) (get snap ac))) PREC))})
      st)
    st))
;; must run BEFORE any change of a node's weight
(define-private (settle-all (who principal))
  (fold settle-one (var-get asset-keys) {who: who, w: (get-weight who)}))

;; spreads `amount` + undistributed backlog over the current total weight
(define-private (spread (key principal) (amount uint))
  (let ((a (unwrap-panic (map-get? assets key))) (t (var-get total-weight)))
    (if (is-eq t u0)
      (map-set assets key (merge a {undistributed: (+ (get undistributed a) amount)}))
      (let ((scaled (+ (* (+ amount (get undistributed a)) PREC) (get carry a))) (inc (/ scaled t)))
        (map-set assets key (merge a {acc: (+ (get acc a) inc), carry: (- scaled (* inc t)), undistributed: u0}))))))

(define-private (credit (key principal) (amount uint))
  (let ((a (unwrap! (map-get? assets key) ERR-ASSET))
        (sp (/ (* amount STAKE-PART-BPS) u10000))
        (act (- amount sp))
        (s (current-season))
        (pt (get-pot key s)))
    (map-set assets key (merge a {total-in: (+ (get total-in a) amount)}))
    (spread key sp)
    (map-set pots {asset: key, season: s} (merge pt {pot: (+ (get pot pt) act)}))
    (print {event: "node-reward-in", asset: key, amount: amount, stake-part: sp, season-part: act, season: s, total-weight: (var-get total-weight)})
    (ok true)))

;; Deposit a fee / reward (markets call this inside the trade). Nobody can take it back out except nodes via claims.
(define-public (add-reward (token <ft>) (amount uint))
  (let ((key (contract-of token)))
    (asserts! (> amount u0) ERR-AMOUNT)
    (asserts! (is-some (map-get? assets key)) ERR-ASSET)
    (try! (contract-call? token transfer amount tx-sender current-contract none))
    (credit key amount)))

(define-public (add-reward-stx (amount uint))
  (begin
    (asserts! (> amount u0) ERR-AMOUNT)
    (try! (stx-transfer? amount tx-sender current-contract))
    (credit STX-KEY amount)))

;; pushes an asset's undistributed stake-part backlog to the current nodes (anyone)
(define-public (distribute (key principal))
  (let ((a (unwrap! (map-get? assets key) ERR-ASSET)))
    (asserts! (and (> (get undistributed a) u0) (> (var-get total-weight) u0)) ERR-NOTHING)
    (spread key u0)
    (ok true)))

;; moves the activity pot of a closed season with no credited blocks into the current season (anyone)
(define-public (rollover (key principal) (s uint))
  (let ((pt (get-pot key s)) (cur (current-season)) (cp (get-pot key (current-season))))
    (asserts! (is-some (map-get? assets key)) ERR-ASSET)
    (asserts! (season-closed s) ERR-SEASON-OPEN)
    (asserts! (and (is-eq u0 (default-to u0 (get pts (map-get? seasons s)))) (> (get pot pt) u0)) ERR-NOTHING)
    (map-set pots {asset: key, season: s} {pot: u0, paid: u0})
    (map-set pots {asset: key, season: cur} (merge cp {pot: (+ (get pot cp) (get pot pt))}))
    (print {event: "node-rollover", asset: key, from: s, to: cur, amount: (get pot pt)})
    (ok (get pot pt))))

(define-private (pay-hamr (amt uint) (to principal))
  (if (is-eq amt u0) (ok true)
    (begin (try! (as-contract? ((with-ft .hamr8-token "hamr" amt)) (try! (contract-call? .hamr8-token transfer amt tx-sender to none)))) (ok true))))

;; ---------- seats ----------
(define-private (seat-set-stake (who principal) (amt uint))
  (let ((n (unwrap-panic (map-get? nodes who))) (w (weight-of amt)))
    (var-set total-weight (- (+ (var-get total-weight) w) (get weight n)))
    (map-set nodes who (merge n {stake: amt, weight: w}))
    (map-set seats (get seat n) {who: who, stake: amt, joined: (get joined n)})
    true))
(define-private (seat-remove (who principal))
  (let ((n (unwrap-panic (map-get? nodes who))) (i (get seat n)) (last (- (var-get node-count) u1)))
    (if (is-eq i last) true
      (let ((moved (unwrap-panic (map-get? seats last))))
        (map-set seats i moved)
        (map-set nodes (get who moved) (merge (unwrap-panic (map-get? nodes (get who moved))) {seat: i}))
        true))
    (map-delete seats last)
    (map-delete nodes who)
    (var-set node-count last)
    (var-set total-weight (- (var-get total-weight) (get weight n)))
    (var-set total-active (- (var-get total-active) (get stake n)))
    true))

(define-private (enqueue-exit (who principal) (amt uint))
  (let ((e (map-get? exits who)) (unlock (+ stacks-block-height EXIT-DELAY)))
    (match e old
      (if (>= stacks-block-height (get unlock old))
        (begin
          (try! (pay-hamr (get amount old) who))
          (var-set total-exiting (- (var-get total-exiting) (get amount old)))
          (print {event: "node-withdraw", who: who, amount: (get amount old), auto: true})
          (map-set exits who {amount: amt, unlock: unlock}))
        (map-set exits who {amount: (+ (get amount old) amt), unlock: unlock}))
      (map-set exits who {amount: amt, unlock: unlock}))
    (var-set total-exiting (+ (var-get total-exiting) amt))
    (ok unlock)))

;; ---------- pool membership ----------
(define-constant ERR-NOT-CORE (err u1719))
(define-constant ERR-NOT-POOL-MEMBER (err u1720))
(define-constant ERR-TREASURY (err u1721))
;; the member's pool if that pool is an active node now (hamr8-core reads this for pool raids / pool veins)
(define-read-only (active-pool-of (who principal))
  (match (map-get? members who) m (if (is-node (get pool m)) (some (get pool m)) none) none))
;; called by hamr8-core inside every mined block; never fails the block
(define-public (on-block (miner principal) (h uint))
  (begin
    (asserts! (is-eq contract-caller .hamr8-core) ERR-NOT-CORE)
    (match (active-pool-of miner) p
      (let ((s (current-season)) (pi (unwrap-panic (map-get? pools p))))
        (map-set credited h p)
        (map-set season-pts {season: s, pool: p} (+ u1 (get-pool-pts s p)))
        (map-set seasons s {pts: (+ u1 (default-to u0 (get pts (map-get? seasons s))))})
        (map-set pools p (merge pi {blocks: (+ u1 (get blocks pi))}))
        (print {event: "pool-credit", pool: p, miner: miner, height: h, season: s})
        (ok true))
      (ok false))))

(define-private (drop-member (who principal))
  (match (map-get? members who) m
    (let ((pi (unwrap-panic (map-get? pools (get pool m)))))
      (map-set pools (get pool m) (merge pi {members: (- (get members pi) u1)}))
      (map-delete members who)
      (var-set member-count (- (var-get member-count) u1))
      true)
    true))
(define-private (add-member (who principal) (p principal))
  (let ((pi (unwrap-panic (map-get? pools p))))
    (if (map-insert pool-seen {pool: p, who: who} true)
      (let ((n (default-to u0 (map-get? pool-n p)))) (map-set pool-at {pool: p, i: n} who) (map-set pool-n p (+ n u1)) true)
      true)
    (map-set pools p (merge pi {members: (+ (get members pi) u1)}))
    (map-set members who {pool: p, joined: stacks-block-height})
    (var-set member-count (+ (var-get member-count) u1))
    true))

;; join (or switch to) an active pool, paying its entry fee (<= max-fee; free for the pool's own node).
;; `heights`: your own uncredited blocks, counted for your current pool first. Entry fees are never refunded.
(define-public (join-pool (pool principal) (max-fee uint))
  (let ((who tx-sender) (n u0) (old (map-get? members tx-sender))
        (fee (if (is-eq who pool) u0 (join-fee pool))) (burn-part (- fee (/ fee u2))) (keep (/ fee u2)))
    (asserts! (is-node pool) ERR-POOL-INACTIVE)
    (asserts! (not (is-eq (some pool) (get pool old))) ERR-SAME-POOL)
    (asserts! (<= fee max-fee) ERR-FEE-CHANGED)
    (if (> burn-part u0) (try! (contract-call? .hamr8-token burn burn-part)) true)
    (if (> keep u0) (try! (contract-call? .hamr8-token transfer keep who current-contract none)) true)
    (map-set treasury pool (+ keep (get-treasury pool)))
    (var-set total-treasury (+ (var-get total-treasury) keep))
    (var-set total-join-burned (+ (var-get total-join-burned) burn-part))
    (drop-member who)
    (add-member who pool)
    (print {event: "pool-join", who: who, pool: pool, from: (get pool old), counted: n, fee: fee, burned: burn-part, treasury: keep})
    (ok {counted: n, fee: fee})))

(define-public (leave-pool)
  (let ((who tx-sender) (n u0) (m (unwrap! (map-get? members tx-sender) ERR-NOT-MEMBER)))
    (drop-member who)
    (print {event: "pool-leave", who: who, pool: (get pool m), counted: n})
    (ok n)))

(define-public (set-pool-info (name (string-utf8 24)) (avatar uint) (bio (string-utf8 80)))
  (let ((pi (unwrap! (map-get? pools tx-sender) ERR-NOT-NODE)))
    (asserts! (is-node tx-sender) ERR-NOT-NODE)
    (asserts! (<= avatar u1000) ERR-AMOUNT)
    (map-set pools tx-sender (merge pi {name: name, avatar: avatar, bio: bio}))
    (print {event: "pool-info", pool: tx-sender, name: name, avatar: avatar})
    (ok true)))

;; ---------- treasury: only for members' items, burned 100% in hamr8-items ----------
;; kind 1 = rename cards (qty 1-10), kind 2 = chat color bubble (periods 1-10). Caller = the pool owner (node).
(define-public (treasury-gift (member principal) (kind uint) (qty uint) (max-unit-price uint))
  (let ((p tx-sender)
        (prices (contract-call? .hamr8-items get-prices))
        (cost (* qty (if (is-eq kind u1) (get rename prices) (get bubble prices))))
        (tr (get-treasury p)))
    (asserts! (is-node p) ERR-NOT-NODE)
    (asserts! (is-eq (some p) (get pool (map-get? members member))) ERR-NOT-POOL-MEMBER)
    (asserts! (or (is-eq kind u1) (is-eq kind u2)) ERR-AMOUNT)
    (asserts! (and (> cost u0) (<= cost tr)) ERR-TREASURY)
    (map-set treasury p (- tr cost))
    (var-set total-treasury (- (var-get total-treasury) cost))
    (if (is-eq kind u1)
      (begin (try! (as-contract? ((with-ft .hamr8-token "hamr" cost)) (try! (contract-call? .hamr8-items gift-rename-cards member qty max-unit-price)))) true)
      (begin (try! (as-contract? ((with-ft .hamr8-token "hamr" cost)) (try! (contract-call? .hamr8-items gift-bubble member qty max-unit-price)))) true))
    (print {event: "treasury-gift", pool: p, member: member, kind: kind, qty: qty, burned: cost})
    (ok {burned: cost, treasury: (- tr cost)})))

;; ---------- node actions ----------
(define-private (stake-inner (amount uint))
  (let ((who tx-sender) (cur (map-get? nodes who)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (> amount u0) ERR-AMOUNT)
    (try! (contract-call? .hamr8-token transfer amount who current-contract none))
    (match cur n
      (begin ;; top-up, no upper limit
        (settle-all who)
        (seat-set-stake who (+ (get stake n) amount))
        (var-set total-active (+ (var-get total-active) amount))
        (print {event: "node-stake", who: who, amount: amount, stake: (+ (get stake n) amount), displaced: none})
        (ok {stake: (+ (get stake n) amount), displaced: none}))
      (let ((full (>= (var-get node-count) MAX-NODES))
            (m (if full (get-min-node) {who: none, stake: u0})))
        (asserts! (>= amount MIN-STAKE) ERR-BELOW-MIN)
        (asserts! (or (not full) (> amount (get stake m))) ERR-SEATS-FULL)
        (if full
          (let ((loser (unwrap-panic (get who m))) (ls (get stake m)))
            (settle-all loser)                     ;; keeps everything it earned
            (seat-remove loser)
            (try! (enqueue-exit loser ls))          ;; whole stake to its own exit queue, never confiscated
            (print {event: "node-displaced", who: loser, amount: ls, by: who})
            true)
          true)
        (settle-all who) ;; weight 0 -> fresh snapshot, earns nothing from the past
        (let ((i (var-get node-count)) (w (weight-of amount)))
          (map-set nodes who {stake: amount, weight: w, joined: stacks-block-height, seat: i})
          (map-set seats i {who: who, stake: amount, joined: stacks-block-height})
          (var-set node-count (+ i u1))
          (var-set total-weight (+ (var-get total-weight) w))
          (var-set total-active (+ (var-get total-active) amount)))
        (map-insert pools who {name: u"", avatar: u0, bio: u"", members: u0, blocks: u0, created: stacks-block-height})
        (if (is-none (map-get? members who)) (add-member who who) true) ;; a new node joins its own pool unless in another
        (print {event: "node-stake", who: who, amount: amount, stake: amount, displaced: (get who m)})
        (ok {stake: amount, displaced: (get who m)})))))

;; Stake (new node) or top up (existing node). Blocked only while paused.
(define-public (stake (amount uint)) (stake-inner amount))

;; Create a pool: stake as a new node (or top up) and set the pool page in one transaction.
(define-public (create-pool (amount uint) (name (string-utf8 24)) (avatar uint) (bio (string-utf8 80)))
  (let ((r (try! (stake-inner amount))))
    (try! (set-pool-info name avatar bio))
    (ok r)))

;; Request exit of `amount` (all, or part leaving >= MIN-STAKE). Works while paused.
(define-public (request-exit (amount uint))
  (let ((who tx-sender) (n (unwrap! (map-get? nodes who) ERR-NOT-NODE)) (s (get stake n)) (rest (- s (if (<= amount s) amount s))))
    (asserts! (and (> amount u0) (<= amount s)) ERR-AMOUNT)
    (asserts! (or (is-eq rest u0) (>= rest MIN-STAKE)) ERR-REMAINDER)
    (settle-all who)
    (if (is-eq rest u0)
      (seat-remove who)
      (begin (seat-set-stake who rest) (var-set total-active (- (var-get total-active) amount)) true))
    (let ((unlock (try! (enqueue-exit who amount))))
      (print {event: "node-exit", who: who, amount: amount, remaining: rest, unlock: unlock})
      (ok {remaining: rest, unlock: unlock}))))

;; Withdraw a matured exit to yourself. Works while paused.
(define-public (withdraw)
  (let ((who tx-sender) (e (unwrap! (map-get? exits who) ERR-NO-EXIT)) (amt (get amount e)))
    (asserts! (>= stacks-block-height (get unlock e)) ERR-EXIT-LOCKED)
    (map-delete exits who)
    (var-set total-exiting (- (var-get total-exiting) amt))
    (try! (pay-hamr amt who))
    (print {event: "node-withdraw", who: who, amount: amt, auto: false})
    (ok amt)))

(define-private (take-stake-part (key principal) (who principal))
  (let ((a (unwrap-panic (map-get? assets key))))
    (settle-one key {who: who, w: (get-weight who)})
    (let ((ac (unwrap-panic (map-get? accounts {asset: key, who: who}))) (amt (get owed ac)))
      (map-set accounts {asset: key, who: who} (merge ac {owed: u0}))
      (map-set assets key (merge (unwrap-panic (map-get? assets key)) {total-claimed: (+ (get total-claimed a) amt)}))
      amt)))

;; Claim your stake-part rewards in one SIP-010 asset (HAMR: pass hamr8-token). Works while paused.
(define-public (claim (token <ft>))
  (let ((who tx-sender) (key (contract-of token)))
    (asserts! (is-some (map-get? assets key)) ERR-ASSET)
    (let ((amt (take-stake-part key who)))
      (asserts! (> amt u0) ERR-NOTHING)
      (try! (as-contract? ((with-ft key "*" amt)) (try! (contract-call? token transfer amt tx-sender who none))))
      (print {event: "node-claim", who: who, asset: key, amount: amt})
      (ok amt))))

(define-public (claim-stx)
  (let ((who tx-sender) (amt (take-stake-part STX-KEY tx-sender)))
    (asserts! (> amt u0) ERR-NOTHING)
    (try! (as-contract? ((with-stx amt)) (try! (stx-transfer? amt tx-sender who))))
    (print {event: "node-claim", who: who, asset: STX-KEY, amount: amt})
    (ok amt)))

(define-private (take-season (key principal) (s uint) (who principal))
  (let ((amt (season-share key s who)) (pt (get-pot key s)) (a (unwrap-panic (map-get? assets key))))
    (asserts! (season-closed s) ERR-SEASON-OPEN)
    (asserts! (is-none (map-get? season-claims {asset: key, season: s, who: who})) ERR-CLAIMED)
    (asserts! (> amt u0) ERR-NOTHING)
    (map-set season-claims {asset: key, season: s, who: who} amt)
    (map-set pots {asset: key, season: s} (merge pt {paid: (+ (get paid pt) amt)}))
    (map-set assets key (merge a {total-claimed: (+ (get total-claimed a) amt)}))
    (ok amt)))

;; Claim your pool's activity share of a closed season in one SIP-010 asset. Works while paused, also after exiting.
(define-public (claim-season (token <ft>) (s uint))
  (let ((who tx-sender) (key (contract-of token)))
    (asserts! (is-some (map-get? assets key)) ERR-ASSET)
    (let ((amt (try! (take-season key s who))))
      (try! (as-contract? ((with-ft key "*" amt)) (try! (contract-call? token transfer amt tx-sender who none))))
      (print {event: "season-claim", who: who, asset: key, season: s, amount: amt})
      (ok amt))))

(define-public (claim-season-stx (s uint))
  (let ((who tx-sender) (amt (try! (take-season STX-KEY s tx-sender))))
    (try! (as-contract? ((with-stx amt)) (try! (stx-transfer? amt tx-sender who))))
    (print {event: "season-claim", who: who, asset: STX-KEY, season: s, amount: amt})
    (ok amt)))

;; ---------- owner (no access to stakes, exits or rewards) ----------
(define-public (set-paused (on bool))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "node-paused", on: on}) (ok (var-set paused on))))
(define-public (seal-assets)
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "node-assets-sealed", assets: (var-get asset-keys)}) (ok (var-set assets-sealed true))))

(define-public (add-reward-asset (token <ft>) (symbol (string-ascii 12)))
  (let ((key (contract-of token)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get assets-sealed)) ERR-ASSETS-SEALED)
    (asserts! (map-insert assets key {symbol: symbol, acc: u0, carry: u0, undistributed: u0, total-in: u0, total-claimed: u0}) ERR-EXISTS)
    (var-set asset-keys (unwrap! (as-max-len? (append (var-get asset-keys) key) u10) ERR-TOO-MANY))
    (print {event: "node-add-asset", asset: key, symbol: symbol})
    (ok true)))

;; moderation: blank an abusive pool name / bio (touches no asset; the node can set a new one)
(define-public (clear-pool-info (pool principal))
  (let ((pi (unwrap! (map-get? pools pool) ERR-NOT-NODE)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (map-set pools pool (merge pi {name: u"", bio: u""}))
    (print {event: "pool-info-cleared", pool: pool})
    (ok true)))
