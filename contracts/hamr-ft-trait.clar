;; Minimal SIP-010 subset used by the HAMR multi-pair market and withdraw contracts.
;; Any SIP-010 token (sBTC, USDCx, test-USDT) matches it structurally.
(define-trait sip-010-trait
  (
    (transfer (uint principal principal (optional (buff 34))) (response bool uint))
    (get-balance (principal) (response uint uint))
    (get-decimals () (response uint uint))
  ))
