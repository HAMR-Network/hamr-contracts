;; Withdraw MINE (v2) to any Stacks address with a platform fee paid to the dev wallet.
;; The fee lives here, NOT in the token's transfer, so MINE stays a plain SIP-010 token.
;; Note: anyone holding their own key can still call mine-token-v2 transfer directly (no fee).

(define-constant OWNER tx-sender)
(define-constant MAX-BPS u1000) ;; fee can never exceed 10%
(define-constant ERR-NOT-AUTHORIZED (err u600))
(define-constant ERR-BAD-PARAM (err u601))
(define-constant ERR-TOO-SMALL (err u602))
(define-constant ERR-SELF (err u603))

(define-data-var dev-wallet principal tx-sender)
(define-data-var fee-bps uint u100)          ;; 1%
(define-data-var min-fee uint u10000000)     ;; 0.1 MINE
(define-data-var total-fees uint u0)
(define-data-var total-withdrawn uint u0)

(define-read-only (fee-for (amount uint))
  (let ((pct (/ (* amount (var-get fee-bps)) u10000))
        (f (if (> pct (var-get min-fee)) pct (var-get min-fee))))
    f))

(define-read-only (quote (amount uint))
  (let ((f (fee-for amount)))
    {amount: amount, fee: f, receive: (if (> amount f) (- amount f) u0)}))

(define-public (withdraw (amount uint) (to principal))
  (let ((f (fee-for amount)))
    (asserts! (> amount f) ERR-TOO-SMALL)
    (asserts! (not (is-eq to tx-sender)) ERR-SELF)
    (if (> f u0) (try! (contract-call? .mine-token-v3 transfer f tx-sender (var-get dev-wallet) none)) true)
    (try! (contract-call? .mine-token-v3 transfer (- amount f) tx-sender to none))
    (var-set total-fees (+ (var-get total-fees) f))
    (var-set total-withdrawn (+ (var-get total-withdrawn) (- amount f)))
    (print {event: "withdraw", who: tx-sender, to: to, amount: amount, fee: f, receive: (- amount f), dev: (var-get dev-wallet)})
    (ok {fee: f, receive: (- amount f)})))

(define-read-only (get-config)
  {fee-bps: (var-get fee-bps), min-fee: (var-get min-fee), dev-wallet: (var-get dev-wallet),
   total-fees: (var-get total-fees), total-withdrawn: (var-get total-withdrawn)})

(define-public (set-fee (bps uint) (minimum uint))
  (begin
    (asserts! (is-eq tx-sender OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (and (<= bps MAX-BPS) (<= minimum u1000000000)) ERR-BAD-PARAM)
    (var-set fee-bps bps)
    (var-set min-fee minimum)
    (ok true)))

(define-public (set-dev-wallet (w principal))
  (begin
    (asserts! (is-eq tx-sender OWNER) ERR-NOT-AUTHORIZED)
    (ok (var-set dev-wallet w))))
