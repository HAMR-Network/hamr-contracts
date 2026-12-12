;; TEST ONLY (simnet): malicious helper used to prove hamr2-* defenses.
(use-trait ft .hamr-ft-trait.sip-010-trait)
;; revert-on-loss raid: aborts the tx unless the roll succeeds
(define-public (steal-or-revert (id uint))
  (let ((r (try! (contract-call? .hamr2-core steal id u10000000000))))
    (asserts! (get success r) (err u999))
    (ok r)))
;; admin phishing: if the owner calls this, it tries to use the owner's tx-sender against owner functions
(define-public (phish-admin)
  (begin
    (try! (contract-call? .hamr2-market set-fee-bps u300))
    (ok true)))
(define-public (phish-pause)
  (contract-call? .hamr2-core set-paused true))
