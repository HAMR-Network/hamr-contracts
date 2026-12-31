;; Thunder Hammer (HAMR) token (hamr-token). SIP-010, 8 decimals, hard cap 21,000,000 HAMR.
;; The ONLY way new HAMR appears: mint, callable only by .hamr-claim (players claiming mined HAMR with a signed voucher,
;; bounded by the fixed emission curve there: 50 HAMR per 60 s slot, halving every 210,000 slots), and
;; total-mined can never exceed 21,000,000.
;; The mainnet set starts from zero: there is no premine, LEGACY-MINED = 0 and AIRDROP-CAP = 0, so the airdrop function
;; can never mint anything (every call fails) and it is sealed right after deploy. No owner mint exists.
;; transfer and burn act on tx-sender only; nobody can move, freeze or burn anyone else's HAMR.

(impl-trait 'SP3FBR2AGK5H9QBDH3EEN6DF8EK8JY7RX8QJ5SVTE.sip-010-trait-ft-standard.sip-010-trait)

(define-constant MAX-SUPPLY u2100000000000000)      ;; 21,000,000 HAMR * 10^8
;; no snapshot on mainnet: all four are 0
(define-constant SNAPSHOT-BLOCK u0) ;; @CFG
(define-constant LEGACY-MINED u0) ;; @CFG
(define-constant LEGACY-BURNED u0) ;; @CFG
(define-constant AIRDROP-CAP u0) ;; @CFG
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CAP (err u101))
(define-constant ERR-ZERO (err u102))
(define-constant ERR-SEALED (err u103))

(define-fungible-token hamr MAX-SUPPLY)

(define-data-var total-mined uint LEGACY-MINED)      ;; includes the old chain's output, so halving continues
(define-data-var new-mined uint u0)                  ;; minted by hamr-claim only
(define-data-var total-burned uint u0)               ;; burned on this token
(define-data-var airdropped uint u0)
(define-data-var airdrop-count uint u0)
(define-data-var sealed bool false)
(define-map burned-by principal uint)
(define-map drop-of principal uint)

;; ---------- SIP-010 ----------
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (begin
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO)
    (try! (ft-transfer? hamr amount sender recipient))
    (match memo m (print m) 0x)
    (ok true)))

(define-read-only (get-name) (ok "Thunder Hammer"))
(define-read-only (get-symbol) (ok "HAMR"))
(define-read-only (get-decimals) (ok u8))
(define-read-only (get-balance (who principal)) (ok (ft-get-balance hamr who)))
(define-read-only (get-total-supply) (ok (ft-get-supply hamr)))
(define-read-only (get-token-uri) (ok (some u"https://hamr.pages.dev/hamr-token.json")))

(define-public (mint (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq contract-caller .hamr-claim) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO)
    (asserts! (<= (+ (var-get total-mined) amount) MAX-SUPPLY) ERR-CAP)
    (var-set total-mined (+ (var-get total-mined) amount))
    (var-set new-mined (+ (var-get new-mined) amount))
    (ft-mint? hamr amount recipient)))

(define-public (burn (amount uint))
  (begin
    (asserts! (> amount u0) ERR-ZERO)
    (try! (ft-burn? hamr amount tx-sender))
    (var-set total-burned (+ (var-get total-burned) amount))
    (map-set burned-by tx-sender (+ amount (default-to u0 (map-get? burned-by tx-sender))))
    (print {event: "burn", who: tx-sender, amount: amount})
    (ok true)))

;; ---------- one-time snapshot airdrop (deployer only, before seal) ----------
(define-private (drop-one (d {to: principal, amount: uint}) (acc (response uint uint)))
  (match acc n
    (let ((to (get to d)) (amt (get amount d)))
      (asserts! (> amt u0) ERR-ZERO)
      (asserts! (<= (+ (var-get airdropped) amt) AIRDROP-CAP) ERR-CAP)
      (asserts! (map-insert drop-of to amt) ERR-NOT-AUTHORIZED) ;; each address once
      (try! (ft-mint? hamr amt to))
      (var-set airdropped (+ (var-get airdropped) amt))
      (var-set airdrop-count (+ (var-get airdrop-count) u1))
      (print {event: "airdrop", to: to, amount: amt})
      (ok (+ n amt)))
    e (err e)))
(define-public (airdrop (drops (list 50 {to: principal, amount: uint})))
  (begin
    (asserts! (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get sealed)) ERR-SEALED)
    (fold drop-one drops (ok u0))))
;; ends the airdrop forever (anyone may call once the full snapshot total is out; the deployer may call any time)
(define-public (seal-airdrop)
  (begin
    (asserts! (or (is-eq (var-get airdropped) AIRDROP-CAP) (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner)))) ERR-NOT-AUTHORIZED)
    (var-set sealed true)
    (print {event: "airdrop-sealed", total: (var-get airdropped), count: (var-get airdrop-count)})
    (ok (var-get airdropped))))

(define-read-only (get-total-mined) (var-get total-mined))
(define-read-only (get-total-burned) (var-get total-burned))
(define-read-only (get-burned-by (who principal)) (default-to u0 (map-get? burned-by who)))
(define-read-only (get-max-supply) MAX-SUPPLY)
(define-read-only (get-drop (who principal)) (map-get? drop-of who))
(define-read-only (get-airdrop-info)
  {snapshot-block: SNAPSHOT-BLOCK, cap: AIRDROP-CAP, airdropped: (var-get airdropped), count: (var-get airdrop-count), sealed: (var-get sealed),
   legacy-mined: LEGACY-MINED, legacy-burned: LEGACY-BURNED})
;; mined = old chain output + new blocks (halving schedule); burned = old burns + burns on this token
(define-read-only (get-supply-info)
  {max-supply: MAX-SUPPLY, mined: (var-get total-mined), new-mined: (var-get new-mined), airdropped: (var-get airdropped),
   burned: (+ LEGACY-BURNED (var-get total-burned)), burned-v4: (var-get total-burned), circulating: (ft-get-supply hamr)})
