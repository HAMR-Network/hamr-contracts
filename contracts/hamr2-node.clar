;; Thunder Hammer (HAMR) node staking + market-fee sharing, testnet (hamr2-node), 2026-12-11.
;;
;; - Anyone can stake HAMR to become a node: minimum 10,000 HAMR, at most 21 active node seats.
;;   When all 21 seats are taken, a newcomer must stake MORE than the smallest active node; that node is
;;   displaced: its whole stake moves into its exit queue (never confiscated) and it keeps every reward earned so far.
;; - A node can request an exit at any time (all of it, or part as long as >= 10,000 HAMR stays). The HAMR then waits
;;   EXIT-DELAY = 10,080 Stacks blocks (about 7 days at 60-second blocks) and only its owner can withdraw it.
;; - Rewards come ONLY from market fees (hamr3-market / hamr3-orderbook send 0.5% here) or voluntary deposits.
;;   Nothing is minted. Rewards are split by each active node's share of the total active stake, using a
;;   reward-per-share accumulator per asset (HAMR, STX, sBTC, USDCx, test-USDT ... any registered asset).
;; - With no active node, deposits are held in the asset's "undistributed" pool inside this contract and are
;;   distributed to the nodes active at the next deposit (or when anyone calls distribute) once a node exists.
;; - Only the node itself (tx-sender) can claim its rewards or withdraw its exit; payouts always go to that node.
;; - Admin powers: pause NEW stakes, register a reward asset. There is no admin function that moves, freezes or
;;   confiscates any stake, exit or reward. Pause never blocks exit / withdraw / claim.
;; - Testnet only, unaudited. No yield promise: rewards depend entirely on market activity.

(use-trait ft .hamr-ft-trait.sip-010-trait)

(define-constant OWNER tx-sender)
(define-constant STX-KEY current-contract)            ;; reward-asset key for STX
(define-constant MIN-STAKE u1000000000000)           ;; 10,000 HAMR (8 decimals)
(define-constant MAX-NODES u21)
(define-constant EXIT-DELAY u10080)                   ;; Stacks blocks (~7 days at 60 s)
(define-constant PREC u1000000000000)                 ;; 1e12 accumulator precision
(define-constant MAX-ASSETS u10)
(define-constant MAX-UINT u340282366920938463463374607431768211455)

(define-constant ERR-NOT-AUTHORIZED (err u900))
(define-constant ERR-PAUSED (err u901))
(define-constant ERR-AMOUNT (err u902))
(define-constant ERR-BELOW-MIN (err u903))
(define-constant ERR-SEATS-FULL (err u904))
(define-constant ERR-NOT-NODE (err u905))
(define-constant ERR-REMAINDER (err u906))
(define-constant ERR-NO-EXIT (err u907))
(define-constant ERR-EXIT-LOCKED (err u908))
(define-constant ERR-ASSET (err u909))
(define-constant ERR-EXISTS (err u910))
(define-constant ERR-NOTHING (err u911))
(define-constant ERR-TOO-MANY (err u912))

(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))

(define-data-var paused bool false)          ;; stops new stakes / top-ups only
(define-data-var total-active uint u0)       ;; sum of active node stakes (earning)
(define-data-var total-exiting uint u0)      ;; HAMR waiting in exit queues
(define-data-var node-list (list 21 principal) (list))
(define-data-var rm-target principal tx-sender)

;; active stake per node (present only while the node holds a seat)
(define-map nodes principal {stake: uint, joined: uint})
;; exit queue, one merged entry per address
(define-map exits principal {amount: uint, unlock: uint})
;; reward assets: acc = reward per staked unit x PREC; carry = rounding remainder (x PREC);
;; undistributed = deposits received while there was no active node
(define-map assets principal {symbol: (string-ascii 12), acc: uint, carry: uint, undistributed: uint, total-in: uint, total-claimed: uint})
(define-data-var asset-keys (list 10 principal) (list))
;; per node per asset: snap = acc at last settlement; owed = settled but unclaimed rewards
(define-map accounts {asset: principal, who: principal} {snap: uint, owed: uint})

(map-set assets STX-KEY {symbol: "STX", acc: u0, carry: u0, undistributed: u0, total-in: u0, total-claimed: u0})
(map-set assets .hamr2-token {symbol: "HAMR", acc: u0, carry: u0, undistributed: u0, total-in: u0, total-claimed: u0})
(var-set asset-keys (list .hamr2-token STX-KEY))

;; ---------- read-only ----------
(define-read-only (get-config)
  {min-stake: MIN-STAKE, max-nodes: MAX-NODES, exit-delay: EXIT-DELAY, prec: PREC, paused: (var-get paused), owner: OWNER,
   total-active: (var-get total-active), total-exiting: (var-get total-exiting), node-count: (len (var-get node-list)),
   stx-key: STX-KEY, height: stacks-block-height})
(define-read-only (get-stx-key) STX-KEY)
(define-read-only (get-nodes) (var-get node-list))
(define-read-only (get-node (who principal)) (map-get? nodes who))
(define-read-only (get-stake (who principal)) (default-to u0 (get stake (map-get? nodes who))))
(define-read-only (is-node (who principal)) (is-some (map-get? nodes who)))
(define-read-only (get-exit (who principal)) (map-get? exits who))
(define-read-only (get-asset (key principal)) (map-get? assets key))
(define-read-only (get-asset-keys) (var-get asset-keys))
(define-read-only (is-reward-asset (key principal)) (is-some (map-get? assets key)))
(define-read-only (get-share-bps (who principal))
  (let ((t (var-get total-active))) (if (is-eq t u0) u0 (/ (* (get-stake who) u10000) t))))

(define-private (min-step (who principal) (best {who: (optional principal), stake: uint}))
  (let ((s (get-stake who)))
    ;; <= : among equal smallest stakes the most recent joiner (later in the list) is the one displaced
    (if (<= s (get stake best)) {who: (some who), stake: s} best)))
;; smallest active node (the one a newcomer would displace when all seats are full)
(define-read-only (get-min-node) (fold min-step (var-get node-list) {who: none, stake: MAX-UINT}))
;; stake a NEW address needs to get a seat right now
(define-read-only (required-stake)
  (if (< (len (var-get node-list)) MAX-NODES)
    MIN-STAKE
    (let ((m (+ (get stake (get-min-node)) u1))) (if (> m MIN-STAKE) m MIN-STAKE))))

;; claimable reward of `who` in asset `key` right now
(define-read-only (pending-reward (key principal) (who principal))
  (match (map-get? assets key) a
    (let ((ac (default-to {snap: u0, owed: u0} (map-get? accounts {asset: key, who: who}))))
      (+ (get owed ac) (/ (* (get-stake who) (- (get acc a) (get snap ac))) PREC)))
    u0))
(define-private (pending-row (key principal) (who principal))
  {asset: key, symbol: (default-to "" (get symbol (map-get? assets key))), amount: (pending-reward key who)})
(define-read-only (get-pending-rewards (who principal))
  (map pending-row (var-get asset-keys) (list who who who who who who who who who who)))
(define-read-only (get-node-info (who principal))
  {node: (map-get? nodes who), exit: (map-get? exits who), share-bps: (get-share-bps who), rewards: (get-pending-rewards who),
   height: stacks-block-height})

;; ---------- reward accounting ----------
(define-private (settle-one (key principal) (st {who: principal, stake: uint}))
  (match (map-get? assets key) a
    (let ((who (get who st)) (ac (default-to {snap: u0, owed: u0} (map-get? accounts {asset: key, who: who}))))
      (map-set accounts {asset: key, who: who}
        {snap: (get acc a), owed: (+ (get owed ac) (/ (* (get stake st) (- (get acc a) (get snap ac))) PREC))})
      st)
    st))
;; must run BEFORE any change of a node's active stake
(define-private (settle-all (who principal))
  (fold settle-one (var-get asset-keys) {who: who, stake: (get-stake who)}))

;; distributes amount + any undistributed backlog over the current active stake
(define-private (credit (key principal) (amount uint))
  (let ((a (unwrap! (map-get? assets key) ERR-ASSET)) (t (var-get total-active)))
    (if (is-eq t u0)
      (map-set assets key (merge a {undistributed: (+ (get undistributed a) amount), total-in: (+ (get total-in a) amount)}))
      (let ((scaled (+ (* (+ amount (get undistributed a)) PREC) (get carry a))) (inc (/ scaled t)))
        (map-set assets key (merge a {acc: (+ (get acc a) inc), carry: (- scaled (* inc t)), undistributed: u0,
                                      total-in: (+ (get total-in a) amount)}))))
    (print {event: "node-reward-in", asset: key, amount: amount, total-active: t})
    (ok true)))

;; Deposit a fee / reward in a registered SIP-010 asset. Paid by tx-sender (markets call this inside the trade,
;; so the trader pays the node half of the fee). Anyone may deposit; nobody can take it back out except nodes via claim.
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

;; pushes an asset's undistributed backlog to the current nodes (anyone can call; no-op without nodes)
(define-public (distribute (key principal))
  (let ((a (unwrap! (map-get? assets key) ERR-ASSET)))
    (asserts! (and (> (get undistributed a) u0) (> (var-get total-active) u0)) ERR-NOTHING)
    (credit key u0)))

;; ---------- payouts (always from this contract to `to`, exact allowance) ----------
(define-private (pay-hamr (amt uint) (to principal))
  (if (is-eq amt u0) (ok true)
    (begin (try! (as-contract? ((with-ft .hamr2-token "hamr" amt)) (try! (contract-call? .hamr2-token transfer amt tx-sender to none)))) (ok true))))

;; ---------- exit queue ----------
(define-private (not-target (p principal)) (not (is-eq p (var-get rm-target))))
(define-private (drop-seat (who principal))
  (begin (var-set rm-target who) (var-set node-list (filter not-target (var-get node-list))) true))

;; moves `amt` of `who`'s HAMR into its exit queue. A matured earlier exit is paid out to `who` first,
;; otherwise the amounts merge and the unlock height restarts from now.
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

;; ---------- node actions ----------
;; Stake (new node) or top up (existing node). Blocked only while paused.
(define-public (stake (amount uint))
  (let ((who tx-sender) (cur (map-get? nodes who)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (> amount u0) ERR-AMOUNT)
    (try! (contract-call? .hamr2-token transfer amount who current-contract none))
    (match cur n
      (begin ;; top-up
        (settle-all who)
        (map-set nodes who (merge n {stake: (+ (get stake n) amount)}))
        (var-set total-active (+ (var-get total-active) amount))
        (print {event: "node-stake", who: who, amount: amount, stake: (+ (get stake n) amount), displaced: none})
        (ok {stake: (+ (get stake n) amount), displaced: none}))
      (let ((m (get-min-node)) (full (>= (len (var-get node-list)) MAX-NODES)))
        (asserts! (>= amount MIN-STAKE) ERR-BELOW-MIN)
        (asserts! (or (not full) (> amount (get stake m))) ERR-SEATS-FULL)
        (if full
          (let ((loser (unwrap-panic (get who m))) (ls (get stake m)))
            (settle-all loser)                     ;; keeps everything it earned
            (map-delete nodes loser)
            (drop-seat loser)
            (var-set total-active (- (var-get total-active) ls))
            (try! (enqueue-exit loser ls))          ;; stake goes to its own exit queue, never confiscated
            (print {event: "node-displaced", who: loser, amount: ls, by: who})
            true)
          true)
        (settle-all who) ;; fresh snapshot (stake 0 -> earns nothing from the past)
        (map-set nodes who {stake: amount, joined: stacks-block-height})
        (var-set node-list (unwrap! (as-max-len? (append (var-get node-list) who) u21) ERR-SEATS-FULL))
        (var-set total-active (+ (var-get total-active) amount))
        (print {event: "node-stake", who: who, amount: amount, stake: amount, displaced: (if full (get who m) none)})
        (ok {stake: amount, displaced: (if full (get who m) none)})))))

;; Request exit of `amount` (all, or part leaving >= MIN-STAKE). Works while paused.
(define-public (request-exit (amount uint))
  (let ((who tx-sender) (n (unwrap! (map-get? nodes who) ERR-NOT-NODE)) (s (get stake n)) (rest (- s (if (<= amount s) amount s))))
    (asserts! (and (> amount u0) (<= amount s)) ERR-AMOUNT)
    (asserts! (or (is-eq rest u0) (>= rest MIN-STAKE)) ERR-REMAINDER)
    (settle-all who)
    (if (is-eq rest u0)
      (begin (map-delete nodes who) (drop-seat who))
      (map-set nodes who (merge n {stake: rest})))
    (var-set total-active (- (var-get total-active) amount))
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

;; Claim your rewards in one SIP-010 asset (HAMR: pass hamr2-token). Works while paused.
(define-public (claim (token <ft>))
  (let ((who tx-sender) (key (contract-of token)) (a (unwrap! (map-get? assets key) ERR-ASSET)))
    (settle-one key {who: who, stake: (get-stake who)})
    (let ((ac (unwrap-panic (map-get? accounts {asset: key, who: who}))) (amt (get owed ac)))
      (asserts! (> amt u0) ERR-NOTHING)
      (map-set accounts {asset: key, who: who} (merge ac {owed: u0}))
      (map-set assets key (merge (unwrap-panic (map-get? assets key)) {total-claimed: (+ (get total-claimed a) amt)}))
      (try! (as-contract? ((with-ft key "*" amt)) (try! (contract-call? token transfer amt tx-sender who none))))
      (print {event: "node-claim", who: who, asset: key, amount: amt})
      (ok amt))))

(define-public (claim-stx)
  (let ((who tx-sender) (a (unwrap! (map-get? assets STX-KEY) ERR-ASSET)))
    (settle-one STX-KEY {who: who, stake: (get-stake who)})
    (let ((ac (unwrap-panic (map-get? accounts {asset: STX-KEY, who: who}))) (amt (get owed ac)))
      (asserts! (> amt u0) ERR-NOTHING)
      (map-set accounts {asset: STX-KEY, who: who} (merge ac {owed: u0}))
      (map-set assets STX-KEY (merge (unwrap-panic (map-get? assets STX-KEY)) {total-claimed: (+ (get total-claimed a) amt)}))
      (try! (as-contract? ((with-stx amt)) (try! (stx-transfer? amt tx-sender who))))
      (print {event: "node-claim", who: who, asset: STX-KEY, amount: amt})
      (ok amt))))

;; ---------- owner (no access to stakes, exits or rewards) ----------
(define-public (set-paused (on bool))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "node-paused", on: on}) (ok (var-set paused on))))

;; register a reward asset (must be done before a market pair in that asset is opened). Cannot be removed.
(define-public (add-reward-asset (token <ft>) (symbol (string-ascii 12)))
  (let ((key (contract-of token)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (map-insert assets key {symbol: symbol, acc: u0, carry: u0, undistributed: u0, total-in: u0, total-claimed: u0}) ERR-EXISTS)
    (var-set asset-keys (unwrap! (as-max-len? (append (var-get asset-keys) key) u10) ERR-TOO-MANY))
    (print {event: "node-add-asset", asset: key, symbol: symbol})
    (ok true)))
