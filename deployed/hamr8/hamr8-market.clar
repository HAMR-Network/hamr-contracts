;; hamr8-market (v5, 2026-12-13; was hamr5): identical to hamr4-market except it trades the v4 token (hamr8-token) and pays the node half to hamr8-node.
;; hamr4-market (2026-12-12): identical to hamr3-market except the node half of the fee goes to .hamr4-node (node = mining pool).
;; HAMR multi-pair market v3 (hamr8-market), testnet, 2026-12-11.
;; Same AMM as hamr2-market (constant product, HAMR/STX + whitelisted SIP-010 pairs, pause stops swaps/new liquidity
;; only, remove-liquidity never blocked) with ONE change: the platform fee is 1% (fee-bps u100, cap 3%) and it is split
;;   - half (NODE-SHARE-BPS = 50% of the fee, i.e. 0.5% of the trade) to the node reward pool .hamr8-node (fixed, cannot be changed)
;;   - the rest (0.5%) to the dev wallet.
;; With no active node the node half waits inside hamr8-node ("undistributed") until nodes exist; it never goes to any other address.
;; A pair can only be opened when hamr8-node accepts that asset as a reward asset.
;; hamr2-market (0.5% fee) stays deployed: its LPs can always remove their liquidity there themselves.
;; Security review 2026-12-13: remove-liquidity on an empty pool now returns ERR-LP instead of a division-by-zero abort.

(use-trait ft .hamr-ft-trait.sip-010-trait)

(define-constant OWNER tx-sender)
(define-constant STX-KEY current-contract) ;; pool key for the HAMR/STX pool
(define-constant ERR-NOT-AUTHORIZED (err u400))
(define-constant ERR-ZERO (err u401))
(define-constant ERR-SLIPPAGE (err u402))
(define-constant ERR-NO-LIQUIDITY (err u403))
(define-constant ERR-BAD-PARAM (err u404))
(define-constant ERR-NOT-WHITELISTED (err u405))
(define-constant ERR-PAUSED (err u406))
(define-constant ERR-EXISTS (err u407))
(define-constant ERR-LP (err u408))
(define-constant MAX-FEE-BPS u300) ;; platform fee cap 3%
(define-constant ERR-MIN-OUT (err u409))
(define-constant ERR-NODE-ASSET (err u410))
(define-constant NODE-SHARE-BPS u5000) ;; 50% of the fee goes to the node pool
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
(define-data-var paused bool false) ;; emergency switch: stops swaps and new liquidity; withdrawals of liquidity always stay open

(define-data-var fee-bps uint u100) ;; 1% total = 0.5% nodes + 0.5% dev
(define-data-var dev-wallet principal tx-sender)

;; key = token contract (or STX-KEY). Presence in this map = whitelisted.
(define-map pools principal
  {symbol: (string-ascii 12), decimals: uint, enabled: bool,
   reserve-hamr: uint, reserve-token: uint, lp-supply: uint, fees-hamr: uint, fees-token: uint})
(define-map lp {pool: principal, who: principal} uint)
(define-data-var pool-keys (list 20 principal) (list))

(map-set pools STX-KEY {symbol: "STX", decimals: u6, enabled: true, reserve-hamr: u0, reserve-token: u0, lp-supply: u0, fees-hamr: u0, fees-token: u0})
(var-set pool-keys (list STX-KEY))

;; ---------- read-only ----------
(define-read-only (platform-fee (amount uint)) (/ (* amount (var-get fee-bps)) u10000))
(define-read-only (get-amount-out (amount-in uint) (reserve-in uint) (reserve-out uint))
  (/ (* amount-in reserve-out) (+ reserve-in amount-in)))
(define-read-only (get-stx-key) STX-KEY)
(define-read-only (get-pool (key principal)) (map-get? pools key))
(define-read-only (get-pool-keys) (var-get pool-keys))
(define-read-only (is-whitelisted (key principal)) (is-some (map-get? pools key)))
(define-read-only (get-lp-balance (key principal) (who principal)) (default-to u0 (map-get? lp {pool: key, who: who})))
(define-read-only (get-config) {fee-bps: (var-get fee-bps), node-share-bps: NODE-SHARE-BPS, node-pool: .hamr8-node, dev-wallet: (var-get dev-wallet), owner: OWNER, paused: (var-get paused)})
;; how a fee is split: node part (to hamr8-node) and dev part
(define-read-only (fee-split (f uint)) (let ((n (/ (* f NODE-SHARE-BPS) u10000))) {node: n, dev: (- f n)}))

;; buy = pay token, get HAMR. sell = pay HAMR, get token.
(define-read-only (quote-buy (key principal) (token-in uint))
  (match (map-get? pools key) p
    (let ((f (platform-fee token-in)))
      (some {fee: f, out: (get-amount-out (- token-in f) (get reserve-token p) (get reserve-hamr p))}))
    none))
(define-read-only (quote-sell (key principal) (hamr-in uint))
  (match (map-get? pools key) p
    (let ((f (platform-fee hamr-in)))
      (some {fee: f, out: (get-amount-out (- hamr-in f) (get reserve-hamr p) (get reserve-token p))}))
    none))

;; ---------- internal ----------
(define-private (pool-or-fail (key principal)) (ok (unwrap! (map-get? pools key) ERR-NOT-WHITELISTED)))
(define-private (lp-add (key principal) (who principal) (n uint))
  (map-set lp {pool: key, who: who} (+ n (get-lp-balance key who))))

(define-private (pay-out-hamr (amount uint) (to principal))
  (begin
    (if (> amount u0)
      (try! (as-contract? ((with-ft .hamr8-token "hamr" amount))
        (try! (contract-call? .hamr8-token transfer amount tx-sender to none))))
      true)
    (ok true)))
(define-private (pay-out-token (token <ft>) (amount uint) (to principal))
  (begin
    (if (> amount u0)
      (try! (as-contract? ((with-ft (contract-of token) "*" amount))
        (try! (contract-call? token transfer amount tx-sender to none))))
      true)
    (ok true)))
(define-private (pay-out-stx (amount uint) (to principal))
  (begin
    (if (> amount u0)
      (try! (as-contract? ((with-stx amount)) (try! (stx-transfer? amount tx-sender to))))
      true)
    (ok true)))

;; computes the LP for a deposit; for an existing pool the token side is taken proportionally (rounded up)
(define-private (lp-math (p {symbol: (string-ascii 12), decimals: uint, enabled: bool, reserve-hamr: uint, reserve-token: uint, lp-supply: uint, fees-hamr: uint, fees-token: uint}) (hamr-amount uint) (max-token uint))
  (let ((rh (get reserve-hamr p)) (rt (get reserve-token p)) (supply (get lp-supply p))
        (tok (if (is-eq supply u0) max-token (+ u1 (/ (* hamr-amount rt) rh))))
        (n (if (is-eq supply u0) (sqrti (* hamr-amount tok)) (/ (* hamr-amount supply) rh))))
    {token: tok, lp: n}))

;; ---------- fee routing (paid by the trader, tx-sender) ----------
(define-private (fee-stx (f uint) (who principal))
  (let ((sp (fee-split f)))
    (if (> (get node sp) u0) (try! (contract-call? .hamr8-node add-reward-stx (get node sp))) true)
    (if (> (get dev sp) u0) (try! (stx-transfer? (get dev sp) who (var-get dev-wallet))) true)
    (ok sp)))
(define-private (fee-hamr (f uint) (who principal))
  (let ((sp (fee-split f)))
    (if (> (get node sp) u0) (try! (contract-call? .hamr8-node add-reward .hamr8-token (get node sp))) true)
    (if (> (get dev sp) u0) (try! (contract-call? .hamr8-token transfer (get dev sp) who (var-get dev-wallet) none)) true)
    (ok sp)))
(define-private (fee-token (token <ft>) (f uint) (who principal))
  (let ((sp (fee-split f)))
    (if (> (get node sp) u0) (try! (contract-call? .hamr8-node add-reward token (get node sp))) true)
    (if (> (get dev sp) u0) (try! (contract-call? token transfer (get dev sp) who (var-get dev-wallet) none)) true)
    (ok sp)))

;; ---------- HAMR / STX ----------
(define-public (add-liquidity-stx (hamr-amount uint) (max-stx uint) (min-lp uint))
  (let ((p (try! (pool-or-fail STX-KEY))) (who tx-sender) (m (lp-math p hamr-amount max-stx)) (amt (get token m)) (n (get lp m)))
    (asserts! (and (get enabled p) (not (var-get paused))) ERR-PAUSED)
    (asserts! (and (> hamr-amount u0) (> amt u0)) ERR-ZERO)
    (asserts! (<= amt max-stx) ERR-SLIPPAGE)
    (asserts! (and (> n u0) (>= n min-lp)) ERR-SLIPPAGE)
    (try! (contract-call? .hamr8-token transfer hamr-amount who current-contract none))
    (try! (stx-transfer? amt who current-contract))
    (lp-add STX-KEY who n)
    (map-set pools STX-KEY (merge p {reserve-hamr: (+ (get reserve-hamr p) hamr-amount), reserve-token: (+ (get reserve-token p) amt), lp-supply: (+ (get lp-supply p) n)}))
    (print {event: "add-liquidity", pool: "STX", who: who, hamr: hamr-amount, token: amt, lp: n})
    (ok {hamr: hamr-amount, token: amt, lp: n})))

(define-public (remove-liquidity-stx (n uint) (min-hamr uint) (min-stx uint))
  (let ((p (try! (pool-or-fail STX-KEY))) (who tx-sender) (mine (get-lp-balance STX-KEY who)) (supply (get lp-supply p))
        (h-out (if (is-eq supply u0) u0 (/ (* n (get reserve-hamr p)) supply))) (t-out (if (is-eq supply u0) u0 (/ (* n (get reserve-token p)) supply))))
    (asserts! (> n u0) ERR-ZERO)
    (asserts! (<= n mine) ERR-LP)
    (asserts! (and (>= h-out min-hamr) (>= t-out min-stx)) ERR-SLIPPAGE)
    (map-set lp {pool: STX-KEY, who: who} (- mine n))
    (try! (pay-out-hamr h-out who))
    (try! (pay-out-stx t-out who))
    (map-set pools STX-KEY (merge p {reserve-hamr: (- (get reserve-hamr p) h-out), reserve-token: (- (get reserve-token p) t-out), lp-supply: (- supply n)}))
    (print {event: "remove-liquidity", pool: "STX", who: who, hamr: h-out, token: t-out, lp: n})
    (ok {hamr: h-out, token: t-out})))

(define-public (swap-stx-for-hamr (stx-in uint) (min-out uint))
  (let ((p (try! (pool-or-fail STX-KEY))) (who tx-sender) (rh (get reserve-hamr p)) (rt (get reserve-token p))
        (f (platform-fee stx-in)) (net (- stx-in f)) (out (get-amount-out net rt rh)) (dev (var-get dev-wallet)))
    (asserts! (and (get enabled p) (not (var-get paused))) ERR-PAUSED)
    (asserts! (> stx-in u0) ERR-ZERO)
    (asserts! (and (> rh u0) (> rt u0)) ERR-NO-LIQUIDITY)
    (asserts! (> min-out u0) ERR-MIN-OUT)
    (asserts! (and (> out u0) (>= out min-out)) ERR-SLIPPAGE)
    (try! (fee-stx f who))
    (try! (stx-transfer? net who current-contract))
    (try! (pay-out-hamr out who))
    (map-set pools STX-KEY (merge p {reserve-token: (+ rt net), reserve-hamr: (- rh out), fees-token: (+ (get fees-token p) f)}))
    (print {event: "swap", pool: "STX", side: "buy", who: who, in: stx-in, out: out, fee: f, fee-node: (get node (fee-split f)), fee-asset: "STX", dev: dev})
    (ok {out: out, fee: f})))

(define-public (swap-hamr-for-stx (hamr-in uint) (min-out uint))
  (let ((p (try! (pool-or-fail STX-KEY))) (who tx-sender) (rh (get reserve-hamr p)) (rt (get reserve-token p))
        (f (platform-fee hamr-in)) (net (- hamr-in f)) (out (get-amount-out net rh rt)) (dev (var-get dev-wallet)))
    (asserts! (and (get enabled p) (not (var-get paused))) ERR-PAUSED)
    (asserts! (> hamr-in u0) ERR-ZERO)
    (asserts! (and (> rh u0) (> rt u0)) ERR-NO-LIQUIDITY)
    (asserts! (> min-out u0) ERR-MIN-OUT)
    (asserts! (and (> out u0) (>= out min-out)) ERR-SLIPPAGE)
    (try! (fee-hamr f who))
    (try! (contract-call? .hamr8-token transfer net who current-contract none))
    (try! (pay-out-stx out who))
    (map-set pools STX-KEY (merge p {reserve-hamr: (+ rh net), reserve-token: (- rt out), fees-hamr: (+ (get fees-hamr p) f)}))
    (print {event: "swap", pool: "STX", side: "sell", who: who, in: hamr-in, out: out, fee: f, fee-node: (get node (fee-split f)), fee-asset: "HAMR", dev: dev})
    (ok {out: out, fee: f})))

;; ---------- HAMR / SIP-010 token ----------
(define-public (add-liquidity (token <ft>) (hamr-amount uint) (max-token uint) (min-lp uint))
  (let ((key (contract-of token)) (p (try! (pool-or-fail key))) (who tx-sender) (m (lp-math p hamr-amount max-token)) (amt (get token m)) (n (get lp m)))
    (asserts! (not (is-eq key STX-KEY)) ERR-BAD-PARAM)
    (asserts! (and (get enabled p) (not (var-get paused))) ERR-PAUSED)
    (asserts! (and (> hamr-amount u0) (> amt u0)) ERR-ZERO)
    (asserts! (<= amt max-token) ERR-SLIPPAGE)
    (asserts! (and (> n u0) (>= n min-lp)) ERR-SLIPPAGE)
    (try! (contract-call? .hamr8-token transfer hamr-amount who current-contract none))
    (try! (contract-call? token transfer amt who current-contract none))
    (lp-add key who n)
    (map-set pools key (merge p {reserve-hamr: (+ (get reserve-hamr p) hamr-amount), reserve-token: (+ (get reserve-token p) amt), lp-supply: (+ (get lp-supply p) n)}))
    (print {event: "add-liquidity", pool: (get symbol p), token: key, who: who, hamr: hamr-amount, amount: amt, lp: n})
    (ok {hamr: hamr-amount, token: amt, lp: n})))

(define-public (remove-liquidity (token <ft>) (n uint) (min-hamr uint) (min-token uint))
  (let ((key (contract-of token)) (p (try! (pool-or-fail key))) (who tx-sender) (mine (get-lp-balance key who)) (supply (get lp-supply p))
        (h-out (if (is-eq supply u0) u0 (/ (* n (get reserve-hamr p)) supply))) (t-out (if (is-eq supply u0) u0 (/ (* n (get reserve-token p)) supply))))
    (asserts! (not (is-eq key STX-KEY)) ERR-BAD-PARAM)
    (asserts! (> n u0) ERR-ZERO)
    (asserts! (<= n mine) ERR-LP)
    (asserts! (and (>= h-out min-hamr) (>= t-out min-token)) ERR-SLIPPAGE)
    (map-set lp {pool: key, who: who} (- mine n))
    (try! (pay-out-hamr h-out who))
    (try! (pay-out-token token t-out who))
    (map-set pools key (merge p {reserve-hamr: (- (get reserve-hamr p) h-out), reserve-token: (- (get reserve-token p) t-out), lp-supply: (- supply n)}))
    (print {event: "remove-liquidity", pool: (get symbol p), token: key, who: who, hamr: h-out, amount: t-out, lp: n})
    (ok {hamr: h-out, token: t-out})))

(define-public (swap-token-for-hamr (token <ft>) (token-in uint) (min-out uint))
  (let ((key (contract-of token)) (p (try! (pool-or-fail key))) (who tx-sender) (rh (get reserve-hamr p)) (rt (get reserve-token p))
        (f (platform-fee token-in)) (net (- token-in f)) (out (get-amount-out net rt rh)) (dev (var-get dev-wallet)))
    (asserts! (not (is-eq key STX-KEY)) ERR-BAD-PARAM)
    (asserts! (and (get enabled p) (not (var-get paused))) ERR-PAUSED)
    (asserts! (> token-in u0) ERR-ZERO)
    (asserts! (and (> rh u0) (> rt u0)) ERR-NO-LIQUIDITY)
    (asserts! (> min-out u0) ERR-MIN-OUT)
    (asserts! (and (> out u0) (>= out min-out)) ERR-SLIPPAGE)
    (try! (fee-token token f who))
    (try! (contract-call? token transfer net who current-contract none))
    (try! (pay-out-hamr out who))
    (map-set pools key (merge p {reserve-token: (+ rt net), reserve-hamr: (- rh out), fees-token: (+ (get fees-token p) f)}))
    (print {event: "swap", pool: (get symbol p), token: key, side: "buy", who: who, in: token-in, out: out, fee: f, fee-node: (get node (fee-split f)), fee-asset: (get symbol p), dev: dev})
    (ok {out: out, fee: f})))

(define-public (swap-hamr-for-token (token <ft>) (hamr-in uint) (min-out uint))
  (let ((key (contract-of token)) (p (try! (pool-or-fail key))) (who tx-sender) (rh (get reserve-hamr p)) (rt (get reserve-token p))
        (f (platform-fee hamr-in)) (net (- hamr-in f)) (out (get-amount-out net rh rt)) (dev (var-get dev-wallet)))
    (asserts! (not (is-eq key STX-KEY)) ERR-BAD-PARAM)
    (asserts! (and (get enabled p) (not (var-get paused))) ERR-PAUSED)
    (asserts! (> hamr-in u0) ERR-ZERO)
    (asserts! (and (> rh u0) (> rt u0)) ERR-NO-LIQUIDITY)
    (asserts! (> min-out u0) ERR-MIN-OUT)
    (asserts! (and (> out u0) (>= out min-out)) ERR-SLIPPAGE)
    (try! (fee-hamr f who))
    (try! (contract-call? .hamr8-token transfer net who current-contract none))
    (try! (pay-out-token token out who))
    (map-set pools key (merge p {reserve-hamr: (+ rh net), reserve-token: (- rt out), fees-hamr: (+ (get fees-hamr p) f)}))
    (print {event: "swap", pool: (get symbol p), token: key, side: "sell", who: who, in: hamr-in, out: out, fee: f, fee-node: (get node (fee-split f)), fee-asset: "HAMR", dev: dev})
    (ok {out: out, fee: f})))

;; ---------- owner ----------
;; The owner can only: whitelist pairs, pause, set the total fee (<= 3%; nodes always get half), set the dev fee wallet.
;; There is no function that moves pool reserves or LP shares to anyone but the LP who owns them.
(define-public (set-paused (on bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "paused", on: on})
    (ok (var-set paused on))))

(define-public (add-pair (token <ft>) (symbol (string-ascii 12)))
  (let ((key (contract-of token)) (dec (try! (contract-call? token get-decimals))))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq key .hamr8-token)) ERR-BAD-PARAM)
    (asserts! (contract-call? .hamr8-node is-reward-asset key) ERR-NODE-ASSET) ;; node pool must accept this asset first
    (asserts! (map-insert pools key {symbol: symbol, decimals: dec, enabled: true, reserve-hamr: u0, reserve-token: u0, lp-supply: u0, fees-hamr: u0, fees-token: u0}) ERR-EXISTS)
    (var-set pool-keys (unwrap! (as-max-len? (append (var-get pool-keys) key) u20) ERR-BAD-PARAM))
    (print {event: "add-pair", token: key, symbol: symbol, decimals: dec})
    (ok true)))

;; pausing stops new swaps/deposits; LPs can still withdraw
(define-public (set-pair-enabled (key principal) (on bool))
  (let ((p (try! (pool-or-fail key))))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (ok (map-set pools key (merge p {enabled: on})))))

(define-public (set-fee-bps (bps uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (<= bps MAX-FEE-BPS) ERR-BAD-PARAM)
    (ok (var-set fee-bps bps))))

(define-public (set-dev-wallet (w principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (ok (var-set dev-wallet w))))
