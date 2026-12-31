;; Thunder Hammer HAMR withdraw (hamr-withdraw): send your own HAMR to another Stacks address with a fixed fee
;; (1%, at least 0.1 HAMR) paid to the fee wallet (hamr-admin). The fee is a constant: nobody can change it.
;; The recipient must be a standard (non-contract) address of this network and not the sender.
;; No pause on purpose: this contract only forwards the caller's own tokens. HAMR stays a plain SIP-010 token, so
;; anyone holding their own key can still call hamr-token transfer directly (no fee).

(define-constant FEE-BPS u100)      ;; 1%, fixed
(define-constant MIN-FEE u10000000) ;; 0.1 HAMR, fixed
(define-constant ERR-NOT-AUTHORIZED (err u600))
(define-constant ERR-BAD-PARAM (err u601))
(define-constant ERR-TOO-SMALL (err u602))
(define-constant ERR-SELF (err u603))
(define-constant ERR-FEE-CHANGED (err u604))
(define-constant ERR-BAD-RECIPIENT (err u605))

(define-data-var total-fees uint u0)
(define-data-var total-withdrawn uint u0)

(define-read-only (fee-for (amount uint))
  (let ((pct (/ (* amount FEE-BPS) u10000))
        (f (if (> pct MIN-FEE) pct MIN-FEE)))
    f))

(define-read-only (quote (amount uint))
  (let ((f (fee-for amount)))
    {amount: amount, fee: f, receive: (if (> amount f) (- amount f) u0)}))

;; recipient must be a standard (non-contract) address of THIS network (SP/SM on mainnet, ST/SN on the test network)
(define-read-only (valid-recipient (to principal))
  (match (principal-destruct? to) d (is-none (get name d)) e false))

(define-public (withdraw (amount uint) (to principal) (max-fee uint))
  (let ((f (fee-for amount)) (fee-to (contract-call? .hamr-admin get-fee-wallet)))
    (asserts! (> amount f) ERR-TOO-SMALL)
    (asserts! (<= f max-fee) ERR-FEE-CHANGED)
    (asserts! (not (is-eq to tx-sender)) ERR-SELF)
    (asserts! (valid-recipient to) ERR-BAD-RECIPIENT)
    (if (> f u0) (try! (contract-call? .hamr-token transfer f tx-sender fee-to none)) true)
    (try! (contract-call? .hamr-token transfer (- amount f) tx-sender to none))
    (var-set total-fees (+ (var-get total-fees) f))
    (var-set total-withdrawn (+ (var-get total-withdrawn) (- amount f)))
    (print {event: "withdraw", who: tx-sender, to: to, amount: amount, fee: f, receive: (- amount f), fee-to: fee-to})
    (ok {fee: f, receive: (- amount f)})))

(define-read-only (get-config)
  {fee-bps: FEE-BPS, min-fee: MIN-FEE, fee-wallet: (contract-call? .hamr-admin get-fee-wallet),
   total-fees: (var-get total-fees), total-withdrawn: (var-get total-withdrawn)})

