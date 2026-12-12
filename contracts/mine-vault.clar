;; Email-account vault for the MINE testnet game.
;; Stores, per email id (sha256 of a salted, lower-cased email), the password-encrypted
;; private key blob and sha256 of the login proof. Plaintext keys and passwords never reach the chain.
;; Lets email login work from mainland China through the public Stacks API (no extra server).

(define-constant ERR-EXISTS (err u500))
(define-constant ERR-NOT-OWNER (err u501))
(define-constant ERR-NONE (err u502))

(define-map vault (buff 32) {owner: principal, auth: (buff 32), enc: (buff 160), updated: uint})

(define-public (register (id (buff 32)) (auth (buff 32)) (enc (buff 160)))
  (begin
    (asserts! (is-none (map-get? vault id)) ERR-EXISTS)
    (map-set vault id {owner: tx-sender, auth: auth, enc: enc, updated: stacks-block-height})
    (ok true)))

;; change password: owner re-encrypts the same key under a new password
(define-public (update (id (buff 32)) (auth (buff 32)) (enc (buff 160)))
  (let ((e (unwrap! (map-get? vault id) ERR-NONE)))
    (asserts! (is-eq tx-sender (get owner e)) ERR-NOT-OWNER)
    (map-set vault id {owner: tx-sender, auth: auth, enc: enc, updated: stacks-block-height})
    (ok true)))

(define-read-only (get-entry (id (buff 32))) (map-get? vault id))
