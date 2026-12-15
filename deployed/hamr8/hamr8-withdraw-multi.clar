;; hamr8-withdraw-multi (live set, testnet, 2026-12-15): hamr2-withdraw-multi redeployed next to the live set; logic, fee
;; (1%, cap 10%) and per-asset minimum fees unchanged. Only difference: HAMR (.hamr8-token) is refused as an asset, because
;; HAMR goes through hamr8-withdraw.
;; Withdraw STX or a whitelisted SIP-010 token (sBTC, USDCx, test-USDT) to another Stacks address.
;; A percentage fee (default 1%, cap 10%) goes to the dev wallet, with a per-asset minimum fee. No pause, no custody.
;; Note: anyone holding their own key can still transfer these assets directly (no fee).
(use-trait ft .hamr-ft-trait.sip-010-trait)

(define-constant OWNER tx-sender)
(define-constant STX-KEY current-contract)
(define-constant MAX-BPS u1000)
(define-constant ERR-NOT-AUTHORIZED (err u610))
(define-constant ERR-BAD-PARAM (err u611))
(define-constant ERR-TOO-SMALL (err u612))
(define-constant ERR-SELF (err u613))
(define-constant ERR-NOT-WHITELISTED (err u614))
(define-constant ERR-FEE-CHANGED (err u615))
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))

(define-data-var dev-wallet principal tx-sender)
(define-data-var fee-bps uint u100) ;; 1%
;; key = token contract or STX-KEY; presence = whitelisted
(define-map assets principal {symbol: (string-ascii 12), min-fee: uint, total-fees: uint, total-withdrawn: uint})
(map-set assets STX-KEY {symbol: "STX", min-fee: u10000, total-fees: u0, total-withdrawn: u0}) ;; min 0.01 STX

(define-read-only (get-stx-key) STX-KEY)
(define-read-only (get-asset (key principal)) (map-get? assets key))
(define-read-only (get-config) {fee-bps: (var-get fee-bps), dev-wallet: (var-get dev-wallet), owner: OWNER})
(define-read-only (fee-for (key principal) (amount uint))
  (let ((pct (/ (* amount (var-get fee-bps)) u10000)) (mn (default-to u0 (get min-fee (map-get? assets key)))))
    (if (> pct mn) pct mn)))
(define-read-only (quote (key principal) (amount uint))
  (let ((f (fee-for key amount)))
    {amount: amount, fee: f, receive: (if (> amount f) (- amount f) u0)}))

(define-private (book (key principal) (f uint) (net uint))
  (match (map-get? assets key) a
    (map-set assets key (merge a {total-fees: (+ (get total-fees a) f), total-withdrawn: (+ (get total-withdrawn a) net)}))
    false))

(define-public (withdraw-stx (amount uint) (to principal) (max-fee uint))
  (let ((f (fee-for STX-KEY amount)) (who tx-sender) (dev (var-get dev-wallet)))
    (asserts! (> amount f) ERR-TOO-SMALL)
    (asserts! (<= f max-fee) ERR-FEE-CHANGED)
    (asserts! (not (is-eq to who)) ERR-SELF)
    (if (> f u0) (try! (stx-transfer? f who dev)) true)
    (try! (stx-transfer? (- amount f) who to))
    (book STX-KEY f (- amount f))
    (print {event: "withdraw", asset: "STX", who: who, to: to, amount: amount, fee: f, receive: (- amount f), dev: dev})
    (ok {fee: f, receive: (- amount f)})))

(define-public (withdraw (token <ft>) (amount uint) (to principal) (max-fee uint))
  (let ((key (contract-of token)) (a (unwrap! (map-get? assets key) ERR-NOT-WHITELISTED))
        (f (fee-for key amount)) (who tx-sender) (dev (var-get dev-wallet)))
    (asserts! (> amount f) ERR-TOO-SMALL)
    (asserts! (<= f max-fee) ERR-FEE-CHANGED)
    (asserts! (not (is-eq to who)) ERR-SELF)
    (if (> f u0) (try! (contract-call? token transfer f who dev none)) true)
    (try! (contract-call? token transfer (- amount f) who to none))
    (book key f (- amount f))
    (print {event: "withdraw", asset: (get symbol a), token: key, who: who, to: to, amount: amount, fee: f, receive: (- amount f), dev: dev})
    (ok {fee: f, receive: (- amount f)})))

;; ---------- owner ----------
(define-public (add-asset (token <ft>) (symbol (string-ascii 12)) (min-fee uint))
  (let ((key (contract-of token)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq key .hamr8-token)) ERR-BAD-PARAM) ;; HAMR goes through hamr8-withdraw
    (asserts! (<= min-fee u100000000) ERR-BAD-PARAM)
    (ok (map-set assets key {symbol: symbol, min-fee: min-fee, total-fees: (default-to u0 (get total-fees (map-get? assets key))), total-withdrawn: (default-to u0 (get total-withdrawn (map-get? assets key)))}))))

(define-public (remove-asset (key principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq key STX-KEY)) ERR-BAD-PARAM)
    (ok (map-delete assets key))))

(define-public (set-fee-bps (bps uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (<= bps MAX-BPS) ERR-BAD-PARAM)
    (ok (var-set fee-bps bps))))

(define-public (set-dev-wallet (w principal))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (ok (var-set dev-wallet w))))
