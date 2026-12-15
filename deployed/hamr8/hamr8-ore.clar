;; Thunder Hammer ores (hamr8-ore), testnet v5, 2026-12-13.
;; Four native fungible tokens in one contract (so wallet post-conditions can protect each of them):
;;   kind 1 iron (common) | kind 2 gold | kind 3 crystal | kind 4 thunder (rarest)
;; Whole units only (0 decimals).
;; The ONLY source of ore is mining: hamr8-core mints the drop of a mined block (randomness from the Stacks block that
;; contains the mining tx, unknown when the tx is sent). Nobody can buy ore from the project and there is no admin
;; function at all in this contract: no owner mint, no freeze, no seizure.
;; Ore is spent by its holder's own signature (burn acts on tx-sender): forging / repairing / Lv6 fusion (hamr8-hammer)
;; and commissions (hamr8-quests). Every spent ore is burned (destroyed).
;; Players may transfer ore to each other and trade it on hamr8-oremarket (sell orders and buy orders, priced in HAMR).

(define-constant ERR-NOT-AUTHORIZED (err u2000))
(define-constant ERR-KIND (err u2001))
(define-constant ERR-ZERO (err u2002))

(define-fungible-token iron)
(define-fungible-token gold)
(define-fungible-token crystal)
(define-fungible-token thunder)

(define-map minted uint uint)
(define-map burned uint uint)

(define-read-only (valid-kind (kind uint)) (and (>= kind u1) (<= kind u4)))
(define-read-only (balance-of (who principal) (kind uint))
  (if (is-eq kind u1) (ft-get-balance iron who)
    (if (is-eq kind u2) (ft-get-balance gold who)
      (if (is-eq kind u3) (ft-get-balance crystal who)
        (if (is-eq kind u4) (ft-get-balance thunder who) u0)))))
(define-read-only (get-balances (who principal))
  {iron: (ft-get-balance iron who), gold: (ft-get-balance gold who), crystal: (ft-get-balance crystal who), thunder: (ft-get-balance thunder who)})
(define-read-only (get-supply)
  {iron: (ft-get-supply iron), gold: (ft-get-supply gold), crystal: (ft-get-supply crystal), thunder: (ft-get-supply thunder),
   minted: (list (default-to u0 (map-get? minted u1)) (default-to u0 (map-get? minted u2)) (default-to u0 (map-get? minted u3)) (default-to u0 (map-get? minted u4))),
   burned: (list (default-to u0 (map-get? burned u1)) (default-to u0 (map-get? burned u2)) (default-to u0 (map-get? burned u3)) (default-to u0 (map-get? burned u4)))})
(define-read-only (get-names) (list "iron" "gold" "crystal" "thunder"))

;; ---------- mining drop (hamr8-core only) ----------
(define-public (mint (kind uint) (amount uint) (to principal))
  (begin
    (asserts! (is-eq contract-caller .hamr8-core) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO)
    (map-set minted kind (+ amount (default-to u0 (map-get? minted kind))))
    (if (is-eq kind u1) (ft-mint? iron amount to)
      (if (is-eq kind u2) (ft-mint? gold amount to)
        (if (is-eq kind u3) (ft-mint? crystal amount to)
          (if (is-eq kind u4) (ft-mint? thunder amount to) ERR-KIND))))))

;; ---------- holder actions ----------
(define-public (transfer (kind uint) (amount uint) (sender principal) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO)
    (print {event: "ore-transfer", kind: kind, amount: amount, from: sender, to: recipient})
    (if (is-eq kind u1) (ft-transfer? iron amount sender recipient)
      (if (is-eq kind u2) (ft-transfer? gold amount sender recipient)
        (if (is-eq kind u3) (ft-transfer? crystal amount sender recipient)
          (if (is-eq kind u4) (ft-transfer? thunder amount sender recipient) ERR-KIND))))))

;; burns the caller's (tx-sender's) own ore; used by hamr8-hammer / hamr8-quests inside the player's own transaction
(define-public (burn (kind uint) (amount uint))
  (begin
    (asserts! (> amount u0) ERR-ZERO)
    (try! (if (is-eq kind u1) (ft-burn? iron amount tx-sender)
      (if (is-eq kind u2) (ft-burn? gold amount tx-sender)
        (if (is-eq kind u3) (ft-burn? crystal amount tx-sender)
          (if (is-eq kind u4) (ft-burn? thunder amount tx-sender) ERR-KIND)))))
    (map-set burned kind (+ amount (default-to u0 (map-get? burned kind))))
    (print {event: "ore-burn", who: tx-sender, kind: kind, amount: amount})
    (ok true)))
