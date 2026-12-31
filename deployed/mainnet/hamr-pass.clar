;; Thunder Hammer monthly season pass (hamr-pass). One season per calendar month (UTC), season id = YYYYMM from
;; stacks-block-time. Paid in HAMR by the buyer's own signature: 50% burned + 50% to the fee wallet. No custody, no minting.
;; Progress = the buyer's own mined blocks credited by hamr-claim (get-claimed-blocks, from the signed claim voucher)
;; since the pass was bought. Check-ins run off-chain, so the goals here are blocks only (check-in goals are 0).
;; Rewards are COSMETIC ONLY: tier 1 title, tier 2 avatar frame, tier 3 season hammer skin. No tokens, no mining power.
;; One-time carry-over (owner, before seal-import, at most IMPORT-CAP addresses): season unlocks of the earlier pass and
;; what was worn; an imported unlock counts like a claimed tier (claimed-tier), it is not a pass and gives no progress.
;; Pause only stops new pass sales; claiming tiers and equipping always work. The owner can only change the price
;; (capped), tier goals for FUTURE seasons, and pause.

(define-constant ERR-NOT-AUTHORIZED (err u1500))
(define-constant ERR-PAUSED (err u1501))
(define-constant ERR-BAD-PARAM (err u1502))
(define-constant ERR-PRICE-CHANGED (err u1503))
(define-constant ERR-HAS-PASS (err u1504))
(define-constant ERR-NO-PASS (err u1505))
(define-constant ERR-NOT-REACHED (err u1506))
(define-constant ERR-ALREADY-CLAIMED (err u1507))
(define-constant ERR-NOT-UNLOCKED (err u1508))
(define-constant ERR-NO-HAMMER (err u1509))
(define-constant ERR-SEALED (err u1510))       ;; import sealed, or its cap used up
(define-constant ERR-IMPORT-DUP (err u1511))   ;; address or address+season already imported
(define-constant IMPORT-CAP u1000) ;; @CFG max carried addresses
(define-constant MAX-PRICE u100000000000) ;; capped at 1,000 HAMR
(define-constant TZ-OFFSET u0)            ;; seasons follow UTC calendar months
(define-constant MAX-TIER u3)

(define-data-var paused bool false)
(define-private (is-owner) (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))))

(define-data-var pass-price uint u2000000000) ;; 20 HAMR
(define-data-var burned-total uint u0)
(define-data-var fee-total uint u0)
(define-data-var sold uint u0)

;; default goals; a future season can get its own goals with set-season-tiers (never the current or a past one)
(define-map default-tiers uint {blocks: uint, checkins: uint})
(map-set default-tiers u1 {blocks: u10, checkins: u0})
(map-set default-tiers u2 {blocks: u50, checkins: u0})
(map-set default-tiers u3 {blocks: u150, checkins: u0})
(define-map season-tiers {season: uint, tier: uint} {blocks: uint, checkins: uint})

(define-map passes {who: principal, season: uint} {base-blocks: uint, base-checkins: uint, claimed: uint, paid: uint})
(define-map sold-in uint uint)
(define-map equipped principal {title: uint, frame: uint, skin: uint}) ;; season ids, 0 = none

;; ---------- calendar ----------
;; civil-from-days (proleptic Gregorian), all unsigned: returns YYYYMM for a unix time (UTC)
(define-read-only (season-at (t uint))
  (let ((days (/ (+ t TZ-OFFSET) u86400))
        (z (+ days u719468))
        (era (/ z u146097))
        (doe (- z (* era u146097)))
        (yoe (/ (- (+ (- doe (/ doe u1460)) (/ doe u36524)) (/ doe u146096)) u365))
        (doy (- doe (- (+ (* u365 yoe) (/ yoe u4)) (/ yoe u100))))
        (mp (/ (+ (* u5 doy) u2) u153))
        (m (if (< mp u10) (+ mp u3) (- mp u9)))
        (y (+ (+ yoe (* era u400)) (if (<= m u2) u1 u0))))
    (+ (* y u100) m)))
(define-read-only (current-season) (season-at stacks-block-time))

(define-read-only (tier-goal (season uint) (tier uint))
  (match (map-get? season-tiers {season: season, tier: tier}) g (some g) (map-get? default-tiers tier)))

;; blocks credited by hamr-claim; check-ins are not on-chain (always 0)
(define-private (core-stats (who principal))
  {blocks: (contract-call? .hamr-claim get-claimed-blocks who), checkins: u0})

;; ---------- player ----------
(define-public (buy-pass (max-price uint))
  (let ((season (current-season))
        (who tx-sender)
        (price (var-get pass-price))
        (burn (- price (/ price u2)))
        (fee-to (/ price u2))
        (wallet (contract-call? .hamr-burner get-fee-wallet))
        (st (core-stats who)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (asserts! (> (contract-call? .hamr-hammer get-level who) u0) ERR-NO-HAMMER)
    (asserts! (is-none (map-get? passes {who: who, season: season})) ERR-HAS-PASS)
    (try! (contract-call? .hamr-token burn burn))
    (if (> fee-to u0) (try! (contract-call? .hamr-token transfer fee-to who wallet none)) true)
    (map-set passes {who: who, season: season} {base-blocks: (get blocks st), base-checkins: (get checkins st), claimed: u0, paid: price})
    (map-set sold-in season (+ u1 (default-to u0 (map-get? sold-in season))))
    (var-set burned-total (+ (var-get burned-total) burn))
    (var-set fee-total (+ (var-get fee-total) fee-to))
    (var-set sold (+ (var-get sold) u1))
    (print {event: "pass-buy", who: who, season: season, paid: price, burned: burn, fee-to: fee-to, to: wallet})
    (ok {season: season, paid: price, burned: burn, fee-to: fee-to})))

(define-read-only (reached (who principal) (season uint) (tier uint))
  (match (map-get? passes {who: who, season: season}) p
    (match (tier-goal season tier) g
      (let ((st (core-stats who)))
        (and (>= (- (get blocks st) (get base-blocks p)) (get blocks g))
             (>= (- (get checkins st) (get base-checkins p)) (get checkins g))))
      false)
    false))

;; claim every tier up to `tier` (goals of each must be met) during the current season
(define-public (claim-tier (tier uint))
  (let ((season (current-season))
        (who tx-sender)
        (p (unwrap! (map-get? passes {who: who, season: season}) ERR-NO-PASS)))
    (asserts! (and (>= tier u1) (<= tier MAX-TIER)) ERR-BAD-PARAM)
    (asserts! (> tier (get claimed p)) ERR-ALREADY-CLAIMED)
    (asserts! (reached who season tier) ERR-NOT-REACHED)
    (asserts! (or (<= tier u1) (reached who season (- tier u1))) ERR-NOT-REACHED)
    (asserts! (or (<= tier u2) (reached who season u1)) ERR-NOT-REACHED)
    (map-set passes {who: who, season: season} (merge p {claimed: tier}))
    ;; auto-equip what was just unlocked (can be changed any time with equip)
    (let ((e (default-to {title: u0, frame: u0, skin: u0} (map-get? equipped who))))
      (map-set equipped who {title: season, frame: (if (>= tier u2) season (get frame e)), skin: (if (>= tier u3) season (get skin e))}))
    (print {event: "pass-claim", who: who, season: season, tier: tier})
    (ok {season: season, tier: tier})))

(define-map imported-tier {who: principal, season: uint} uint)   ;; one-time carry-over (season unlocks)
(define-read-only (claimed-tier (who principal) (season uint))
  (let ((a (match (map-get? passes {who: who, season: season}) p (get claimed p) u0))
        (b (default-to u0 (map-get? imported-tier {who: who, season: season}))))
    (if (> a b) a b)))

;; pick which season's title / frame / skin to show (0 = none); each needs that season's tier 1 / 2 / 3 claimed
(define-public (equip (title uint) (frame uint) (skin uint))
  (let ((who tx-sender))
    (asserts! (or (is-eq title u0) (>= (claimed-tier who title) u1)) ERR-NOT-UNLOCKED)
    (asserts! (or (is-eq frame u0) (>= (claimed-tier who frame) u2)) ERR-NOT-UNLOCKED)
    (asserts! (or (is-eq skin u0) (>= (claimed-tier who skin) u3)) ERR-NOT-UNLOCKED)
    (map-set equipped who {title: title, frame: frame, skin: skin})
    (ok {title: title, frame: frame, skin: skin})))

;; ---------- read-only ----------
(define-read-only (get-pass (who principal) (season uint)) (map-get? passes {who: who, season: season}))
(define-read-only (get-equipped (who principal)) (default-to {title: u0, frame: u0, skin: u0} (map-get? equipped who)))
(define-read-only (get-progress (who principal))
  (let ((season (current-season))
        (p (map-get? passes {who: who, season: season}))
        (st (core-stats who)))
    {season: season, has-pass: (is-some p),
     blocks: (match p x (- (get blocks st) (get base-blocks x)) u0),
     checkins: (match p x (- (get checkins st) (get base-checkins x)) u0),
     claimed: (claimed-tier who season),
     goals: (list (tier-goal season u1) (tier-goal season u2) (tier-goal season u3)),
     price: (var-get pass-price), paused: (var-get paused),
     equipped: (get-equipped who)}))
(define-read-only (get-stats)
  {price: (var-get pass-price), burned: (var-get burned-total), fee-to: (var-get fee-total), sold: (var-get sold),
   season: (current-season), sold-this-season: (default-to u0 (map-get? sold-in (current-season))),
   paused: (var-get paused), fee-wallet: (contract-call? .hamr-burner get-fee-wallet), burn-bps: u5000})

;; ---------- one-time carry-over (owner, before seal) ----------
(define-data-var import-sealed bool false)
(define-data-var imported uint u0)
(define-map imported-who principal bool)
(define-private (season-ok (s uint)) (and (>= s u202001) (<= s u209912) (>= (mod s u100) u1) (<= (mod s u100) u12)))
(define-private (imp-tier (x {season: uint, tier: uint}) (acc (response principal uint)))
  (match acc who
    (begin
      (asserts! (and (season-ok (get season x)) (>= (get tier x) u1) (<= (get tier x) MAX-TIER)) ERR-BAD-PARAM)
      (asserts! (map-insert imported-tier {who: who, season: (get season x)} (get tier x)) ERR-IMPORT-DUP)
      (ok who))
    e (err e)))
(define-private (imp-pass-row (r {who: principal, tiers: (list 12 {season: uint, tier: uint}), title: uint, frame: uint, skin: uint}) (acc (response uint uint)))
  (match acc n
    (let ((who (get who r)))
      (asserts! (< (var-get imported) IMPORT-CAP) ERR-SEALED)
      (asserts! (> (len (get tiers r)) u0) ERR-BAD-PARAM)
      (asserts! (map-insert imported-who who true) ERR-IMPORT-DUP)
      (try! (fold imp-tier (get tiers r) (ok who)))
      (asserts! (or (is-eq (get title r) u0) (>= (claimed-tier who (get title r)) u1)) ERR-NOT-UNLOCKED)
      (asserts! (or (is-eq (get frame r) u0) (>= (claimed-tier who (get frame r)) u2)) ERR-NOT-UNLOCKED)
      (asserts! (or (is-eq (get skin r) u0) (>= (claimed-tier who (get skin r)) u3)) ERR-NOT-UNLOCKED)
      (map-set equipped who {title: (get title r), frame: (get frame r), skin: (get skin r)})
      (var-set imported (+ (var-get imported) u1))
      (print {event: "pass-import", who: who, tiers: (get tiers r), title: (get title r), frame: (get frame r), skin: (get skin r)})
      (ok (+ n u1)))
    e (err e)))
(define-public (import-unlocks (rows (list 50 {who: principal, tiers: (list 12 {season: uint, tier: uint}), title: uint, frame: uint, skin: uint})))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get import-sealed)) ERR-SEALED)
    (fold imp-pass-row rows (ok u0))))
(define-read-only (get-imported-tier (who principal) (season uint)) (default-to u0 (map-get? imported-tier {who: who, season: season})))
(define-read-only (get-import-info) {imported: (var-get imported), cap: IMPORT-CAP, sealed: (var-get import-sealed)})
;; closes the carry-over forever (owner any time; anyone once the cap is used up)
(define-public (seal-import)
  (begin
    (asserts! (or (>= (var-get imported) IMPORT-CAP) (is-owner)) ERR-NOT-AUTHORIZED)
    (print {event: "pass-import-sealed", imported: (var-get imported)})
    (ok (var-set import-sealed true))))

;; ---------- admin: price, future-season goals, pause ----------
(define-public (set-price (price uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (> price u0) (<= price MAX-PRICE)) ERR-BAD-PARAM)
    (print {event: "pass-price", price: price})
    (ok (var-set pass-price price))))
(define-public (set-season-tiers (season uint) (tier uint) (blocks uint) (checkins uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> season (current-season)) ERR-BAD-PARAM)
    (asserts! (and (>= tier u1) (<= tier MAX-TIER) (<= blocks u100000) (is-eq checkins u0)) ERR-BAD-PARAM)
    (print {event: "pass-tiers", season: season, tier: tier, blocks: blocks, checkins: checkins})
    (ok (map-set season-tiers {season: season, tier: tier} {blocks: blocks, checkins: checkins}))))
(define-read-only (is-paused) (var-get paused))
(define-public (set-paused (on bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "pass-paused", on: on})
    (ok (var-set paused on))))
