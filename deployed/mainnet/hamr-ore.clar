;; Thunder Hammer ores (hamr-ore).
;; Four native fungible tokens in one contract (so wallet post-conditions can protect each of them):
;;   kind 1 iron (common) | kind 2 gold | kind 3 crystal | kind 4 thunder | kind 5 meteorite | kind 6 ore6
;;   (kinds 5 and 6: the rarest; ore6's display name lives in the app only)
;; Whole units only (0 decimals).
;; The ONLY source of ore is mining, plus ONE one-time thunder carry-over at launch (below): ore found while mining is booked by the game server and minted when the player
;; claims (hamr-claim, the only caller of mint), under fixed caps there: at most one ore per credited block and the
;; rarer kinds at most 30% / 8% / 2% of credited blocks; thunder also at most 2,100 ever (see below). Nobody can buy ore from the project and there is no admin
;; function at all in this contract: no owner mint, no freeze, no seizure.
;; Ore is spent by its holder's own signature (burn acts on tx-sender): forging / repairing / Lv6 fusion (hamr-hammer).
;; Every spent ore is burned (destroyed). Players may transfer ore to each other and trade it on hamr-oremarket
;; (sell orders and buy orders, priced in HAMR).
;; Thunder (kind 4) has a LIFETIME hard cap of THUNDER-CAP = 2,100 ever minted (decided 2026-12-17: Lv6 global cap
;; 210 x 10 thunder per fusion). Burning thunder (Lv6 fusion) does NOT free new supply: the cap counts every unit
;; ever minted. Once reached, mint of thunder is refused (hamr-claim stops minting thunder before that).
;; Meteorite (kind 5) and ore6 (kind 6) have the same kind of LIFETIME hard cap, RARE56-CAP = 2,100 each ever minted
;; (decided 2026-12-18), with the same rules. They have no use in the game yet (reserved for higher hammer levels).
;; Thunder carry-over (decided 2026-12-19): thunder already produced before launch on the pre-launch test chain counts
;; against THUNDER-CAP. hamr-claim (only caller) mints what players still hold there once (carry-mint) and books the rest
;; as minted + burned (carry-burned), which closes the carry-over here forever. Both stay under THUNDER-CAP.

(define-constant ERR-NOT-AUTHORIZED (err u2000))
(define-constant ERR-KIND (err u2001))
(define-constant ERR-ZERO (err u2002))
(define-constant ERR-CAP (err u2003))   ;; lifetime cap reached (thunder / meteorite / ore6)
(define-constant THUNDER-CAP u2100) ;; lifetime hard cap of thunder ever minted (burns never free supply)
(define-constant RARE56-CAP u2100) ;; lifetime hard cap of meteorite and of ore6 ever minted, each (burns never free supply)

(define-fungible-token iron)
(define-fungible-token gold)
(define-fungible-token crystal)
(define-fungible-token thunder)
(define-fungible-token meteorite)
(define-fungible-token ore6)

(define-map minted uint uint)
(define-map burned uint uint)
(define-data-var carry-closed bool false)   ;; thunder carry-over closed (after carry-burned)

(define-read-only (valid-kind (kind uint)) (and (>= kind u1) (<= kind u6)))
(define-read-only (balance-of (who principal) (kind uint))
  (if (is-eq kind u1) (ft-get-balance iron who)
    (if (is-eq kind u2) (ft-get-balance gold who)
      (if (is-eq kind u3) (ft-get-balance crystal who)
        (if (is-eq kind u4) (ft-get-balance thunder who)
          (if (is-eq kind u5) (ft-get-balance meteorite who)
            (if (is-eq kind u6) (ft-get-balance ore6 who) u0)))))))
(define-read-only (get-balances (who principal))
  {iron: (ft-get-balance iron who), gold: (ft-get-balance gold who), crystal: (ft-get-balance crystal who), thunder: (ft-get-balance thunder who),
   meteorite: (ft-get-balance meteorite who), ore6: (ft-get-balance ore6 who)})
(define-read-only (get-supply)
  {iron: (ft-get-supply iron), gold: (ft-get-supply gold), crystal: (ft-get-supply crystal), thunder: (ft-get-supply thunder),
   meteorite: (ft-get-supply meteorite), ore6: (ft-get-supply ore6),
   minted: (list (default-to u0 (map-get? minted u1)) (default-to u0 (map-get? minted u2)) (default-to u0 (map-get? minted u3)) (default-to u0 (map-get? minted u4)) (default-to u0 (map-get? minted u5)) (default-to u0 (map-get? minted u6))),
   burned: (list (default-to u0 (map-get? burned u1)) (default-to u0 (map-get? burned u2)) (default-to u0 (map-get? burned u3)) (default-to u0 (map-get? burned u4)) (default-to u0 (map-get? burned u5)) (default-to u0 (map-get? burned u6)))})
(define-read-only (get-names) (list "iron" "gold" "crystal" "thunder" "meteorite" "ore6"))
;; thunder lifetime supply: minted = ever minted (burns not subtracted), remaining = can still be minted, ever
(define-read-only (get-thunder-supply)
  (let ((m (default-to u0 (map-get? minted u4))))
    {cap: THUNDER-CAP, minted: m, remaining: (if (> THUNDER-CAP m) (- THUNDER-CAP m) u0),
     burned: (default-to u0 (map-get? burned u4)), circulating: (ft-get-supply thunder)}))
;; lifetime supply of a capped kind (4 thunder, 5 meteorite, 6 ore6); none for kinds 1-3 (no lifetime cap)
(define-read-only (get-capped-supply (kind uint))
  (let ((m (default-to u0 (map-get? minted kind))) (cap (if (is-eq kind u4) THUNDER-CAP RARE56-CAP)))
    (if (and (>= kind u4) (<= kind u6))
      (some {kind: kind, cap: cap, minted: m, remaining: (if (> cap m) (- cap m) u0), burned: (default-to u0 (map-get? burned kind)),
             circulating: (if (is-eq kind u4) (ft-get-supply thunder) (if (is-eq kind u5) (ft-get-supply meteorite) (ft-get-supply ore6)))})
      none)))

;; ---------- mined ore, minted on claim (hamr-claim only) ----------
(define-public (mint (kind uint) (amount uint) (to principal))
  (begin
    (asserts! (is-eq contract-caller .hamr-claim) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO)
    (asserts! (valid-kind kind) ERR-KIND)
    (asserts! (or (not (is-eq kind u4)) (<= (+ amount (default-to u0 (map-get? minted u4))) THUNDER-CAP)) ERR-CAP)
    (asserts! (or (< kind u5) (<= (+ amount (default-to u0 (map-get? minted kind))) RARE56-CAP)) ERR-CAP)
    (map-set minted kind (+ amount (default-to u0 (map-get? minted kind))))
    (if (is-eq kind u1) (ft-mint? iron amount to)
      (if (is-eq kind u2) (ft-mint? gold amount to)
        (if (is-eq kind u3) (ft-mint? crystal amount to)
          (if (is-eq kind u4) (ft-mint? thunder amount to)
            (if (is-eq kind u5) (ft-mint? meteorite amount to)
              (if (is-eq kind u6) (ft-mint? ore6 amount to) ERR-KIND))))))))

;; ---------- one-time thunder carry-over (hamr-claim only; closed for good by carry-burned) ----------
(define-public (carry-mint (amount uint) (to principal))
  (let ((m (default-to u0 (map-get? minted u4))))
    (asserts! (is-eq contract-caller .hamr-claim) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get carry-closed)) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO)
    (asserts! (<= (+ amount m) THUNDER-CAP) ERR-CAP)
    (map-set minted u4 (+ amount m))
    (print {event: "thunder-carry-mint", to: to, amount: amount})
    (ft-mint? thunder amount to)))
;; books thunder minted and burned before launch (no tokens), then closes the carry-over
(define-public (carry-burned (amount uint))
  (let ((m (default-to u0 (map-get? minted u4))))
    (asserts! (is-eq contract-caller .hamr-claim) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get carry-closed)) ERR-NOT-AUTHORIZED)
    (asserts! (<= (+ amount m) THUNDER-CAP) ERR-CAP)
    (map-set minted u4 (+ amount m))
    (map-set burned u4 (+ amount (default-to u0 (map-get? burned u4))))
    (var-set carry-closed true)
    (print {event: "thunder-carry-burned", amount: amount, minted-ever: (+ amount m)})
    (ok true)))
(define-read-only (get-carry-closed) (var-get carry-closed))

;; ---------- holder actions ----------
(define-public (transfer (kind uint) (amount uint) (sender principal) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO)
    (print {event: "ore-transfer", kind: kind, amount: amount, from: sender, to: recipient})
    (if (is-eq kind u1) (ft-transfer? iron amount sender recipient)
      (if (is-eq kind u2) (ft-transfer? gold amount sender recipient)
        (if (is-eq kind u3) (ft-transfer? crystal amount sender recipient)
          (if (is-eq kind u4) (ft-transfer? thunder amount sender recipient)
            (if (is-eq kind u5) (ft-transfer? meteorite amount sender recipient)
              (if (is-eq kind u6) (ft-transfer? ore6 amount sender recipient) ERR-KIND))))))))

;; burns the caller's (tx-sender's) own ore; used by hamr-hammer inside the player's own transaction
(define-public (burn (kind uint) (amount uint))
  (begin
    (asserts! (> amount u0) ERR-ZERO)
    (try! (if (is-eq kind u1) (ft-burn? iron amount tx-sender)
      (if (is-eq kind u2) (ft-burn? gold amount tx-sender)
        (if (is-eq kind u3) (ft-burn? crystal amount tx-sender)
          (if (is-eq kind u4) (ft-burn? thunder amount tx-sender)
            (if (is-eq kind u5) (ft-burn? meteorite amount tx-sender)
              (if (is-eq kind u6) (ft-burn? ore6 amount tx-sender) ERR-KIND)))))))
    (map-set burned kind (+ amount (default-to u0 (map-get? burned kind))))
    (print {event: "ore-burn", who: tx-sender, kind: kind, amount: amount})
    (ok true)))
