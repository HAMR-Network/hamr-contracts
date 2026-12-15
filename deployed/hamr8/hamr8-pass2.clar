;; Thunder Hammer monthly season pass on the live set (hamr8-pass2), testnet, 2026-12-15.
;; Same pass, price, seasons, goals and cosmetic rewards as hamr8-pass. New: a pass bought on an earlier pass contract
;; (hamr3-pass, hamr5-pass, hamr8-pass) for a season counts here for that season, read live from those contracts
;; (nothing on them is touched):
;;   * the tiers already claimed there stay claimed (the higher of here and there);
;;   * progress for a hamr8-pass pass starts from its own base (same core); for a hamr3-pass / hamr5-pass pass it counts
;;     every block and check-in on hamr8-core, whose stats started at zero when the live set began (2026-12-13);
;;   * the title / frame / skin worn there is worn here until the player equips something here.
;; A player can never hold two passes for one season (buy-pass checks the earlier contracts too).
;; One season per calendar month (UTC+8), season id = YYYYMM computed from stacks-block-time (unchanged).
;; Buying a pass: paid in HAMR by the buyer's own signature: 50% burned + 50% sent by the buyer to the dev wallet
;; (= hamr8-burner's dev-wallet). No custody, no minting.
;; Rewards are COSMETIC ONLY: tier 1 title, tier 2 avatar frame, tier 3 season hammer skin. No tokens, no mining power.
;; Pause only stops new pass sales; claiming tiers and equipping always work.
;; The owner can only change the pass price (capped), tier goals for FUTURE seasons, and pause. No access to user assets.

(define-constant OWNER tx-sender)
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
(define-constant MAX-PRICE u100000000000) ;; capped at 1,000 HAMR
(define-constant TZ-OFFSET u28800)        ;; seasons follow UTC+8 calendar months
(define-constant MAX-TIER u3)

(define-data-var paused bool false)
(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))

(define-data-var pass-price uint u2000000000) ;; 20 HAMR
(define-data-var burned-total uint u0)
(define-data-var dev-total uint u0)
(define-data-var sold uint u0)

;; default goals; a future season can get its own goals with set-season-tiers (never the current or a past one)
(define-map default-tiers uint {blocks: uint, checkins: uint})
(map-set default-tiers u1 {blocks: u10, checkins: u0})
(map-set default-tiers u2 {blocks: u50, checkins: u5})
(map-set default-tiers u3 {blocks: u150, checkins: u15})
(define-map season-tiers {season: uint, tier: uint} {blocks: uint, checkins: uint})

(define-map passes {who: principal, season: uint} {base-blocks: uint, base-checkins: uint, claimed: uint, paid: uint})
(define-map sold-in uint uint)
(define-map equipped principal {title: uint, frame: uint, skin: uint}) ;; season ids, 0 = none

;; ---------- calendar ----------
;; civil-from-days (proleptic Gregorian), all unsigned: returns YYYYMM for a unix time shifted to UTC+8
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

;; cheap read (get-player-info exceeds the public read-only cost limit)
(define-private (core-stats (who principal))
  (contract-call? .hamr8-core get-stats who))

;; ---------- earlier pass contracts (read-only) ----------
;; the pass that counts for (who, season): this contract's own, else hamr8-pass's (same core, same base),
;; else hamr5-pass's / hamr3-pass's (other cores: base 0 on hamr8-core). claimed = the highest claimed anywhere.
(define-private (max2 (a uint) (b uint)) (if (> a b) a b))
(define-private (old-claimed (who principal) (season uint))
  (max2 (contract-call? .hamr8-pass claimed-tier who season)
        (max2 (contract-call? .hamr5-pass claimed-tier who season) (contract-call? .hamr3-pass claimed-tier who season))))
(define-read-only (pass-of (who principal) (season uint))
  (match (map-get? passes {who: who, season: season}) p
    (some (merge p {claimed: (max2 (get claimed p) (old-claimed who season))}))
    (match (contract-call? .hamr8-pass get-pass who season) p8
      (some (merge p8 {claimed: (old-claimed who season)}))
      (match (contract-call? .hamr5-pass get-pass who season) p5
        (some {base-blocks: u0, base-checkins: u0, claimed: (old-claimed who season), paid: (get paid p5)})
        (match (contract-call? .hamr3-pass get-pass who season) p3
          (some {base-blocks: u0, base-checkins: u0, claimed: (old-claimed who season), paid: (get paid p3)})
          none)))))
(define-private (old-equipped (who principal))
  (let ((e8 (contract-call? .hamr8-pass get-equipped who)))
    (if (> (+ (get title e8) (get frame e8) (get skin e8)) u0) e8
      (let ((e5 (contract-call? .hamr5-pass get-equipped who)))
        (if (> (+ (get title e5) (get frame e5) (get skin e5)) u0) e5 (contract-call? .hamr3-pass get-equipped who))))))

;; ---------- player ----------
(define-public (buy-pass (max-price uint))
  (let ((season (current-season))
        (who tx-sender)
        (price (var-get pass-price))
        (burn (- price (/ price u2)))
        (dev (/ price u2))
        (wallet (contract-call? .hamr8-burner get-dev-wallet))
        (st (core-stats who)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (asserts! (> (contract-call? .hamr8-hammer get-level who) u0) ERR-NO-HAMMER)
    (asserts! (is-none (pass-of who season)) ERR-HAS-PASS)
    (try! (contract-call? .hamr8-token burn burn))
    (if (> dev u0) (try! (contract-call? .hamr8-token transfer dev who wallet none)) true)
    (map-set passes {who: who, season: season} {base-blocks: (get blocks st), base-checkins: (get checkins st), claimed: u0, paid: price})
    (map-set sold-in season (+ u1 (default-to u0 (map-get? sold-in season))))
    (var-set burned-total (+ (var-get burned-total) burn))
    (var-set dev-total (+ (var-get dev-total) dev))
    (var-set sold (+ (var-get sold) u1))
    (print {event: "pass-buy", who: who, season: season, paid: price, burned: burn, dev: dev, to: wallet})
    (ok {season: season, paid: price, burned: burn, dev: dev})))

(define-read-only (reached (who principal) (season uint) (tier uint))
  (match (pass-of who season) p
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
        (p (unwrap! (pass-of who season) ERR-NO-PASS)))
    (asserts! (and (>= tier u1) (<= tier MAX-TIER)) ERR-BAD-PARAM)
    (asserts! (> tier (get claimed p)) ERR-ALREADY-CLAIMED)
    (asserts! (reached who season tier) ERR-NOT-REACHED)
    (asserts! (or (<= tier u1) (reached who season (- tier u1))) ERR-NOT-REACHED)
    (asserts! (or (<= tier u2) (reached who season u1)) ERR-NOT-REACHED)
    (map-set passes {who: who, season: season} (merge p {claimed: tier}))
    ;; auto-equip what was just unlocked (can be changed any time with equip)
    (let ((e (get-equipped who)))
      (map-set equipped who {title: season, frame: (if (>= tier u2) season (get frame e)), skin: (if (>= tier u3) season (get skin e))}))
    (print {event: "pass-claim", who: who, season: season, tier: tier})
    (ok {season: season, tier: tier})))

(define-read-only (claimed-tier (who principal) (season uint))
  (match (pass-of who season) p (get claimed p) u0))

;; pick which season's title / frame / skin to show (0 = none); each needs that season's tier 1 / 2 / 3 claimed
(define-public (equip (title uint) (frame uint) (skin uint))
  (let ((who tx-sender))
    (asserts! (or (is-eq title u0) (>= (claimed-tier who title) u1)) ERR-NOT-UNLOCKED)
    (asserts! (or (is-eq frame u0) (>= (claimed-tier who frame) u2)) ERR-NOT-UNLOCKED)
    (asserts! (or (is-eq skin u0) (>= (claimed-tier who skin) u3)) ERR-NOT-UNLOCKED)
    (map-set equipped who {title: title, frame: frame, skin: skin})
    (ok {title: title, frame: frame, skin: skin})))

;; ---------- read-only ----------
(define-read-only (get-pass (who principal) (season uint)) (pass-of who season))
(define-read-only (get-equipped (who principal)) (match (map-get? equipped who) e e (old-equipped who)))
(define-read-only (get-progress (who principal))
  (let ((season (current-season))
        (p (pass-of who season))
        (st (core-stats who)))
    {season: season, has-pass: (is-some p),
     blocks: (match p x (- (get blocks st) (get base-blocks x)) u0),
     checkins: (match p x (- (get checkins st) (get base-checkins x)) u0),
     claimed: (match p x (get claimed x) u0),
     goals: (list (tier-goal season u1) (tier-goal season u2) (tier-goal season u3)),
     price: (var-get pass-price), paused: (var-get paused),
     equipped: (get-equipped who)}))
(define-read-only (get-stats)
  {price: (var-get pass-price), burned: (var-get burned-total), dev: (var-get dev-total), sold: (var-get sold),
   season: (current-season), sold-this-season: (default-to u0 (map-get? sold-in (current-season))),
   paused: (var-get paused), dev-wallet: (contract-call? .hamr8-burner get-dev-wallet), burn-bps: u5000})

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
    (asserts! (and (>= tier u1) (<= tier MAX-TIER) (<= blocks u100000) (<= checkins u31)) ERR-BAD-PARAM)
    (print {event: "pass-tiers", season: season, tier: tier, blocks: blocks, checkins: checkins})
    (ok (map-set season-tiers {season: season, tier: tier} {blocks: blocks, checkins: checkins}))))
(define-read-only (is-paused) (var-get paused))
(define-public (set-paused (on bool))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (print {event: "pass-paused", on: on})
    (ok (var-set paused on))))
