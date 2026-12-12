;; Thunder Hammer shop with burn (hamr3-shop), 2026-12-11.
;; Thin wrapper over hamr2-hammer: the player signs one tx, hamr2-hammer does the upgrade / skin / resale exactly as
;; before (level, skins and the hammer NFT stay in hamr2-hammer, which hamr2-core reads), and the payment that
;; hamr2-hammer sends to its dev wallet (= hamr3-burner) is measured and split here in the same tx:
;;   upgrade (HAMR)        : 50% burned (hamr2-token.burn)          50% dev
;;   upgrade (STX) / skins : 50% to the STX buyback-burn reserve      50% dev
;;   resale 5% fee, HAMR   : 100% burned
;;   resale 5% fee, STX    : 100% to the STX buyback-burn reserve
;; The shop never holds assets and has no admin function that moves anything. Pause only stops new purchases through
;; the shop; cancelling a hammer listing (hamr2-hammer.cancel-listing) and switching skins never depend on it.

(define-constant OWNER tx-sender)
(define-constant BURNER .hamr3-burner)
(define-constant ERR-NOT-AUTHORIZED (err u1100))
(define-constant ERR-PAUSED (err u1101))
(define-constant ERR-NOT-ROUTED (err u1102))
(define-constant ERR-NO-PAYMENT (err u1103))

(define-data-var paused bool false)
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
(define-private (hbal) (unwrap-panic (contract-call? .hamr2-token get-balance BURNER)))
(define-private (sbal) (stx-get-balance BURNER))
(define-read-only (is-routed) (is-eq (contract-call? .hamr2-hammer get-dev-wallet) BURNER))
(define-private (ready)
  (begin
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (is-routed) ERR-NOT-ROUTED)
    (ok true)))
(define-private (half-up (x uint)) (- x (/ x u2)))

(define-public (upgrade-with-hamr (max-price uint))
  (let ((ok0 (try! (ready)))
        (b0 (hbal))
        (lvl (try! (contract-call? .hamr2-hammer upgrade-with-mine max-price)))
        (paid (- (hbal) b0))
        (burn (half-up paid)))
    (asserts! (> paid u0) ERR-NO-PAYMENT)
    (try! (contract-call? .hamr3-burner settle-hamr burn (- paid burn)))
    (print {event: "shop-upgrade", who: tx-sender, level: lvl, asset: "HAMR", paid: paid, burned: burn, dev: (- paid burn)})
    (ok {level: lvl, paid: paid, burned: burn, dev: (- paid burn)})))

(define-public (upgrade-with-stx (max-price uint))
  (let ((ok0 (try! (ready)))
        (b0 (sbal))
        (lvl (try! (contract-call? .hamr2-hammer upgrade-with-stx max-price)))
        (paid (- (sbal) b0))
        (res (half-up paid)))
    (asserts! (> paid u0) ERR-NO-PAYMENT)
    (try! (contract-call? .hamr3-burner settle-stx res (- paid res)))
    (print {event: "shop-upgrade", who: tx-sender, level: lvl, asset: "STX", paid: paid, buyback: res, dev: (- paid res)})
    (ok {level: lvl, paid: paid, buyback: res, dev: (- paid res)})))

(define-public (buy-skin (skin uint) (max-price uint))
  (let ((ok0 (try! (ready)))
        (b0 (sbal))
        (s (try! (contract-call? .hamr2-hammer buy-skin skin max-price)))
        (paid (- (sbal) b0))
        (res (half-up paid)))
    (asserts! (> paid u0) ERR-NO-PAYMENT)
    (try! (contract-call? .hamr3-burner settle-stx res (- paid res)))
    (print {event: "shop-skin", who: tx-sender, skin: s, paid: paid, buyback: res, dev: (- paid res)})
    (ok {skin: s, paid: paid, buyback: res, dev: (- paid res)})))

;; listing / cancelling stay on hamr2-hammer (list-hammer, cancel-listing); buying goes through here
(define-public (buy-hammer (id uint) (expect-price uint) (expect-stx bool))
  (let ((ok0 (try! (ready)))
        (h0 (hbal))
        (s0 (sbal))
        (r (try! (contract-call? .hamr2-hammer buy-hammer id expect-price expect-stx)))
        (fee-h (- (hbal) h0))
        (fee-s (- (sbal) s0)))
    (if (> fee-h u0) (try! (contract-call? .hamr3-burner settle-hamr fee-h u0)) {burned: u0, dev: u0})
    (if (> fee-s u0) (try! (contract-call? .hamr3-burner settle-stx fee-s u0)) {reserved: u0, dev: u0})
    (print {event: "shop-hammer-sale", id: id, buyer: tx-sender, price: expect-price, in-stx: expect-stx, fee: (get fee r), burned: fee-h, buyback: fee-s})
    (ok {fee: (get fee r), to-seller: (get to-seller r), burned: fee-h, buyback: fee-s})))

(define-read-only (is-paused) (var-get paused))
(define-public (set-paused (on bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "shop-paused", on: on})
    (ok (var-set paused on))))
(define-read-only (get-config)
  {paused: (var-get paused), routed: (is-routed), burner: BURNER,
   upgrade-burn-bps: u5000, skin-burn-bps: u5000, resale-fee-bps: (contract-call? .hamr2-hammer get-trade-fee-bps), resale-fee-burn-bps: u10000})
