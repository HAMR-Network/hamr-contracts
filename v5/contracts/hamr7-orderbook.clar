;; hamr7-orderbook (v5, 2026-12-13; was hamr5): identical to hamr4-orderbook except it trades the v4 token (hamr7-token) and pays the node half to hamr7-node.
;; hamr4-orderbook (2026-12-12): identical to hamr3-orderbook except the node half of the fee goes to .hamr4-node (node = mining pool).
;; Thunder Hammer (HAMR) limit-order book v3, testnet (hamr7-orderbook), 2026-12-11.
;; Same as hamr2-orderbook except the fee: each side pays 1% of what it RECEIVES on a fill, split
;; 50% (0.5% of the fill) to the node reward pool .hamr7-node (fixed) and 50% (0.5%) to the dev wallet.
;; hamr2-orderbook stays deployed; makers there can always cancel and get their escrow back themselves.
;;
;; Simplified on-chain order book ("maker posts, taker picks levels"):
;;  - A maker posts a limit order. The asset it offers is held by this contract (escrow):
;;      buy order  = maker escrows the quote asset (STX / sBTC / USDCx / test-USDT) for amount x price (rounded up)
;;      sell order = maker escrows the HAMR amount
;;  - A taker fills resting orders by naming up to 8 order ids. The contract checks every filled order is on the
;;    right side of the taker's limit price and that the named orders are in price-then-time priority
;;    (best price first, older id first at the same price). Picking WHICH orders to name (the whole book scan) is done
;;    by the front end, because Clarity has no cheap sorted index; the contract cannot see orders the taker did not name.
;;  - buy / sell can also post the unfilled remainder as a new resting order (a normal limit order).
;;  - The maker can cancel at any time and gets the whole remaining escrow back. Cancel is NEVER paused.
;;  - Fee: 1% of what each side RECEIVES on every fill: half to the hamr7-node reward pool, half to the dev wallet.
;;  - The owner can only whitelist pairs, pause new orders / fills, and change the fee recipient.
;;    There is no function that lets the owner (or anyone) move, freeze or burn escrowed assets:
;;    escrow only ever leaves to its maker (cancel / dust refund) or to a counterparty in a fill the maker priced.
;;  - Fixed fee (constant), no minting, no burning.
;;
;; Price unit: P = (quote base units per 1 whole HAMR) x 10^6.   quote = hamr-units x P / 10^14.

(use-trait ft .hamr-ft-trait.sip-010-trait)

(define-constant OWNER tx-sender)
(define-constant STX-KEY current-contract) ;; pair key of the HAMR/STX book
(define-constant SCALE u100000000000000)   ;; 1e8 (HAMR decimals) x 1e6 (price precision)
(define-constant FEE-BPS u100)             ;; 1% total, fixed
(define-constant NODE-SHARE-BPS u5000)     ;; half of every fee goes to hamr7-node
(define-constant MIN-AMOUNT u10000000)     ;; 0.1 HAMR minimum order (anti-dust)
(define-constant MAX-UINT u340282366920938463463374607431768211455)

(define-constant ERR-NOT-AUTHORIZED (err u800))
(define-constant ERR-PAIR (err u801))
(define-constant ERR-PAUSED (err u802))
(define-constant ERR-AMOUNT (err u803))
(define-constant ERR-PRICE (err u804))
(define-constant ERR-NO-ORDER (err u805))
(define-constant ERR-NOT-MAKER (err u806))
(define-constant ERR-PRIORITY (err u807))
(define-constant ERR-EXISTS (err u808))
(define-constant ERR-NOTHING (err u809))
(define-constant ERR-NODE-ASSET (err u810))

(define-data-var paused bool false)
(define-data-var dev-wallet principal tx-sender)
(define-data-var last-id uint u0)

(define-map pairs principal {symbol: (string-ascii 12), enabled: bool})
(map-set pairs STX-KEY {symbol: "STX", enabled: true})

(define-map orders uint
  {maker: principal, pair: principal, buy: bool, price: uint, amount: uint, remaining: uint, escrow: uint, created: uint})

(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))

;; ---------- read-only ----------
(define-read-only (fee-of (x uint)) (/ (* x FEE-BPS) u10000))
(define-read-only (node-part (f uint)) (/ (* f NODE-SHARE-BPS) u10000))
(define-read-only (quote-floor (amount uint) (price uint)) (/ (* amount price) SCALE))
(define-read-only (quote-ceil (amount uint) (price uint)) (/ (+ (* amount price) (- SCALE u1)) SCALE))
(define-read-only (get-order (id uint)) (map-get? orders id))
(define-read-only (get-orders (ids (list 100 uint))) (map get-order ids))
(define-read-only (get-last-id) (var-get last-id))
(define-read-only (get-pair (key principal)) (map-get? pairs key))
(define-read-only (get-stx-key) STX-KEY)
(define-read-only (get-config)
  {fee-bps: FEE-BPS, node-share-bps: NODE-SHARE-BPS, node-pool: .hamr7-node, min-amount: MIN-AMOUNT, scale: SCALE, dev-wallet: (var-get dev-wallet), owner: OWNER, paused: (var-get paused), last-id: (var-get last-id)})

;; ---------- asset movement helpers ----------
(define-private (pair-key (token <ft>) (is-stx bool)) (if is-stx STX-KEY (contract-of token)))

(define-private (open-pair (token <ft>) (is-stx bool))
  (let ((key (pair-key token is-stx)) (p (unwrap! (map-get? pairs key) ERR-PAIR)))
    (asserts! (or is-stx (not (is-eq key STX-KEY))) ERR-PAIR)
    (asserts! (and (get enabled p) (not (var-get paused))) ERR-PAUSED)
    (ok key)))

;; user (tx-sender) -> someone, quote asset
(define-private (q-send (token <ft>) (is-stx bool) (amt uint) (from principal) (to principal))
  (if (is-eq amt u0) (ok true)
    (if is-stx (stx-transfer? amt from to) (contract-call? token transfer amt from to none))))
;; this contract (escrow) -> someone, quote asset, with an exact outflow allowance
(define-private (q-pay (token <ft>) (is-stx bool) (amt uint) (to principal))
  (if (is-eq amt u0) (ok true)
    (if is-stx
      (begin (try! (as-contract? ((with-stx amt)) (try! (stx-transfer? amt tx-sender to)))) (ok true))
      (begin (try! (as-contract? ((with-ft (contract-of token) "*" amt)) (try! (contract-call? token transfer amt tx-sender to none)))) (ok true)))))
(define-private (h-send (amt uint) (from principal) (to principal))
  (if (is-eq amt u0) (ok true) (contract-call? .hamr7-token transfer amt from to none)))
(define-private (h-pay (amt uint) (to principal))
  (if (is-eq amt u0) (ok true)
    (begin (try! (as-contract? ((with-ft .hamr7-token "hamr" amt)) (try! (contract-call? .hamr7-token transfer amt tx-sender to none)))) (ok true))))

;; ---------- fee routing ----------
;; fee paid by the taker from its own wallet (tx-sender)
(define-private (fee-q-send (token <ft>) (is-stx bool) (f uint) (from principal) (dev principal))
  (let ((n (node-part f)))
    (if (> n u0) (try! (if is-stx (contract-call? .hamr7-node add-reward-stx n) (contract-call? .hamr7-node add-reward token n))) true)
    (q-send token is-stx (- f n) from dev)))
(define-private (fee-h-send (f uint) (from principal) (dev principal))
  (let ((n (node-part f)))
    (if (> n u0) (try! (contract-call? .hamr7-node add-reward .hamr7-token n)) true)
    (h-send (- f n) from dev)))
;; fee taken out of a maker's escrow held by this contract
(define-private (fee-q-pay (token <ft>) (is-stx bool) (f uint) (dev principal))
  (let ((n (node-part f)))
    (if (> n u0)
      (if is-stx
        (try! (as-contract? ((with-stx n)) (try! (contract-call? .hamr7-node add-reward-stx n))))
        (try! (as-contract? ((with-ft (contract-of token) "*" n)) (try! (contract-call? .hamr7-node add-reward token n)))))
      true)
    (q-pay token is-stx (- f n) dev)))
(define-private (fee-h-pay (f uint) (dev principal))
  (let ((n (node-part f)))
    (if (> n u0) (try! (as-contract? ((with-ft .hamr7-token "hamr" n)) (try! (contract-call? .hamr7-node add-reward .hamr7-token n)))) true)
    (h-pay (- f n) dev)))

;; ---------- fills ----------
;; st: left = HAMR the taker still wants to trade; hamr = HAMR filled; quote = quote asset exchanged (gross);
;;     lp / lid = price and id of the previous filled order (priority check)
(define-private (step (token <ft>) (is-stx bool) (key principal) (taker-buy bool) (limit uint) (oid (optional uint))
    (st {left: uint, hamr: uint, quote: uint, n: uint, lp: uint, lid: uint}))
  (match oid id
    (match (map-get? orders id) o
      (let ((who tx-sender) (maker (get maker o)) (price (get price o)) (fill (if (< (get left st) (get remaining o)) (get left st) (get remaining o))))
        (if (or (is-eq (get left st) u0) (not (is-eq (get pair o) key)) (is-eq (get buy o) taker-buy) (is-eq maker who)
                (if taker-buy (> price limit) (< price limit)))
          (ok st) ;; skip: nothing left, other book, same side, own order, or outside the limit
          (let ((q (if taker-buy (quote-ceil fill price) (quote-floor fill price)))
                (fh (fee-of fill)) (fq (fee-of q)) (dev (var-get dev-wallet))
                (rem (- (get remaining o) fill))
                (esc-left (- (get escrow o) (if taker-buy fill q))))
            ;; price-then-time priority among the orders the taker named
            (asserts! (if taker-buy
                          (or (> price (get lp st)) (and (is-eq price (get lp st)) (> id (get lid st))))
                          (or (< price (get lp st)) (and (is-eq price (get lp st)) (> id (get lid st))))) ERR-PRIORITY)
            (asserts! (> q u0) ERR-AMOUNT)
            (if taker-buy
              (begin ;; maker sold HAMR (escrowed); taker pays quote now
                (try! (q-send token is-stx (- q fq) who maker))
                (try! (fee-q-send token is-stx fq who dev))
                (try! (h-pay (- fill fh) who))
                (try! (fee-h-pay fh dev)))
              (begin ;; maker bought HAMR (quote escrowed); taker delivers HAMR now
                (try! (h-send (- fill fh) who maker))
                (try! (fee-h-send fh who dev))
                (try! (q-pay token is-stx (- q fq) who))
                (try! (fee-q-pay token is-stx fq dev))))
            (if (is-eq rem u0)
              (begin
                ;; fully filled: return any rounding dust left in a buy order's escrow to its maker
                (if (get buy o) (try! (q-pay token is-stx esc-left maker)) true)
                (map-delete orders id))
              (map-set orders id (merge o {remaining: rem, escrow: esc-left})))
            (print {event: "ob-fill", id: id, pair: key, maker: maker, taker: who, side: (if taker-buy "buy" "sell"),
                    price: price, hamr: fill, quote: q, fee-hamr: fh, fee-quote: fq, node-hamr: (node-part fh), node-quote: (node-part fq), remaining: rem, dev: dev})
            (ok {left: (- (get left st) fill), hamr: (+ (get hamr st) fill), quote: (+ (get quote st) q), n: (+ (get n st) u1), lp: price, lid: id}))))
      (ok st)) ;; order gone (filled / cancelled meanwhile): skip
    (ok st)))

(define-private (run (token <ft>) (is-stx bool) (key principal) (taker-buy bool) (limit uint) (amount uint) (ids (list 8 uint)))
  (let ((s0 {left: amount, hamr: u0, quote: u0, n: u0, lp: (if taker-buy u0 MAX-UINT), lid: u0})
        (s1 (try! (step token is-stx key taker-buy limit (element-at? ids u0) s0)))
        (s2 (try! (step token is-stx key taker-buy limit (element-at? ids u1) s1)))
        (s3 (try! (step token is-stx key taker-buy limit (element-at? ids u2) s2)))
        (s4 (try! (step token is-stx key taker-buy limit (element-at? ids u3) s3)))
        (s5 (try! (step token is-stx key taker-buy limit (element-at? ids u4) s4)))
        (s6 (try! (step token is-stx key taker-buy limit (element-at? ids u5) s5)))
        (s7 (try! (step token is-stx key taker-buy limit (element-at? ids u6) s6))))
    (step token is-stx key taker-buy limit (element-at? ids u7) s7)))

;; posts a resting order with the remaining amount
(define-private (post (token <ft>) (is-stx bool) (key principal) (is-buy bool) (price uint) (amount uint))
  (let ((id (+ (var-get last-id) u1)) (who tx-sender) (esc (if is-buy (quote-ceil amount price) amount)))
    (asserts! (>= amount MIN-AMOUNT) ERR-AMOUNT)
    (asserts! (> (quote-floor amount price) u0) ERR-AMOUNT)
    (if is-buy (try! (q-send token is-stx esc who current-contract)) (try! (h-send esc who current-contract)))
    (map-set orders id {maker: who, pair: key, buy: is-buy, price: price, amount: amount, remaining: amount, escrow: esc, created: stacks-block-height})
    (var-set last-id id)
    (print {event: "ob-place", id: id, pair: key, maker: who, side: (if is-buy "buy" "sell"), price: price, hamr: amount, escrow: esc})
    (ok id)))

(define-private (trade (token <ft>) (is-stx bool) (taker-buy bool) (price uint) (amount uint) (take (list 8 uint)) (post-rest bool))
  (begin
    (asserts! (> price u0) ERR-PRICE)
    (asserts! (> amount u0) ERR-AMOUNT)
    (let ((key (try! (open-pair token is-stx)))
          (r (try! (run token is-stx key taker-buy price amount take)))
          (rest (get left r))
          (oid (if (and post-rest (> rest u0)) (some (try! (post token is-stx key taker-buy price rest))) none)))
      (asserts! (or (> (get n r) u0) (is-some oid)) ERR-NOTHING)
      (ok {filled: (get hamr r), quote: (get quote r), fills: (get n r), order: oid, unfilled: (if (is-some oid) u0 rest)}))))

;; ---------- public ----------
;; Buy `amount` HAMR at `price` or better: fill the named asks (`take`), then optionally post the rest as a bid.
;; For the STX book pass is-stx = true (the token argument is then ignored; pass any SIP-010 contract).
(define-public (buy (token <ft>) (is-stx bool) (price uint) (amount uint) (take (list 8 uint)) (post-rest bool))
  (trade token is-stx true price amount take post-rest))

;; Sell `amount` HAMR at `price` or better: fill the named bids, then optionally post the rest as an ask.
(define-public (sell (token <ft>) (is-stx bool) (price uint) (amount uint) (take (list 8 uint)) (post-rest bool))
  (trade token is-stx false price amount take post-rest))

;; Only the maker can cancel; returns the whole remaining escrow. Works even when paused or the pair is disabled.
(define-public (cancel (token <ft>) (is-stx bool) (id uint))
  (let ((o (unwrap! (map-get? orders id) ERR-NO-ORDER)) (who tx-sender))
    (asserts! (is-eq (get maker o) who) ERR-NOT-MAKER)
    (asserts! (is-eq (get pair o) (pair-key token is-stx)) ERR-PAIR) ;; refund must be paid in this order's own asset
    (map-delete orders id)
    (if (get buy o) (try! (q-pay token is-stx (get escrow o) who)) (try! (h-pay (get escrow o) who)))
    (print {event: "ob-cancel", id: id, pair: (get pair o), maker: who, side: (if (get buy o) "buy" "sell"), price: (get price o), hamr: (get remaining o), refund: (get escrow o)})
    (ok (get escrow o))))

;; ---------- owner (no access to escrow) ----------
(define-public (set-paused (on bool))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "ob-paused", on: on}) (ok (var-set paused on))))

(define-public (add-pair (token <ft>) (symbol (string-ascii 12)))
  (let ((key (contract-of token)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq key .hamr7-token)) ERR-PAIR)
    (asserts! (contract-call? .hamr7-node is-reward-asset key) ERR-NODE-ASSET)
    (asserts! (map-insert pairs key {symbol: symbol, enabled: true}) ERR-EXISTS)
    (print {event: "ob-add-pair", token: key, symbol: symbol})
    (ok true)))

(define-public (set-pair-enabled (key principal) (on bool))
  (let ((p (unwrap! (map-get? pairs key) ERR-PAIR)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (ok (map-set pairs key (merge p {enabled: on})))))

(define-public (set-dev-wallet (w principal))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "ob-dev-wallet", wallet: w}) (ok (var-set dev-wallet w))))
