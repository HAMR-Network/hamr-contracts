;; Thunder Hammer invite registry (hamr-referral), read by hamr-hammer and the game server.
;; A new account must bind an inviter (address or short code) before its first hammer claim / first block.
;; The deployer is the genesis inviter; genesis code "GENESIS".
;; Optional one-time import (owner only, before seal-import, at most IMPORT-CAP rows, each address once): copies invite
;; links / codes from a published snapshot. IMPORT-CAP = 0 means nothing can ever be imported. After seal-import (or once
;; the cap is reached) the import is closed forever. Binding and codes otherwise work exactly as before.

(define-constant OWNER tx-sender)
(define-constant ERR-REF-SELF (err u700))
(define-constant ERR-REF-BOUND (err u701))
(define-constant ERR-REF-INVALID (err u702))
(define-constant ERR-NO-CODE (err u703))
(define-constant ERR-CODE-TAKEN (err u704))
(define-constant ERR-CODE-BAD (err u705))
(define-constant ERR-NOT-MEMBER (err u706))
(define-constant ERR-HAS-CODE (err u707))
(define-constant ERR-NOT-AUTHORIZED (err u708))
(define-constant ERR-SEALED (err u709))
(define-constant IMPORT-CAP u1000) ;; @CFG

(define-map referrer-of principal principal)
(define-map ref-count principal uint)
(define-map code-owner (string-ascii 16) principal)
(define-map code-of principal (string-ascii 16))
(define-data-var members uint u0)
(define-data-var imported uint u0)
(define-data-var import-sealed bool false)

(map-set code-owner "GENESIS" OWNER)
(map-set code-of OWNER "GENESIS")

(define-read-only (is-member (who principal)) (or (is-eq who OWNER) (is-some (map-get? referrer-of who))))
(define-read-only (get-referrer (who principal)) (map-get? referrer-of who))
(define-read-only (get-ref-count (who principal)) (default-to u0 (map-get? ref-count who)))
(define-read-only (resolve-code (code (string-ascii 16))) (map-get? code-owner code))
(define-read-only (get-code (who principal)) (map-get? code-of who))
(define-read-only (get-genesis) OWNER)
(define-read-only (get-members) (var-get members))

(define-public (bind (ref principal))
  (let ((who tx-sender))
    (asserts! (not (is-eq ref who)) ERR-REF-SELF)
    (asserts! (not (is-eq who OWNER)) ERR-REF-BOUND)
    (asserts! (is-none (map-get? referrer-of who)) ERR-REF-BOUND)
    (asserts! (is-member ref) ERR-REF-INVALID) ;; inviter must be a registered player or the genesis inviter
    (map-set referrer-of who ref)
    (map-set ref-count ref (+ u1 (get-ref-count ref)))
    (var-set members (+ u1 (var-get members)))
    (print {event: "bind-referrer", who: who, referrer: ref})
    (ok ref)))

(define-public (bind-code (code (string-ascii 16)))
  (bind (unwrap! (map-get? code-owner code) ERR-NO-CODE)))

;; members can claim one short invite code: 4-16 chars, A-Z / 0-9 only
(define-private (code-char-ok (c (string-ascii 1)) (acc bool))
  (and acc (is-some (index-of? "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789" c))))
(define-public (register-code (code (string-ascii 16)))
  (begin
    (asserts! (is-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (is-none (map-get? code-of tx-sender)) ERR-HAS-CODE)
    (asserts! (and (>= (len code) u4) (fold code-char-ok code true)) ERR-CODE-BAD)
    (asserts! (is-none (map-get? code-owner code)) ERR-CODE-TAKEN)
    (map-set code-owner code tx-sender)
    (map-set code-of tx-sender code)
    (print {event: "invite-code", who: tx-sender, code: code})
    (ok code)))

;; ---------- one-time snapshot import (owner, before seal) ----------
(define-private (import-one (r {who: principal, ref: principal, code: (optional (string-ascii 16))}) (acc (response uint uint)))
  (match acc n
    (let ((who (get who r)) (ref (get ref r)))
      (asserts! (< (var-get imported) IMPORT-CAP) ERR-SEALED)
      (asserts! (and (not (is-eq who ref)) (not (is-eq who OWNER)) (is-member ref)) ERR-REF-INVALID)
      (asserts! (map-insert referrer-of who ref) ERR-REF-BOUND)
      (map-set ref-count ref (+ u1 (get-ref-count ref)))
      (var-set members (+ u1 (var-get members)))
      (match (get code r) c
        (begin (asserts! (and (>= (len c) u4) (fold code-char-ok c true)) ERR-CODE-BAD)
               (asserts! (map-insert code-owner c who) ERR-CODE-TAKEN)
               (map-set code-of who c) true)
        true)
      (var-set imported (+ (var-get imported) u1))
      (print {event: "referral-import", who: who, referrer: ref, code: (get code r)})
      (ok (+ n u1)))
    e (err e)))
(define-public (import-many (rows (list 50 {who: principal, ref: principal, code: (optional (string-ascii 16))})))
  (begin
    (asserts! (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get import-sealed)) ERR-SEALED)
    (fold import-one rows (ok u0))))
(define-public (seal-import)
  (begin
    (asserts! (or (>= (var-get imported) IMPORT-CAP) (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner)))) ERR-NOT-AUTHORIZED)
    (var-set import-sealed true)
    (print {event: "referral-import-sealed", imported: (var-get imported)})
    (ok (var-get imported))))
(define-read-only (get-import-info) {cap: IMPORT-CAP, imported: (var-get imported), sealed: (var-get import-sealed)})
