;; Thunder Hammer (HAMR) token, v5 (hamr7-token), testnet, 2026-12-13. Same design as hamr5-token (v4), one snapshot later:
;; the snapshot is of hamr5-token holdings (docs/snapshot-v5.json); mining is by .hamr7-core only.
;; Same name / symbol / 8 decimals / 21,000,000 hard cap as hamr2-token. Two ways new HAMR can ever appear:
;;  1. airdrop: the deployer copies the snapshot of hamr5-token holdings (wallets + carts + stakes + LP + orders + escrows), ONCE per address.
;;     Capped by AIRDROP-CAP (= the snapshot total, docs/snapshot-v5.json); an address can be airdropped only once;
;;     after seal-airdrop nobody can ever airdrop again. No other owner mint exists.
;;  2. mint: only .hamr7-core, only for proof-of-work blocks. Mining continues from the old chain's output:
;;     total-mined starts at LEGACY-MINED (hamr5-token total-mined at the snapshot) and can never exceed 21,000,000,
;;     so the airdrop (<= LEGACY-MINED) + new blocks never exceed the cap and nothing already mined is issued again.
;; Old hamr5 / hamr2 HAMR is NOT touched: this contract never calls them. transfer and burn act on tx-sender only.

(impl-trait 'SP3FBR2AGK5H9QBDH3EEN6DF8EK8JY7RX8QJ5SVTE.sip-010-trait-ft-standard.sip-010-trait)

(define-constant OWNER tx-sender)
(define-constant MAX-SUPPLY u2100000000000000)      ;; 21,000,000 HAMR * 10^8
;; snapshot constants (docs/snapshot-v5.json)
(define-constant SNAPSHOT-BLOCK u1275488) ;; @SNAP Stacks block of the v5 snapshot
(define-constant LEGACY-MINED u16455000000000) ;; @SNAP hamr5-token total-mined at the snapshot
(define-constant LEGACY-BURNED u1546024961027) ;; @SNAP hamr5 (incl. hamr2) burned at the snapshot, info only
(define-constant AIRDROP-CAP u14908454638970) ;; @SNAP snapshot total: 40 addresses + hamr5 game pool
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CAP (err u101))
(define-constant ERR-ZERO (err u102))
(define-constant ERR-SEALED (err u103))

(define-fungible-token hamr MAX-SUPPLY)

(define-data-var total-mined uint LEGACY-MINED)      ;; includes the old chain's output, so halving continues
(define-data-var new-mined uint u0)                  ;; minted by hamr7-core only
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
    (asserts! (is-eq contract-caller .hamr7-core) ERR-NOT-AUTHORIZED)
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
    (asserts! (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get sealed)) ERR-SEALED)
    (fold drop-one drops (ok u0))))
;; ends the airdrop forever (anyone may call once the full snapshot total is out; the deployer may call any time)
(define-public (seal-airdrop)
  (begin
    (asserts! (or (is-eq (var-get airdropped) AIRDROP-CAP) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER))) ERR-NOT-AUTHORIZED)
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
