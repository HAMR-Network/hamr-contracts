;; Thunder Hammer burn router (hamr3-burner), 2026-12-11.
;; Set as hamr2-hammer's dev-wallet, so every hammer payment (upgrades, skins, 5% resale fee) and the dev third of
;; raid/shield fees land here. hamr2-core / hamr2-hammer are NOT redeployed: mining state and player assets stay as they are.
;;  - Payments that go through hamr3-shop are settled at once in the same tx (hamr3-shop measures exactly what arrived):
;;      HAMR part to burn -> burned here with hamr2-token.burn (counted in total-burned)
;;      STX part to burn  -> STX can't be ft-burned; it is kept in a buyback reserve that can only be spent buying HAMR
;;                           on hamr3-market and burning it (buyback-burn)
;;      dev part          -> forwarded to the dev wallet
;;  - Anything else that arrives (raid/shield dev third, old clients calling hamr2-hammer directly) is NOT burned:
;;    flush (anyone may call) forwards it 100% to the dev wallet, so the raid/shield 1/3 split is unchanged.
;; This contract holds no user assets. The owner can only change the dev wallet and run the buyback; nobody can withdraw
;; the buyback reserve except by burning it. No minting.

(define-constant OWNER tx-sender)
(define-constant SHOP .hamr3-shop)
(define-constant ERR-NOT-AUTHORIZED (err u1000))
(define-constant ERR-BALANCE (err u1001))
(define-constant ERR-ZERO (err u1002))
(define-constant ERR-RESERVE (err u1003))
(define-constant ERR-NOTHING (err u1004))

(define-data-var dev-wallet principal tx-sender)
(define-data-var stx-reserve uint u0)         ;; STX waiting for buyback-and-burn
(define-data-var burned-direct uint u0)       ;; HAMR burned from shop HAMR payments
(define-data-var burned-buyback uint u0)      ;; HAMR bought with reserve STX and burned
(define-data-var stx-reserved-total uint u0)  ;; STX ever put into the reserve
(define-data-var stx-spent uint u0)           ;; STX ever spent on buybacks
(define-data-var dev-hamr uint u0)            ;; HAMR forwarded to dev (shop dev half + flushes)
(define-data-var dev-stx uint u0)             ;; STX forwarded to dev

(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
(define-read-only (hamr-balance) (unwrap-panic (contract-call? .hamr2-token get-balance current-contract)))
(define-read-only (stx-balance) (stx-get-balance current-contract))

(define-private (burn-own (amt uint))
  (begin
    (if (> amt u0)
      (try! (as-contract? ((with-ft .hamr2-token "hamr" amt)) (try! (contract-call? .hamr2-token burn amt))))
      true)
    (ok true)))

(define-private (send-hamr (amt uint) (to principal))
  (begin
    (if (> amt u0)
      (try! (as-contract? ((with-ft .hamr2-token "hamr" amt)) (try! (contract-call? .hamr2-token transfer amt tx-sender to none))))
      true)
    (ok true)))

(define-private (send-stx (amt uint) (to principal))
  (begin
    (if (> amt u0) (try! (as-contract? ((with-stx amt)) (try! (stx-transfer? amt tx-sender to)))) true)
    (ok true)))

;; ---------- called by hamr3-shop only, in the same tx the payment arrived ----------
(define-public (settle-hamr (burn uint) (dev uint))
  (begin
    (asserts! (is-eq contract-caller SHOP) ERR-NOT-AUTHORIZED)
    (asserts! (> (+ burn dev) u0) ERR-ZERO)
    (asserts! (>= (hamr-balance) (+ burn dev)) ERR-BALANCE)
    (try! (burn-own burn))
    (try! (send-hamr dev (var-get dev-wallet)))
    (var-set burned-direct (+ (var-get burned-direct) burn))
    (var-set dev-hamr (+ (var-get dev-hamr) dev))
    (print {event: "burner-settle", asset: "HAMR", burned: burn, dev: dev})
    (ok {burned: burn, dev: dev})))

(define-public (settle-stx (reserve uint) (dev uint))
  (let ((free (- (stx-balance) (var-get stx-reserve))))
    (asserts! (is-eq contract-caller SHOP) ERR-NOT-AUTHORIZED)
    (asserts! (> (+ reserve dev) u0) ERR-ZERO)
    (asserts! (>= free (+ reserve dev)) ERR-BALANCE)
    (var-set stx-reserve (+ (var-get stx-reserve) reserve))
    (var-set stx-reserved-total (+ (var-get stx-reserved-total) reserve))
    (try! (send-stx dev (var-get dev-wallet)))
    (var-set dev-stx (+ (var-get dev-stx) dev))
    (print {event: "burner-settle", asset: "STX", reserved: reserve, dev: dev})
    (ok {reserved: reserve, dev: dev})))

;; ---------- anyone: forward unattributed income (raid/shield dev third, direct hamr2-hammer payments) to the dev wallet ----------
(define-public (flush)
  (let ((h (hamr-balance))
        (s (- (stx-balance) (var-get stx-reserve))))
    (asserts! (or (> h u0) (> s u0)) ERR-NOTHING)
    (try! (send-hamr h (var-get dev-wallet)))
    (try! (send-stx s (var-get dev-wallet)))
    (var-set dev-hamr (+ (var-get dev-hamr) h))
    (var-set dev-stx (+ (var-get dev-stx) s))
    (print {event: "burner-flush", hamr: h, stx: s, to: (var-get dev-wallet)})
    (ok {hamr: h, stx: s})))

;; ---------- owner: spend reserve STX buying HAMR on hamr3-market, then burn all of it ----------
;; min-out protects against a bad price; the STX can go nowhere else. Bought HAMR is burned in the same tx.
(define-public (buyback-burn (stx-amount uint) (min-out uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> stx-amount u0) ERR-ZERO)
    (asserts! (<= stx-amount (var-get stx-reserve)) ERR-RESERVE)
    (var-set stx-reserve (- (var-get stx-reserve) stx-amount))
    (let ((h0 (hamr-balance))
          (r (try! (as-contract? ((with-stx stx-amount))
                (try! (contract-call? .hamr3-market swap-stx-for-hamr stx-amount min-out)))))
          (got (- (hamr-balance) h0)))
      (try! (burn-own got))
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
  {stx-reserve: (var-get stx-reserve),
   burned-direct: (var-get burned-direct),
   burned-buyback: (var-get burned-buyback),
   stx-reserved-total: (var-get stx-reserved-total),
   stx-spent: (var-get stx-spent),
   dev-hamr: (var-get dev-hamr),
   dev-stx: (var-get dev-stx),
   pending-flush-hamr: (hamr-balance),
   pending-flush-stx: (- (stx-balance) (var-get stx-reserve)),
   dev-wallet: (var-get dev-wallet),
   owner: OWNER})
