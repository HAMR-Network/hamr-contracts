;; Thunder Hammer burn router, v4 (hamr8-burner), testnet, 2026-12-12.
;; In v4 the payer burns HAMR directly (hamr8-hammer: upgrades / new hammers / skins / forging 50% burn by the payer,
;; 50% straight to the dev wallet read from here; 5% resale fee 100% burned by the buyer). This contract keeps:
;;  - the dev wallet address every v4 contract pays its dev part to (get-dev-wallet);
;;  - the STX buyback-burn reserve: STX can't be ft-burned, so the burn half of STX payments (STX upgrades, 5% STX resale
;;    fee) is deposited here (deposit-reserve, the payer signs) and can ONLY be spent buying HAMR on hamr8-market and
;;    burning all of it in the same tx (buyback-burn, deployer). Nobody can withdraw the reserve.
;;  - flush: anything else that lands here (not reserve) is forwarded 100% to the dev wallet (anyone may call).
;; Holds no user assets, mints nothing.

(define-constant OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u1000))
(define-constant ERR-BALANCE (err u1001))
(define-constant ERR-ZERO (err u1002))
(define-constant ERR-RESERVE (err u1003))
(define-constant ERR-NOTHING (err u1004))

(define-data-var dev-wallet principal tx-sender)
(define-data-var stx-reserve uint u0)
(define-data-var burned-buyback uint u0)
(define-data-var stx-reserved-total uint u0)
(define-data-var stx-spent uint u0)
(define-data-var dev-hamr uint u0)
(define-data-var dev-stx uint u0)

(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
(define-read-only (hamr-balance) (unwrap-panic (contract-call? .hamr8-token get-balance current-contract)))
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
  (let ((h (hamr-balance)) (s (- (stx-balance) (var-get stx-reserve))) (w (var-get dev-wallet)))
    (asserts! (or (> h u0) (> s u0)) ERR-NOTHING)
    (if (> h u0) (try! (as-contract? ((with-ft .hamr8-token "hamr" h)) (try! (contract-call? .hamr8-token transfer h tx-sender w none)))) true)
    (if (> s u0) (try! (as-contract? ((with-stx s)) (try! (stx-transfer? s tx-sender w)))) true)
    (var-set dev-hamr (+ (var-get dev-hamr) h))
    (var-set dev-stx (+ (var-get dev-stx) s))
    (print {event: "burner-flush", hamr: h, stx: s, to: w})
    (ok {hamr: h, stx: s})))

;; owner: spend reserve STX buying HAMR on hamr8-market, burn all of it in the same tx (min-out guards the price)
(define-public (buyback-burn (stx-amount uint) (min-out uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> stx-amount u0) ERR-ZERO)
    (asserts! (<= stx-amount (var-get stx-reserve)) ERR-RESERVE)
    (var-set stx-reserve (- (var-get stx-reserve) stx-amount))
    (let ((h0 (hamr-balance))
          (r (try! (as-contract? ((with-stx stx-amount)) (try! (contract-call? .hamr8-market swap-stx-for-hamr stx-amount min-out)))))
          (got (- (hamr-balance) h0)))
      (if (> got u0) (try! (as-contract? ((with-ft .hamr8-token "hamr" got)) (try! (contract-call? .hamr8-token burn got)))) true)
      (var-set stx-spent (+ (var-get stx-spent) stx-amount))
      (var-set burned-buyback (+ (var-get burned-buyback) got))
      (print {event: "buyback-burn", stx: stx-amount, burned: got, fee: (get fee r)})
      (ok {stx: stx-amount, burned: got}))))

(define-read-only (get-dev-wallet) (var-get dev-wallet))
(define-public (set-dev-wallet (w principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "burner-dev-wallet", wallet: w})
    (ok (var-set dev-wallet w))))
(define-read-only (get-stats)
  {stx-reserve: (var-get stx-reserve), burned-buyback: (var-get burned-buyback), stx-reserved-total: (var-get stx-reserved-total),
   stx-spent: (var-get stx-spent), dev-hamr: (var-get dev-hamr), dev-stx: (var-get dev-stx),
   pending-flush-hamr: (hamr-balance), pending-flush-stx: (- (stx-balance) (var-get stx-reserve)), dev-wallet: (var-get dev-wallet), owner: OWNER})
