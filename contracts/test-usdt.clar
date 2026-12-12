;; TEST-USDT: testnet-only mock stablecoin (6 decimals). NO real value. Anyone can claim from the faucet.
;; On mainnet this contract is NOT used; the market would whitelist a bridged USDT instead.

(define-constant ERR-NOT-AUTHORIZED (err u4))
(define-constant ERR-COOLDOWN (err u700))
(define-constant FAUCET-AMOUNT u1000000000) ;; 1,000 tUSDT per claim
(define-constant FAUCET-COOLDOWN u30)       ;; stacks blocks between claims per address

(define-fungible-token test-usdt)
(define-map last-claim principal uint)

(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (begin
    (asserts! (or (is-eq tx-sender sender) (is-eq contract-caller sender)) ERR-NOT-AUTHORIZED)
    (try! (ft-transfer? test-usdt amount sender recipient))
    (match memo m (print m) 0x)
    (ok true)))

(define-read-only (get-name) (ok "Test USDT (testnet only, no value)"))
(define-read-only (get-symbol) (ok "tUSDT"))
(define-read-only (get-decimals) (ok u6))
(define-read-only (get-balance (who principal)) (ok (ft-get-balance test-usdt who)))
(define-read-only (get-total-supply) (ok (ft-get-supply test-usdt)))
(define-read-only (get-token-uri) (ok none))

(define-read-only (next-claim-at (who principal))
  (match (map-get? last-claim who) h (+ h FAUCET-COOLDOWN) u0))

(define-public (faucet)
  (let ((who tx-sender))
    (asserts! (>= stacks-block-height (next-claim-at who)) ERR-COOLDOWN)
    (map-set last-claim who stacks-block-height)
    (print {event: "faucet", who: who, amount: FAUCET-AMOUNT})
    (ft-mint? test-usdt FAUCET-AMOUNT who)))
