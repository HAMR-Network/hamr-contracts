
(impl-trait 'SP3FBR2AGK5H9QBDH3EEN6DF8EK8JY7RX8QJ5SVTE.sip-010-trait-ft-standard.sip-010-trait)

(define-constant MAX-SUPPLY u2100000000000000) ;; 21,000,000 * 10^8
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CAP (err u101))
(define-constant ERR-ZERO (err u102))

(define-fungible-token mine MAX-SUPPLY)

(define-data-var total-mined uint u0)
(define-data-var total-burned uint u0)
(define-map burned-by principal uint)

;; ---------- SIP-010 ----------
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (begin
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO)
    (try! (ft-transfer? mine amount sender recipient))
    (match memo m (print m) 0x)
    (ok true)))

(define-read-only (get-name) (ok "Chain Miner Coin"))
(define-read-only (get-symbol) (ok "MINE"))
(define-read-only (get-decimals) (ok u8))
(define-read-only (get-balance (who principal)) (ok (ft-get-balance mine who)))
(define-read-only (get-total-supply) (ok (ft-get-supply mine)))
(define-read-only (get-token-uri) (ok none))

(define-public (mint (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq contract-caller .mine-core-v3) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO)
    (asserts! (<= (+ (var-get total-mined) amount) MAX-SUPPLY) ERR-CAP)
    (var-set total-mined (+ (var-get total-mined) amount))
    (ft-mint? mine amount recipient)))

(define-public (burn (amount uint))
  (begin
    (asserts! (> amount u0) ERR-ZERO)
    (try! (ft-burn? mine amount tx-sender))
    (var-set total-burned (+ (var-get total-burned) amount))
    (map-set burned-by tx-sender (+ amount (default-to u0 (map-get? burned-by tx-sender))))
    (print {event: "burn", who: tx-sender, amount: amount})
    (ok true)))

(define-read-only (get-total-mined) (var-get total-mined))
(define-read-only (get-total-burned) (var-get total-burned))
(define-read-only (get-burned-by (who principal)) (default-to u0 (map-get? burned-by who)))
(define-read-only (get-max-supply) MAX-SUPPLY)
(define-read-only (get-supply-info)
  {max-supply: MAX-SUPPLY, mined: (var-get total-mined), burned: (var-get total-burned), circulating: (ft-get-supply mine)})
