;; Invite registry shared by mine-hammer-v4 and mine-core-v4.
;; A new account must bind an inviter (address or short code) before its first hammer claim / first block.
;; The deployer (= testnet dev wallet) is the genesis inviter; genesis code "GENESIS".

(define-constant OWNER tx-sender)
(define-constant ERR-REF-SELF (err u700))
(define-constant ERR-REF-BOUND (err u701))
(define-constant ERR-REF-INVALID (err u702))
(define-constant ERR-NO-CODE (err u703))
(define-constant ERR-CODE-TAKEN (err u704))
(define-constant ERR-CODE-BAD (err u705))
(define-constant ERR-NOT-MEMBER (err u706))
(define-constant ERR-HAS-CODE (err u707))

(define-map referrer-of principal principal)
(define-map ref-count principal uint)
(define-map code-owner (string-ascii 16) principal)
(define-map code-of principal (string-ascii 16))
(define-data-var members uint u0)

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
