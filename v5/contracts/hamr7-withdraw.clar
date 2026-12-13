;; hamr7-withdraw (v5, 2026-12-13; was hamr5): hamr2-withdraw redeployed on the v4 token (hamr7-token) and v4 core/hammer/burner; logic unchanged.
;; security release: max-fee guard (owner fee change can't surprise a pending withdrawal), owner checks use contract-caller.
;; No pause here on purpose: this contract only forwards the caller's own tokens; pausing it could never protect funds, only block them.
;; Withdraw HAMR (v2) to any Stacks address with a platform fee paid to the dev wallet.
;; The fee lives here, NOT in the token's transfer, so HAMR stays a plain SIP-010 token.
;; Note: anyone holding their own key can still call hamr-token transfer directly (no fee).

(define-constant OWNER tx-sender)
(define-constant MAX-BPS u1000) ;; fee can never exceed 10%
(define-constant ERR-NOT-AUTHORIZED (err u600))
(define-constant ERR-BAD-PARAM (err u601))
(define-constant ERR-TOO-SMALL (err u602))
(define-constant ERR-SELF (err u603))
(define-constant ERR-FEE-CHANGED (err u604))
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))

(define-data-var dev-wallet principal tx-sender)
(define-data-var fee-bps uint u100)          ;; 1%
(define-data-var min-fee uint u10000000)     ;; 0.1 HAMR
(define-data-var total-fees uint u0)
(define-data-var total-withdrawn uint u0)

(define-read-only (fee-for (amount uint))
  (let ((pct (/ (* amount (var-get fee-bps)) u10000))
        (f (if (> pct (var-get min-fee)) pct (var-get min-fee))))
    f))

(define-read-only (quote (amount uint))
  (let ((f (fee-for amount)))
    {amount: amount, fee: f, receive: (if (> amount f) (- amount f) u0)}))

(define-public (withdraw (amount uint) (to principal) (max-fee uint))
  (let ((f (fee-for amount)))
    (asserts! (> amount f) ERR-TOO-SMALL)
    (asserts! (<= f max-fee) ERR-FEE-CHANGED)
    (asserts! (not (is-eq to tx-sender)) ERR-SELF)
    (if (> f u0) (try! (contract-call? .hamr7-token transfer f tx-sender (var-get dev-wallet) none)) true)
    (try! (contract-call? .hamr7-token transfer (- amount f) tx-sender to none))
    (var-set total-fees (+ (var-get total-fees) f))
    (var-set total-withdrawn (+ (var-get total-withdrawn) (- amount f)))
    (print {event: "withdraw", who: tx-sender, to: to, amount: amount, fee: f, receive: (- amount f), dev: (var-get dev-wallet)})
    (ok {fee: f, receive: (- amount f)})))

(define-read-only (get-config)
  {fee-bps: (var-get fee-bps), min-fee: (var-get min-fee), dev-wallet: (var-get dev-wallet),
   total-fees: (var-get total-fees), total-withdrawn: (var-get total-withdrawn)})

(define-public (set-fee (bps uint) (minimum uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (<= bps MAX-BPS) (<= minimum u1000000000)) ERR-BAD-PARAM)
    (var-set fee-bps bps)
    (var-set min-fee minimum)
    (ok true)))

(define-public (set-dev-wallet (w principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (ok (var-set dev-wallet w))))
