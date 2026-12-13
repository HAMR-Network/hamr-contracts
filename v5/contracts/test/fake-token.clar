;; simnet-only mock SIP-010 (fake), never deployed to testnet
(define-fungible-token fake)
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (begin (asserts! (or (is-eq tx-sender sender) (is-eq contract-caller sender)) (err u4))
    (try! (ft-transfer? fake amount sender recipient)) (ok true)))
(define-read-only (get-balance (who principal)) (ok (ft-get-balance fake who)))
(define-read-only (get-decimals) (ok u6))
(define-public (mint (amount uint) (to principal)) (ft-mint? fake amount to))
