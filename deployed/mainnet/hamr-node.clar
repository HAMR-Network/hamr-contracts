;; Thunder Hammer (HAMR) nodes (hamr-node): stake HAMR, share the node half of market fees. Daily seats + daily payout.
;; Nodes and mining pools are two separate games: teams / pools live in hamr-pool. A node has no members, no entry fee.
;; Rules (all fixed at deploy time; nothing below has a setter, time lock or module path):
;; - Seats: MAX-NODES = 210, forever. Super nodes: the top SUPER-NODES = 21 of the 210 seats (not extra seats).
;; - Anyone staking >= MIN-STAKE = 4,000 HAMR joins the roster. The roster holds at most MAX-ROSTER = 420 stakers
;;   (210 seats + 210 candidates). When it is full a newcomer must stake MORE than the smallest CANDIDATE (equal stakes:
;;   the latest joiner counts as smaller); that candidate's whole stake is paid back to it at once (never confiscated).
;;   Seated nodes are never displaced between two rankings.
;; - Day boundary = UTC 05:00 every day (DAY-OFFSET 18,000 s, DAY-LEN 86,400 s, chain time stacks-block-time) = 00:00 US
;;   Eastern in winter (01:00 US Eastern during daylight saving time). At (or after) each boundary anyone may call
;;   new-day ONCE for that day: it FIRST pays out the day that just ended to the nodes seated in it, THEN re-ranks: the top
;;   210 stakes (equal stakes: earlier joiner first) are the seated nodes for the new day, the top 21 of them the super
;;   nodes; everyone else is a candidate. A node ranked out becomes a candidate (stake kept, every reward kept), and since
;;   the payout runs first it still gets its last full day. A node ranked in earns from the new day on.
;;   Before the boundary, or a second time for the same day, new-day fails (ERR-TOO-EARLY).
;; - While seats are free AND there is no candidate, a newcomer is seated at once, but earns only from the next day on.
;; - A node may top up at any time; the new stake counts for ranking at the next boundary and for rewards from the next
;;   day on. A candidate may top up or withdraw (all, or part leaving >= 4,000) at any time, paid back immediately.
;; - A seated node exits through the exit queue: all, or part leaving >= 4,000 HAMR; the HAMR waits EXIT-DELAY = 10,080
;;   Stacks blocks, then only the owner withdraws it. A node that exits fully during a day gets nothing for that day; a
;;   partial exit counts the lower stake for that day.
;; - Rewards: market fees (hamr-orderbook / hamr-oremarket send their node share here) are the ONLY source; nothing is
;;   minted. Everything deposited during a day is that day's pot, split at the boundary:
;;     10% (SUPER-BPS) super pool: equal parts to the super nodes of that day (fewer than 21 -> equal parts to those);
;;     the other 90%: 60% (STAKE-PART-BPS) by weight = sqrt(stake) over all nodes of that day (super nodes included),
;;                    40% by the blocks each node's OWN address got credited that day (hamr-claim credits blocks when the
;;                    address claims its mined HAMR; only while it is a node of that day).
;;   A part nobody can get (no node / no super node / no credited block that day) rolls into the next day's same part.
;;   "Nodes of that day" = seated when the day began (after the ranking). Joined during the day = from the next day.
;; - Rewards never expire: a node (or former node) claims whenever it likes; only it can claim, paid to itself.
;; - Admin powers: pause NEW stakes / top-ups, register one of the fixed reward assets, seal the asset list. No admin
;;   function moves, freezes or confiscates any stake, exit or reward. Pause never blocks exit / withdraw / claim / new-day.
;; - No yield promise. Reward assets: HAMR, STX, and the two fixed constants SBTC / USDCX.
;; - current-season (10,080-block clock) is kept only for hamr-pool (team seasons); node rewards are daily.

(use-trait ft 'SP3FBR2AGK5H9QBDH3EEN6DF8EK8JY7RX8QJ5SVTE.sip-010-trait-ft-standard.sip-010-trait)

(define-constant SBTC 'SM3VDXK3WZZSA84XXFKAFAF15NNZX32CTSG82JFQ4.sbtc-token) ;; @CFG
(define-constant USDCX 'SP120SBRBQJ00MCWS7TM5R8WJNTTKD5K0HFRC2CNE.usdcx) ;; @CFG

(define-constant STX-KEY current-contract)            ;; reward-asset key for STX
(define-constant MIN-STAKE u400000000000)            ;; 4,000 HAMR (8 decimals); no upper limit per node
(define-constant MAX-NODES u210)                     ;; seats, fixed forever
(define-constant SUPER-NODES u21)                    ;; top 21 of the seats, fixed forever
(define-constant MAX-ROSTER u420)                    ;; seats + candidates
(define-constant EXIT-DELAY u10080)                   ;; Stacks blocks
(define-constant PREC u1000000000000)                 ;; 1e12 accumulator precision
(define-constant SUPER-BPS u1000)                    ;; 10% of a day's node income -> super pool
(define-constant STAKE-PART-BPS u6000)                ;; of the other 90%: 60% by sqrt(stake), 40% by own blocks
(define-constant DAY-LEN u86400) ;; @CFG seconds per node day
(define-constant DAY-OFFSET u18000) ;; @CFG day boundary = UTC 05:00
(define-constant SEASON-LEN u10080)                   ;; team-season clock for hamr-pool only
(define-constant GENESIS stacks-block-height)
(define-constant SEQ-SPAN u1099511627776)             ;; 2^40: ranking key = stake * 2^40 + (2^40 - 1 - seq)
(define-constant KEY-TOP u2475880078570760549798248448) ;; 2^91 > any key (stake < 2^51)
(define-constant IDX50 (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19 u20 u21 u22 u23 u24 u25 u26 u27 u28 u29 u30 u31 u32 u33 u34 u35 u36 u37 u38 u39 u40 u41 u42 u43 u44 u45 u46 u47 u48 u49))
(define-constant OUT9 (list u0 u50 u100 u150 u200 u250 u300 u350 u400))   ;; 9 x 50 = 450 >= MAX-ROSTER
(define-constant BITS92 (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19 u20 u21 u22 u23 u24 u25 u26 u27 u28 u29 u30 u31 u32 u33 u34 u35 u36 u37 u38 u39 u40 u41 u42 u43 u44 u45 u46 u47 u48 u49 u50 u51 u52 u53 u54 u55 u56 u57 u58 u59 u60 u61 u62 u63 u64 u65 u66 u67 u68 u69 u70 u71 u72 u73 u74 u75 u76 u77 u78 u79 u80 u81 u82 u83 u84 u85 u86 u87 u88 u89 u90 u91))

(define-constant ERR-NOT-AUTHORIZED (err u1700))
(define-constant ERR-BAD-ASSET (err u1799))
(define-constant ERR-PAUSED (err u1701))
(define-constant ERR-AMOUNT (err u1702))
(define-constant ERR-BELOW-MIN (err u1703))
(define-constant ERR-SEATS-FULL (err u1704))      ;; roster full and the stake is not above the smallest candidate
(define-constant ERR-NOT-NODE (err u1705))
(define-constant ERR-REMAINDER (err u1706))
(define-constant ERR-NO-EXIT (err u1707))
(define-constant ERR-EXIT-LOCKED (err u1708))
(define-constant ERR-ASSET (err u1709))
(define-constant ERR-EXISTS (err u1710))
(define-constant ERR-NOTHING (err u1711))
(define-constant ERR-TOO-MANY (err u1712))
(define-constant ERR-NOT-CORE (err u1719))        ;; caller is not hamr-claim
(define-constant ERR-DUP (err u1720))             ;; block count not higher than already credited
(define-constant ERR-ASSETS-SEALED (err u1722))
(define-constant ERR-TOO-EARLY (err u1723))       ;; new-day before the next boundary / twice for one day
(define-constant ERR-NOT-CANDIDATE (err u1724))   ;; withdraw-candidate by a seated node (use request-exit)

(define-private (is-owner) (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))))
(define-private (min2 (a uint) (b uint)) (if (< a b) a b))
(define-private (max2 (a uint) (b uint)) (if (> a b) a b))
(define-read-only (day-of (t uint)) (if (> t DAY-OFFSET) (/ (- t DAY-OFFSET) DAY-LEN) u0))
(define-read-only (weight-of (amt uint)) (sqrti amt))

(define-data-var paused bool false)
(define-data-var assets-sealed bool false)
;; ---- roster (seated nodes + candidates) ----
(define-map roster uint {who: principal, stake: uint, seq: uint, seated: bool, super: bool})
(define-map roster-idx principal uint)
(define-data-var roster-count uint u0)
(define-data-var seq-next uint u0)
(define-data-var node-count uint u0)         ;; seated
(define-data-var cand-count uint u0)
(define-data-var total-active uint u0)       ;; all staked (seated + candidates), excluding exits
(define-data-var total-exiting uint u0)
(define-map exits principal {amount: uint, unlock: uint})
;; ---- reward state of a seated node ----
;; w: weight for the open day (0 = not a node of this day yet); wn: weight from day index wd on; snap: days settled;
;; pk / pp: open-day blocks credited (pp) in day index pk; sup: super node of the open day
(define-map nodes principal {w: uint, wn: uint, wd: uint, snap: uint, pk: uint, pp: uint, sup: bool, joined: uint})
;; a node ranked out keeps its reward record here, frozen at the day it left (end = days closed when it left): it is
;; settled lazily (claim / next ranking-out), so ranking 210 nodes out costs no per-asset work inside new-day
(define-map former principal {w: uint, wn: uint, wd: uint, snap: uint, pk: uint, pp: uint, sup: bool, joined: uint, end: uint})
;; ---- days ----
(define-data-var closed uint u0)             ;; number of closed days = index of the open day
(define-data-var open-day uint (day-of stacks-block-time))   ;; calendar day (UTC 05:00 based) of the open day
(define-data-var tw uint u0)                 ;; sum of w of the open day
(define-data-var twn uint u0)                ;; sum of wn (next day)
(define-data-var tp uint u0)                 ;; blocks credited to nodes in the open day
(define-data-var sc uint u0)                 ;; super nodes of the open day
(define-data-var last-rank {day: uint, at: uint, seated: uint, super: uint, cut210: uint, cut21: uint, promoted: uint, demoted: uint}
  {day: u0, at: u0, seated: u0, super: u0, cut210: u0, cut21: u0, promoted: u0, demoted: u0})
(define-map mined-total principal uint)      ;; cumulative blocks per address (from hamr-claim)
(define-map node-blocks principal uint)      ;; blocks credited while a node (lifetime)
(define-map day-log uint {day: uint, tw: uint, tp: uint, sc: uint})
;; ---- assets: pots of the open day and cumulative per-day rates ----
(define-map assets principal {symbol: (string-ascii 12), p60: uint, p40: uint, psup: uint, acc: uint, carry: uint, sacc: uint,
                              total-in: uint, total-claimed: uint})
(define-data-var asset-keys (list 10 principal) (list))
(define-map acc-n {asset: principal, n: uint} {acc: uint, sacc: uint})   ;; after n closed days (n >= 1)
(define-map rate40 {asset: principal, k: uint} uint)                     ;; day k: activity pot per block x PREC
(define-map owed {asset: principal, who: principal} uint)

(define-private (asset-row0 (s (string-ascii 12))) {symbol: s, p60: u0, p40: u0, psup: u0, acc: u0, carry: u0, sacc: u0, total-in: u0, total-claimed: u0})
(map-set assets STX-KEY (asset-row0 "STX"))
(map-set assets .hamr-token (asset-row0 "HAMR"))
(var-set asset-keys (list .hamr-token STX-KEY))

;; ---------- read-only ----------
(define-read-only (current-season) (/ (- stacks-block-height GENESIS) SEASON-LEN))   ;; hamr-pool team seasons
(define-read-only (next-day-at) (+ (* (+ (var-get open-day) u1) DAY-LEN) DAY-OFFSET))
(define-read-only (can-new-day) (> (day-of stacks-block-time) (var-get open-day)))
(define-read-only (get-day-info)
  {day-index: (var-get closed), calendar-day: (var-get open-day), next-at: (next-day-at), now: stacks-block-time, can-new-day: (can-new-day),
   day-len: DAY-LEN, day-offset: DAY-OFFSET, tw: (var-get tw), twn: (var-get twn), tp: (var-get tp), super-count: (var-get sc), last: (var-get last-rank)})
(define-read-only (get-config)
  {min-stake: MIN-STAKE, max-nodes: MAX-NODES, super-nodes: SUPER-NODES, max-roster: MAX-ROSTER, exit-delay: EXIT-DELAY, prec: PREC,
   super-bps: SUPER-BPS, stake-part-bps: STAKE-PART-BPS, day-len: DAY-LEN, day-offset: DAY-OFFSET, paused: (var-get paused),
   owner: (contract-call? .hamr-admin get-owner), total-active: (var-get total-active), total-exiting: (var-get total-exiting),
   node-count: (var-get node-count), cand-count: (var-get cand-count), roster-count: (var-get roster-count), stx-key: STX-KEY,
   height: stacks-block-height, season: (current-season)})
(define-read-only (is-assets-sealed) (var-get assets-sealed))
(define-read-only (get-entry (who principal)) (match (map-get? roster-idx who) i (map-get? roster i) none))
(define-read-only (get-stake (who principal)) (default-to u0 (get stake (get-entry who))))
(define-read-only (is-node (who principal)) (is-some (map-get? nodes who)))
(define-read-only (is-candidate (who principal)) (match (get-entry who) e (not (get seated e)) false))
(define-read-only (get-node (who principal)) (map-get? nodes who))
(define-read-only (get-weight (who principal))       ;; weight for the open day
  (match (map-get? nodes who) n (if (>= (var-get closed) (get wd n)) (get wn n) (get w n)) u0))
(define-read-only (get-exit (who principal)) (map-get? exits who))
(define-read-only (get-asset (key principal)) (map-get? assets key))
(define-read-only (get-asset-keys) (var-get asset-keys))
(define-read-only (is-reward-asset (key principal)) (is-some (map-get? assets key)))
(define-read-only (get-node-blocks (who principal))
  {lifetime: (default-to u0 (map-get? node-blocks who)), today: (match (map-get? nodes who) n (if (is-eq (get pk n) (var-get closed)) (get pp n) u0) u0),
   mined-total: (default-to u0 (map-get? mined-total who))})
(define-read-only (get-share-bps (who principal))
  (let ((t (var-get tw))) (if (is-eq t u0) u0 (/ (* (get-weight who) u10000) t))))
(define-read-only (key-of (amt uint) (seq uint)) (+ (* amt SEQ-SPAN) (- (- SEQ-SPAN u1) seq)))

;; one page of 50 roster entries starting at `start` (0, 50, ... 400); `rank` is not included (use get-rank)
(define-private (page-row (i uint) (acc {base: uint, out: (list 50 {idx: uint, who: principal, stake: uint, seq: uint, seated: bool, super: bool})}))
  (let ((k (+ (get base acc) i)))
    (match (map-get? roster k) e
      (merge acc {out: (unwrap-panic (as-max-len? (append (get out acc) (merge e {idx: k})) u50))})
      acc)))
(define-read-only (get-roster (start uint)) (get out (fold page-row IDX50 {base: start, out: (list)})))
(define-read-only (get-seats (start uint)) (get-roster start))

;; ---- live ranking (all roster keys in memory, binary search for the k-th largest key) ----
(define-private (load-inner (i uint) (acc {base: uint, n: uint, out: (list 420 {idx: uint, who: principal, stake: uint, seq: uint, seated: bool, super: bool, key: uint})}))
  (let ((k (+ (get base acc) i)))
    (if (>= k (get n acc)) acc
      (let ((e (unwrap-panic (map-get? roster k))))
        (merge acc {out: (unwrap-panic (as-max-len? (append (get out acc) (merge e {idx: k, key: (key-of (get stake e) (get seq e))})) u420))})))))
(define-private (load-outer (b uint) (acc {base: uint, n: uint, out: (list 420 {idx: uint, who: principal, stake: uint, seq: uint, seated: bool, super: bool, key: uint})}))
  (if (>= b (get n acc)) acc (fold load-inner IDX50 (merge acc {base: b}))))
(define-private (load-roster)
  (get out (fold load-outer OUT9 {base: u0, n: (var-get roster-count), out: (list)})))
(define-private (cnt-ge (e {idx: uint, who: principal, stake: uint, seq: uint, seated: bool, super: bool, key: uint}) (acc {t: uint, n: uint}))
  (if (>= (get key e) (get t acc)) (merge acc {n: (+ (get n acc) u1)}) acc))
(define-private (count-ge (l (list 420 {idx: uint, who: principal, stake: uint, seq: uint, seated: bool, super: bool, key: uint})) (t uint))
  (get n (fold cnt-ge l {t: t, n: u0})))
(define-private (bs-step (b uint) (acc {lo: uint, hi: uint, k: uint, l: (list 420 {idx: uint, who: principal, stake: uint, seq: uint, seated: bool, super: bool, key: uint})}))
  (if (>= (get lo acc) (get hi acc)) acc
    (let ((mid (/ (+ (get lo acc) (get hi acc) u1) u2)))
      (if (>= (count-ge (get l acc) mid) (get k acc)) (merge acc {lo: mid}) (merge acc {hi: (- mid u1)})))))
;; key of the k-th largest entry (0 when there are fewer than k entries: everyone is in)
(define-private (kth-key (l (list 420 {idx: uint, who: principal, stake: uint, seq: uint, seated: bool, super: bool, key: uint})) (k uint))
  (if (<= (len l) k) u0 (get lo (fold bs-step BITS92 {lo: u0, hi: KEY-TOP, k: k, l: l}))))
(define-private (stake-of-key (k uint)) (/ k SEQ-SPAN))
;; live lines (current stakes): stake needed to be inside the top 210 / top 21 at the next ranking if it ran now
(define-read-only (get-lines)
  (let ((l (load-roster)) (k210 (kth-key l MAX-NODES)) (k21 (kth-key l SUPER-NODES)))
    {roster: (len l), cut210-stake: (stake-of-key k210), cut21-stake: (stake-of-key k21), full210: (> (len l) MAX-NODES), full21: (> (len l) SUPER-NODES),
     next-at: (next-day-at), min-stake: MIN-STAKE}))
;; live rank of `who` (1 = biggest stake; equal stakes: earlier joiner first)
(define-read-only (get-rank (who principal))
  (match (get-entry who) e
    (some {rank: (count-ge (load-roster) (key-of (get stake e) (get seq e))), stake: (get stake e), seated: (get seated e), super: (get super e)})
    none))

;; ---------- reward math ----------
(define-private (acc-at (key principal) (n uint)) (if (is-eq n u0) {acc: u0, sacc: u0} (default-to {acc: u0, sacc: u0} (map-get? acc-n {asset: key, n: n}))))
;; what node record `n` has earned in asset `key` over the closed days not yet settled
(define-private (earned (key principal) (n {w: uint, wn: uint, wd: uint, snap: uint, pk: uint, pp: uint, sup: bool, joined: uint}))
  (earned-to key n (var-get closed)))
(define-private (earned-to (key principal) (n {w: uint, wn: uint, wd: uint, snap: uint, pk: uint, pp: uint, sup: bool, joined: uint}) (c uint))
  (let ((s (get snap n)) (wd (get wd n))
        (e1 (min2 c wd)) (s2 (max2 s wd))
        (p1 (if (> e1 s) (* (get w n) (- (get acc (acc-at key e1)) (get acc (acc-at key s)))) u0))
        (p2 (if (> c s2) (* (get wn n) (- (get acc (acc-at key c)) (get acc (acc-at key s2)))) u0))
        (ps (if (and (get sup n) (> c s)) (- (get sacc (acc-at key c)) (get sacc (acc-at key s))) u0))
        (pa (if (and (< (get pk n) c) (> (get pp n) u0)) (/ (* (get pp n) (default-to u0 (map-get? rate40 {asset: key, k: (get pk n)}))) PREC) u0)))
    (+ (/ (+ p1 p2) PREC) ps pa)))
(define-private (strip (f {w: uint, wn: uint, wd: uint, snap: uint, pk: uint, pp: uint, sup: bool, joined: uint, end: uint}))
  {w: (get w f), wn: (get wn f), wd: (get wd f), snap: (get snap f), pk: (get pk f), pp: (get pp f), sup: (get sup f), joined: (get joined f)})
(define-read-only (pending-reward (key principal) (who principal))
  (if (is-none (map-get? assets key)) u0
    (+ (default-to u0 (map-get? owed {asset: key, who: who}))
       (match (map-get? nodes who) n (earned key n) u0)
       (match (map-get? former who) f (earned-to key (strip f) (get end f)) u0))))
(define-private (pending-row (key principal) (who principal))
  {asset: key, symbol: (default-to "" (get symbol (map-get? assets key))), amount: (pending-reward key who)})
(define-read-only (get-pending-rewards (who principal))
  (map pending-row (var-get asset-keys) (list who who who who who who who who who who)))
(define-read-only (get-node-info (who principal))
  {entry: (get-entry who), node: (map-get? nodes who), former: (map-get? former who), weight: (get-weight who), exit: (map-get? exits who), share-bps: (get-share-bps who),
   rewards: (get-pending-rewards who), blocks: (get-node-blocks who), day: (get-day-info)})

(define-private (settle-one (key principal) (st {who: principal, c: uint, n: {w: uint, wn: uint, wd: uint, snap: uint, pk: uint, pp: uint, sup: bool, joined: uint}}))
  (let ((amt (earned-to key (get n st) (get c st))))
    (if (> amt u0) (map-set owed {asset: key, who: (get who st)} (+ amt (default-to u0 (map-get? owed {asset: key, who: (get who st)})))) true)
    st))
;; moves everything a node earned in closed days into `owed` and brings its record to the open day. Must run before any
;; change of its weight / super flag / removal.
(define-private (settle-all (who principal))
  (match (map-get? nodes who) n
    (let ((c (var-get closed)) (old (< (get pk n) c)))
      (fold settle-one (var-get asset-keys) {who: who, c: c, n: n})
      (map-set nodes who (merge n {w: (if (>= c (get wd n)) (get wn n) (get w n)), snap: c, pk: (if old c (get pk n)), pp: (if old u0 (get pp n))}))
      true)
    true))

(define-private (credit (key principal) (amount uint))
  (let ((a (unwrap! (map-get? assets key) ERR-ASSET))
        (sup (/ (* amount SUPER-BPS) u10000)) (rest (- amount (/ (* amount SUPER-BPS) u10000)))
        (sp (/ (* rest STAKE-PART-BPS) u10000)) (act (- rest (/ (* rest STAKE-PART-BPS) u10000))))
    (map-set assets key (merge a {total-in: (+ (get total-in a) amount), psup: (+ (get psup a) sup), p60: (+ (get p60 a) sp), p40: (+ (get p40 a) act)}))
    (print {event: "node-reward-in", asset: key, amount: amount, super-part: sup, stake-part: sp, activity-part: act, day-index: (var-get closed)})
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

;; a ranked-out node's frozen record -> owed (all assets), then gone
(define-private (settle-former (who principal))
  (match (map-get? former who) f
    (begin (fold settle-one (var-get asset-keys) {who: who, c: (get end f), n: (strip f)}) (map-delete former who) true)
    true))

;; ---------- closing a day (first half of new-day) ----------
(define-private (close-asset (key principal) (c uint))
  (let ((a (unwrap-panic (map-get? assets key))) (t (var-get tw)) (p (var-get tp)) (s (var-get sc)))
    (let ((st (if (is-eq t u0) {acc: (get acc a), carry: (get carry a), left: (get p60 a)}
                (let ((scaled (+ (* (get p60 a) PREC) (get carry a))) (inc (/ scaled t)))
                  {acc: (+ (get acc a) inc), carry: (- scaled (* inc t)), left: u0})))
          (su (if (is-eq s u0) {sacc: (get sacc a), left: (get psup a)}
                (let ((each (/ (get psup a) s))) {sacc: (+ (get sacc a) each), left: (- (get psup a) (* each s))})))
          (ac (if (is-eq p u0) {rate: u0, left: (get p40 a)}
                (let ((r (/ (* (get p40 a) PREC) p))) {rate: r, left: (- (get p40 a) (/ (* r p) PREC))}))))
      (map-set assets key (merge a {acc: (get acc st), carry: (get carry st), p60: (get left st), sacc: (get sacc su), psup: (get left su), p40: (get left ac)}))
      (map-set acc-n {asset: key, n: (+ c u1)} {acc: (get acc st), sacc: (get sacc su)})
      (if (> (get rate ac) u0) (map-set rate40 {asset: key, k: c} (get rate ac)) true)
      c)))
(define-private (close-day)
  (let ((c (var-get closed)))
    (fold close-asset (var-get asset-keys) c)
    (map-set day-log c {day: (var-get open-day), tw: (var-get tw), tp: (var-get tp), sc: (var-get sc)})
    (print {event: "node-day-closed", day-index: c, day: (var-get open-day), tw: (var-get tw), tp: (var-get tp), super: (var-get sc)})
    (var-set closed (+ c u1))
    (var-set tw (var-get twn))        ;; every seated node's next-day weight is its weight for the new day
    (var-set tp u0)
    true))

;; ---------- ranking (second half of new-day) ----------
;; Totals are carried in the fold accumulator and written once at the end (every var-get / var-set counts against the
;; block's read / write budget; a full-churn ranking with 420 entries stays well inside it, see t23-node-cost).
(define-private (apply-one (e {idx: uint, who: principal, stake: uint, seq: uint, seated: bool, super: bool, key: uint})
                           (acc {t210: uint, t21: uint, c: uint, pro: uint, dem: uint, twa: uint, twd: uint, twna: uint, twnd: uint, sca: uint, scd: uint}))
  (let ((who (get who e)) (in (>= (get key e) (get t210 acc))) (sup (and (>= (get key e) (get t21 acc)) (>= (get key e) (get t210 acc)))) (c (get c acc)))
    (if (and (get seated e) (not in))
      ;; ranked out -> candidate (stake kept; its reward record is frozen at the day that just closed = its last full day)
      (let ((n (unwrap-panic (map-get? nodes who))))
        (settle-former who)                                ;; an older frozen record (rare) goes to owed first
        (map-set former who (merge n {end: c}))
        (map-delete nodes who)
        (map-set roster (get idx e) {who: who, stake: (get stake e), seq: (get seq e), seated: false, super: false})
        (print {event: "node-ranked-out", who: who, stake: (get stake e)})
        (merge acc {dem: (+ (get dem acc) u1), twd: (+ (get twd acc) (if (>= c (get wd n)) (get wn n) (get w n))),
                    twnd: (+ (get twnd acc) (get wn n)), scd: (+ (get scd acc) (if (get sup n) u1 u0))}))
    (if (and (not (get seated e)) in)
      ;; candidate ranked in: a node of the new day from now
      (let ((w (weight-of (get stake e))))
        (map-set nodes who {w: w, wn: w, wd: c, snap: c, pk: c, pp: u0, sup: sup, joined: stacks-block-height})
        (map-set roster (get idx e) {who: who, stake: (get stake e), seq: (get seq e), seated: true, super: sup})
        (print {event: "node-ranked-in", who: who, stake: (get stake e), super: sup})
        (merge acc {pro: (+ (get pro acc) u1), twa: (+ (get twa acc) w), twna: (+ (get twna acc) w), sca: (+ (get sca acc) (if sup u1 u0))}))
    (if (and (get seated e) (not (is-eq sup (get super e))))
      ;; stays seated, super flag changes (at most 21 + 21 a day): settle first, then flip
      (begin
        (settle-all who)
        (map-set nodes who (merge (unwrap-panic (map-get? nodes who)) {sup: sup}))
        (map-set roster (get idx e) {who: who, stake: (get stake e), seq: (get seq e), seated: true, super: sup})
        (merge acc {sca: (+ (get sca acc) (if sup u1 u0)), scd: (+ (get scd acc) (if sup u0 u1))}))
      acc)))))

;; Anyone, once per day at / after the boundary (UTC 05:00). First pays out the day that ended, then re-ranks.
(define-public (new-day)
  (let ((d (day-of stacks-block-time)))
    (asserts! (> d (var-get open-day)) ERR-TOO-EARLY)
    (close-day)
    (var-set open-day d)
    (let ((l (load-roster)) (t210 (kth-key l MAX-NODES)) (t21 (kth-key l SUPER-NODES))
          (r (fold apply-one l {t210: t210, t21: t21, c: (var-get closed), pro: u0, dem: u0, twa: u0, twd: u0, twna: u0, twnd: u0, sca: u0, scd: u0})))
      (var-set tw (- (+ (var-get tw) (get twa r)) (get twd r)))
      (var-set twn (- (+ (var-get twn) (get twna r)) (get twnd r)))
      (var-set sc (- (+ (var-get sc) (get sca r)) (get scd r)))
      (var-set node-count (- (+ (var-get node-count) (get pro r)) (get dem r)))
      (var-set cand-count (- (+ (var-get cand-count) (get dem r)) (get pro r)))
      (var-set last-rank {day: d, at: stacks-block-time, seated: (var-get node-count), super: (var-get sc), cut210: (stake-of-key t210),
                          cut21: (stake-of-key t21), promoted: (get pro r), demoted: (get dem r)})
      (print {event: "node-new-day", day: d, day-index: (var-get closed), seated: (var-get node-count), super: (var-get sc),
              promoted: (get pro r), demoted: (get dem r), cut210: (stake-of-key t210), cut21: (stake-of-key t21), roster: (len l)})
      (ok (var-get last-rank)))))

;; ---------- roster helpers ----------
(define-private (pay-hamr (amt uint) (to principal))
  (if (is-eq amt u0) (ok true)
    (begin (try! (as-contract? ((with-ft .hamr-token "hamr" amt)) (try! (contract-call? .hamr-token transfer amt tx-sender to none)))) (ok true))))
(define-private (roster-remove (who principal))
  (let ((i (unwrap-panic (map-get? roster-idx who))) (last (- (var-get roster-count) u1)))
    (if (is-eq i last) true
      (let ((moved (unwrap-panic (map-get? roster last))))
        (map-set roster i moved)
        (map-set roster-idx (get who moved) i)
        true))
    (map-delete roster last)
    (map-delete roster-idx who)
    (var-set roster-count last)
    true))
;; smallest candidate (equal stakes: the latest joiner)
(define-private (minc-inner (i uint) (acc {base: uint, n: uint, best: (optional principal), bkey: uint}))
  (let ((k (+ (get base acc) i)))
    (if (>= k (get n acc)) acc
      (let ((e (unwrap-panic (map-get? roster k))) (ky (key-of (get stake e) (get seq e))))
        (if (and (not (get seated e)) (< ky (get bkey acc))) (merge acc {best: (some (get who e)), bkey: ky}) acc)))))
(define-private (minc-outer (b uint) (acc {base: uint, n: uint, best: (optional principal), bkey: uint}))
  (if (>= b (get n acc)) acc (fold minc-inner IDX50 (merge acc {base: b}))))
(define-read-only (get-min-candidate)
  (let ((r (fold minc-outer OUT9 {base: u0, n: (var-get roster-count), best: none, bkey: KEY-TOP})))
    {who: (get best r), stake: (if (is-some (get best r)) (stake-of-key (get bkey r)) u0)}))
;; what a NEW staker must put in right now to enter the roster
(define-read-only (required-stake)
  (if (< (var-get roster-count) MAX-ROSTER) MIN-STAKE
    (let ((m (+ (get stake (get-min-candidate)) u1))) (if (> m MIN-STAKE) m MIN-STAKE))))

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

;; ---------- node block credit (activity part) ----------
;; hamr-claim calls this inside a claim with the address's CUMULATIVE mined-block count from the signed voucher.
;; Only the increase counts, and only for a node of the open day (seated when the day began).
(define-public (on-blocks (who principal) (total uint))
  (let ((prev (default-to u0 (map-get? mined-total who))))
    (asserts! (is-eq contract-caller .hamr-claim) ERR-NOT-CORE)
    (asserts! (> total prev) ERR-DUP)
    (map-set mined-total who total)
    (if (is-node who)
      (begin
        (settle-all who)
        (let ((n (unwrap-panic (map-get? nodes who))) (d (- total prev)))
          (if (> (get w n) u0)
            (begin
              (map-set nodes who (merge n {pk: (var-get closed), pp: (+ (get pp n) d)}))
              (var-set tp (+ (var-get tp) d))
              (map-set node-blocks who (+ d (default-to u0 (map-get? node-blocks who))))
              (print {event: "node-blocks", node: who, blocks: d, day-index: (var-get closed)})
              (ok d))
            (ok u0))))
      (ok u0))))

;; ---------- staking ----------
(define-private (stake-new (who principal) (amount uint))
  (let ((full (>= (var-get roster-count) MAX-ROSTER))
        (m (if full (get-min-candidate) {who: none, stake: u0})))
    (asserts! (>= amount MIN-STAKE) ERR-BELOW-MIN)
    (asserts! (or (not full) (and (is-some (get who m)) (> amount (get stake m)))) ERR-SEATS-FULL)
    (if full
      (let ((loser (unwrap-panic (get who m))) (ls (get stake m)))
        (roster-remove loser)
        (var-set cand-count (- (var-get cand-count) u1))
        (var-set total-active (- (var-get total-active) ls))
        (try! (pay-hamr ls loser))                           ;; candidate stake paid back at once, never confiscated
        (print {event: "node-candidate-bumped", who: loser, amount: ls, by: who})
        true)
      true)
    (let ((i (var-get roster-count)) (q (var-get seq-next))
          (seat (and (< (var-get node-count) MAX-NODES) (is-eq (var-get cand-count) u0))))
      (map-set roster i {who: who, stake: amount, seq: q, seated: seat, super: false})
      (map-set roster-idx who i)
      (var-set roster-count (+ i u1))
      (var-set seq-next (+ q u1))
      (var-set total-active (+ (var-get total-active) amount))
      (if seat
        (let ((w (weight-of amount)) (c (var-get closed)))
          ;; free seat, nobody waiting: seated now, earns from the next day on (w = 0 today)
          (map-set nodes who {w: u0, wn: w, wd: (+ c u1), snap: c, pk: c, pp: u0, sup: false, joined: stacks-block-height})
          (var-set twn (+ (var-get twn) w))
          (var-set node-count (+ (var-get node-count) u1)))
        (var-set cand-count (+ (var-get cand-count) u1)))
      (print {event: "node-stake", who: who, amount: amount, stake: amount, seated: seat, bumped: (get who m)})
      (ok {stake: amount, seated: seat, bumped: (get who m)}))))
(define-private (stake-inner (amount uint))
  (let ((who tx-sender))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (> amount u0) ERR-AMOUNT)
    (try! (contract-call? .hamr-token transfer amount who current-contract none))
    (match (map-get? roster-idx who) i
      (let ((e (unwrap-panic (map-get? roster i))) (s (+ (get stake e) amount)))
        ;; top-up: counts for ranking at the next boundary and for rewards from the next day on
        (map-set roster i (merge e {stake: s}))
        (var-set total-active (+ (var-get total-active) amount))
        (if (get seated e)
          (begin
            (settle-all who)
            (let ((n (unwrap-panic (map-get? nodes who))) (wn2 (weight-of s)))
              (var-set twn (- (+ (var-get twn) wn2) (get wn n)))
              (map-set nodes who (merge n {wn: wn2, wd: (+ (var-get closed) u1)})))
            true)
          true)
        (print {event: "node-stake", who: who, amount: amount, stake: s, seated: (get seated e), bumped: none})
        (ok {stake: s, seated: (get seated e), bumped: none}))
      (stake-new who amount))))
;; Stake (join the roster) or top up. Blocked only while paused.
(define-public (stake (amount uint)) (stake-inner amount))

;; Candidate (not seated): take back all, or part leaving >= 4,000 HAMR, at once. Works while paused.
(define-public (withdraw-candidate (amount uint))
  (let ((who tx-sender) (e (unwrap! (get-entry who) ERR-NOT-CANDIDATE)) (s (get stake e)))
    (asserts! (not (get seated e)) ERR-NOT-CANDIDATE)
    (asserts! (and (> amount u0) (<= amount s)) ERR-AMOUNT)
    (asserts! (or (is-eq amount s) (>= (- s amount) MIN-STAKE)) ERR-REMAINDER)
    (if (is-eq amount s)
      (begin (roster-remove who) (var-set cand-count (- (var-get cand-count) u1)))
      (map-set roster (unwrap-panic (map-get? roster-idx who)) (merge e {stake: (- s amount)})))
    (var-set total-active (- (var-get total-active) amount))
    (try! (pay-hamr amount who))
    (print {event: "node-candidate-withdraw", who: who, amount: amount, remaining: (- s amount)})
    (ok (- s amount))))

;; Seated node: exit all, or part leaving >= 4,000 HAMR, through the exit queue. Works while paused.
(define-public (request-exit (amount uint))
  (let ((who tx-sender) (n0 (unwrap! (map-get? nodes who) ERR-NOT-NODE)) (e (unwrap-panic (get-entry who))) (s (get stake e)))
    (asserts! (and (> amount u0) (<= amount s)) ERR-AMOUNT)
    (asserts! (or (is-eq amount s) (>= (- s amount) MIN-STAKE)) ERR-REMAINDER)
    (settle-all who)
    (let ((n (unwrap-panic (map-get? nodes who))) (rest (- s amount)))
      (if (is-eq rest u0)
        (begin ;; full exit: nothing for the open day (its weight / blocks / super part leave the open day's totals)
          (var-set tw (- (var-get tw) (get w n)))
          (var-set twn (- (var-get twn) (get wn n)))
          (if (is-eq (get pk n) (var-get closed)) (var-set tp (- (var-get tp) (get pp n))) true)
          (if (get sup n) (var-set sc (- (var-get sc) u1)) true)
          (map-delete nodes who)
          (roster-remove who)
          (var-set node-count (- (var-get node-count) u1)))
        (let ((nw (weight-of rest)) (cw (min2 (get w n) (weight-of rest))))
          ;; partial: the lower stake counts for the open day; the next day uses the new stake
          (var-set tw (- (var-get tw) (- (get w n) cw)))
          (var-set twn (- (+ (var-get twn) nw) (get wn n)))
          (map-set nodes who (merge n {w: cw, wn: nw, wd: (+ (var-get closed) u1)}))
          (map-set roster (unwrap-panic (map-get? roster-idx who)) (merge e {stake: rest}))))
      (var-set total-active (- (var-get total-active) amount))
      (let ((unlock (try! (enqueue-exit who amount))))
        (print {event: "node-exit", who: who, amount: amount, remaining: rest, unlock: unlock})
        (ok {remaining: rest, unlock: unlock})))))

;; Withdraw a matured exit to yourself. Works while paused.
(define-public (withdraw)
  (let ((who tx-sender) (e (unwrap! (map-get? exits who) ERR-NO-EXIT)) (amt (get amount e)))
    (asserts! (>= stacks-block-height (get unlock e)) ERR-EXIT-LOCKED)
    (map-delete exits who)
    (var-set total-exiting (- (var-get total-exiting) amt))
    (try! (pay-hamr amt who))
    (print {event: "node-withdraw", who: who, amount: amt, auto: false})
    (ok amt)))

;; ---------- claims (all parts of all closed days, one asset per call; never expire) ----------
(define-private (take (key principal) (who principal))
  (begin
    (settle-all who)
    (settle-former who)
    (let ((amt (default-to u0 (map-get? owed {asset: key, who: who}))) (a (unwrap-panic (map-get? assets key))))
      (map-delete owed {asset: key, who: who})
      (map-set assets key (merge a {total-claimed: (+ (get total-claimed a) amt)}))
      amt)))
(define-public (claim (token <ft>))
  (let ((who tx-sender) (key (contract-of token)))
    (asserts! (is-some (map-get? assets key)) ERR-ASSET)
    (let ((amt (take key who)))
      (asserts! (> amt u0) ERR-NOTHING)
      (try! (as-contract? ((with-ft key "*" amt)) (try! (contract-call? token transfer amt tx-sender who none))))
      (print {event: "node-claim", who: who, asset: key, amount: amt})
      (ok amt))))
(define-public (claim-stx)
  (let ((who tx-sender) (amt (take STX-KEY tx-sender)))
    (asserts! (> amt u0) ERR-NOTHING)
    (try! (as-contract? ((with-stx amt)) (try! (stx-transfer? amt tx-sender who))))
    (print {event: "node-claim", who: who, asset: STX-KEY, amount: amt})
    (ok amt)))

;; ---------- owner (no access to stakes, exits, rewards or the seat count) ----------
(define-public (set-paused (on bool))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "node-paused", on: on}) (ok (var-set paused on))))
(define-public (seal-assets)
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "node-assets-sealed", assets: (var-get asset-keys)}) (ok (var-set assets-sealed true))))
(define-public (add-reward-asset (token <ft>) (symbol (string-ascii 12)))
  (let ((key (contract-of token)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get assets-sealed)) ERR-ASSETS-SEALED)
    (asserts! (or (is-eq key SBTC) (is-eq key USDCX) (is-eq key .hamr-token)) ERR-BAD-ASSET)
    (asserts! (map-insert assets key (asset-row0 symbol)) ERR-EXISTS)
    (var-set asset-keys (unwrap! (as-max-len? (append (var-get asset-keys) key) u10) ERR-TOO-MANY))
    (print {event: "node-add-asset", asset: key, symbol: symbol})
    (ok true)))
