;; Thunder Hammer multi-asset withdraw (hamr-withdraw-multi): send your own STX, sBTC or USDCx to another Stacks
;; address. Fixed fee 1% with a per-asset minimum (0.01 STX / 10 sats sBTC / 0.01 USDCx) paid to the fee wallet
;; (hamr-admin). The asset list and fees are constants: there is no owner function at all.
;; The recipient must be a standard (non-contract) address of this network and not the sender. No pause, no custody.
;; Anyone holding their own key can still transfer these assets directly (no fee).

(use-trait ft 'SP3FBR2AGK5H9QBDH3EEN6DF8EK8JY7RX8QJ5SVTE.sip-010-trait-ft-standard.sip-010-trait)

(define-constant SBTC 'SM3VDXK3WZZSA84XXFKAFAF15NNZX32CTSG82JFQ4.sbtc-token) ;; @CFG
(define-constant USDCX 'SP120SBRBQJ00MCWS7TM5R8WJNTTKD5K0HFRC2CNE.usdcx) ;; @CFG
(define-constant FEE-BPS u100) ;; 1%, fixed
(define-constant STX-KEY current-contract)
(define-constant ERR-NOT-AUTHORIZED (err u610))
(define-constant ERR-BAD-PARAM (err u611))
(define-constant ERR-TOO-SMALL (err u612))
(define-constant ERR-SELF (err u613))
(define-constant ERR-NOT-WHITELISTED (err u614))
(define-constant ERR-FEE-CHANGED (err u615))
(define-constant ERR-BAD-RECIPIENT (err u616))

;; key = token contract or STX-KEY; presence = whitelisted
(define-map assets principal {symbol: (string-ascii 12), min-fee: uint, total-fees: uint, total-withdrawn: uint})
(map-set assets STX-KEY {symbol: "STX", min-fee: u10000, total-fees: u0, total-withdrawn: u0}) ;; min 0.01 STX
(map-set assets SBTC {symbol: "sBTC", min-fee: u10, total-fees: u0, total-withdrawn: u0})      ;; min 10 sats
(map-set assets USDCX {symbol: "USDCx", min-fee: u10000, total-fees: u0, total-withdrawn: u0}) ;; min 0.01 USDCx

(define-read-only (get-stx-key) STX-KEY)
(define-read-only (get-asset (key principal)) (map-get? assets key))
(define-read-only (get-config) {fee-bps: FEE-BPS, fee-wallet: (contract-call? .hamr-admin get-fee-wallet), sbtc: SBTC, usdcx: USDCX})
;; recipient must be a standard (non-contract) address of THIS network (SP/SM on mainnet, ST/SN on the test network)
(define-read-only (valid-recipient (to principal))
  (match (principal-destruct? to) d (is-none (get name d)) e false))
(define-read-only (fee-for (key principal) (amount uint))
  (let ((pct (/ (* amount FEE-BPS) u10000)) (mn (default-to u0 (get min-fee (map-get? assets key)))))
    (if (> pct mn) pct mn)))
(define-read-only (quote (key principal) (amount uint))
  (let ((f (fee-for key amount)))
    {amount: amount, fee: f, receive: (if (> amount f) (- amount f) u0)}))

(define-private (book (key principal) (f uint) (net uint))
  (match (map-get? assets key) a
    (map-set assets key (merge a {total-fees: (+ (get total-fees a) f), total-withdrawn: (+ (get total-withdrawn a) net)}))
    false))

(define-public (withdraw-stx (amount uint) (to principal) (max-fee uint))
  (let ((f (fee-for STX-KEY amount)) (who tx-sender) (fee-to (contract-call? .hamr-admin get-fee-wallet)))
    (asserts! (> amount f) ERR-TOO-SMALL)
    (asserts! (<= f max-fee) ERR-FEE-CHANGED)
    (asserts! (not (is-eq to who)) ERR-SELF)
    (asserts! (valid-recipient to) ERR-BAD-RECIPIENT)
    (if (> f u0) (try! (stx-transfer? f who fee-to)) true)
    (try! (stx-transfer? (- amount f) who to))
    (book STX-KEY f (- amount f))
    (print {event: "withdraw", asset: "STX", who: who, to: to, amount: amount, fee: f, receive: (- amount f), fee-to: fee-to})
    (ok {fee: f, receive: (- amount f)})))

(define-public (withdraw (token <ft>) (amount uint) (to principal) (max-fee uint))
  (let ((key (contract-of token)) (a (unwrap! (map-get? assets key) ERR-NOT-WHITELISTED))
        (f (fee-for key amount)) (who tx-sender) (fee-to (contract-call? .hamr-admin get-fee-wallet)))
    (asserts! (> amount f) ERR-TOO-SMALL)
    (asserts! (<= f max-fee) ERR-FEE-CHANGED)
    (asserts! (not (is-eq to who)) ERR-SELF)
    (asserts! (valid-recipient to) ERR-BAD-RECIPIENT)
    (if (> f u0) (try! (contract-call? token transfer f who fee-to none)) true)
    (try! (contract-call? token transfer (- amount f) who to none))
    (book key f (- amount f))
    (print {event: "withdraw", asset: (get symbol a), token: key, who: who, to: to, amount: amount, fee: f, receive: (- amount f), fee-to: fee-to})
    (ok {fee: f, receive: (- amount f)})))

