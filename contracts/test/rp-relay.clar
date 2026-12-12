;; TEST ONLY (simnet): a relay contract that tries to claim a red packet and revert unless the share is big ("re-roll").
(define-public (claim-or-revert (id uint) (min-amt uint))
  (let ((a (try! (contract-call? .hamr2-redpacket claim id))))
    (asserts! (>= a min-amt) (err u999))
    (ok a)))
;; tries to pull another user's escrow through the owner's identity (phishing) - must have no such path
(define-public (phish-pause) (contract-call? .hamr2-redpacket set-paused true))
