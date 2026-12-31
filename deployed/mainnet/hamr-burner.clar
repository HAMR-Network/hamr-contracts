;; Thunder Hammer burn router (hamr-burner).
;;  - get-fee-wallet: proxy to hamr-admin (the single, time-locked fee wallet).
;;  - STX buyback-burn reserve: STX can't be burned, so the burn half of STX payments (STX upgrades, 5% STX resale fee) is
;;    deposited here (deposit-reserve, the payer signs) and can ONLY be spent buying HAMR from sell orders on
;;    hamr-orderbook and burning all of it in the same tx: a public, delayed proposal the guardian can veto, at most 10% of
;;    the reserve each (see propose-buyback). Nobody can withdraw the reserve. There is no AMM pool on mainnet.
;;  - flush: anything else that lands here (not reserve) is forwarded 100% to the fee wallet (anyone may call).
;; Holds no user assets, mints nothing.

(define-constant ERR-NOT-AUTHORIZED (err u1000))
(define-constant ERR-BALANCE (err u1001))
(define-constant ERR-ZERO (err u1002))
(define-constant ERR-RESERVE (err u1003))
(define-constant ERR-NOTHING (err u1004))

(define-data-var stx-reserve uint u0)
(define-data-var burned-buyback uint u0)
(define-data-var stx-reserved-total uint u0)
(define-data-var stx-spent uint u0)
(define-data-var fee-wallet-hamr uint u0)
(define-data-var fee-wallet-stx uint u0)

(define-private (is-owner) (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))))
(define-read-only (hamr-balance) (unwrap-panic (contract-call? .hamr-token get-balance current-contract)))
(define-read-only (stx-balance) (stx-get-balance current-contract))

;; the payer (tx-sender) adds STX to the buyback-burn reserve
(define-public (deposit-reserve (amount uint))
  (begin
    (asserts! (> amount u0) ERR-ZERO)
    (try! (stx-transfer? amount tx-sender current-contract))
    (var-set stx-reserve (+ (var-get stx-reserve) amount))
    (var-set stx-reserved-total (+ (var-get stx-reserved-total) amount))
    (print {event: "burner-reserve", from: tx-sender, amount: amount})
    (ok (var-get stx-reserve))))

(define-public (flush)
  (let ((h (hamr-balance)) (s (- (stx-balance) (var-get stx-reserve))) (w (contract-call? .hamr-admin get-fee-wallet)))
    (asserts! (or (> h u0) (> s u0)) ERR-NOTHING)
    (if (> h u0) (try! (as-contract? ((with-ft .hamr-token "hamr" h)) (try! (contract-call? .hamr-token transfer h tx-sender w none)))) true)
    (if (> s u0) (try! (as-contract? ((with-stx s)) (try! (stx-transfer? s tx-sender w)))) true)
    (var-set fee-wallet-hamr (+ (var-get fee-wallet-hamr) h))
    (var-set fee-wallet-stx (+ (var-get fee-wallet-stx) s))
    (print {event: "burner-flush", hamr: h, stx: s, to: w})
    (ok {hamr: h, stx: s})))

;; Buyback-burn, public two-step (guardian veto):
;;  1. owner: propose-buyback {stx-amount <= 10% of the reserve, price limit, HAMR amount, the exact sell-order ids}.
;;     It prints an event and waits BUYBACK-DELAY burn blocks; everyone can check the named orders and the price.
;;  2. guardian or owner: cancel-buyback at any time before it runs (veto).
;;  3. anyone after eta: execute-buyback takes exactly those orders at <= the price limit and burns every HAMR received
;;     in the same tx (the STX allowance caps the spend at stx-amount). One proposal at a time.
(define-constant BUYBACK-DELAY u144) ;; @CFG burn blocks (~1 day on mainnet)
(define-constant BUYBACK-MAX-BPS u1000) ;; at most 10% of the reserve per buyback
(define-constant ERR-PENDING (err u1005))
(define-constant ERR-EARLY (err u1006))
(define-constant ERR-NONE (err u1007))
(define-data-var pending-buyback (optional {stx-amount: uint, price: uint, amount: uint, take: (list 8 uint), eta: uint}) none)
(define-private (is-guardian) (let ((g (get guardian (contract-call? .hamr-admin get-admin)))) (and (is-eq tx-sender g) (is-eq contract-caller g))))
(define-read-only (buyback-max) (/ (* (var-get stx-reserve) BUYBACK-MAX-BPS) u10000))
(define-public (propose-buyback (stx-amount uint) (price uint) (amount uint) (take (list 8 uint)))
  (let ((eta (+ burn-block-height BUYBACK-DELAY)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> stx-amount u0) ERR-ZERO)
    (asserts! (<= stx-amount (buyback-max)) ERR-RESERVE)
    (asserts! (is-none (var-get pending-buyback)) ERR-PENDING)
    (var-set pending-buyback (some {stx-amount: stx-amount, price: price, amount: amount, take: take, eta: eta}))
    (print {event: "buyback-proposed", stx: stx-amount, price: price, amount: amount, take: take, eta: eta})
    (ok eta)))
(define-public (cancel-buyback)
  (begin
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (var-get pending-buyback)) ERR-NONE)
    (var-set pending-buyback none)
    (print {event: "buyback-cancelled", by: tx-sender})
    (ok true)))
(define-public (execute-buyback)
  (let ((pb (unwrap! (var-get pending-buyback) ERR-NONE)) (stx-amount (get stx-amount pb)))
    (asserts! (>= burn-block-height (get eta pb)) ERR-EARLY)
    (var-set pending-buyback none)
    (asserts! (<= stx-amount (var-get stx-reserve)) ERR-RESERVE)
    (let ((h0 (hamr-balance)) (s0 (stx-balance))
          (r (try! (as-contract? ((with-stx stx-amount)) (try! (contract-call? .hamr-orderbook buy .hamr-token true (get price pb) (get amount pb) (get take pb) false)))))
          (got (- (hamr-balance) h0))
          (spent (- s0 (stx-balance))))
      (var-set stx-reserve (- (var-get stx-reserve) spent))
      (if (> got u0) (try! (as-contract? ((with-ft .hamr-token "hamr" got)) (try! (contract-call? .hamr-token burn got)))) true)
      (var-set stx-spent (+ (var-get stx-spent) spent))
      (var-set burned-buyback (+ (var-get burned-buyback) got))
      (print {event: "buyback-burn", stx: spent, burned: got, fills: (get fills r)})
      (ok {stx: spent, burned: got}))))
(define-read-only (get-pending-buyback) (var-get pending-buyback))

(define-read-only (get-fee-wallet) (contract-call? .hamr-admin get-fee-wallet))
(define-read-only (get-stats)
  {stx-reserve: (var-get stx-reserve), burned-buyback: (var-get burned-buyback), stx-reserved-total: (var-get stx-reserved-total),
   stx-spent: (var-get stx-spent), fee-wallet-hamr: (var-get fee-wallet-hamr), fee-wallet-stx: (var-get fee-wallet-stx),
   pending-flush-hamr: (hamr-balance), pending-flush-stx: (- (stx-balance) (var-get stx-reserve)), fee-wallet: (get-fee-wallet), owner: (contract-call? .hamr-admin get-owner)})
