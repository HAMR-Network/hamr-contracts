;; Thunder Hammer commission board (hamr7-quests), testnet v5, 2026-12-13.
;; Every day (144 Bitcoin blocks, the same day as hamr7-core / hamr7-hammer) the board shows 3 commissions picked from
;; a fixed template table with that day's seed (the Bitcoin header hash of the last block of the previous day).
;; A commission = "hand in Q ore of kind K, get R HAMR". The ore is BURNED (destroyed) by the player's own signature;
;; the HAMR comes from the existing hamr7-core game pool (quest-pay): nothing is minted, the 21M cap is untouched.
;; Limits: each address may complete each of the 3 commissions once per day; each reward is also capped at 0.5% of the
;; game pool; all commissions together pay at most DAILY-CAP (500 HAMR) and at most 3% of the game pool per day.
;; Admin: pause only. No function moves anyone's ore or HAMR.

(define-constant OWNER tx-sender)
(define-constant DAY-BLOCKS u144)
(define-constant SLOTS u3)
(define-constant DAILY-CAP u50000000000)       ;; 500 HAMR per day, all players together
(define-constant DAILY-POOL-BPS u300)          ;; and <= 3% of the game pool per day
(define-constant ONE-POOL-BPS u50)             ;; each reward <= 0.5% of the game pool
(define-constant ERR-NOT-AUTHORIZED (err u2100))
(define-constant ERR-PAUSED (err u2101))
(define-constant ERR-SLOT (err u2102))
(define-constant ERR-DONE (err u2103))
(define-constant ERR-DAY-CAP (err u2104))
(define-constant ERR-NO-ORE (err u2105))
(define-constant ERR-POOL (err u2106))

(define-data-var paused bool false)
(define-map done {day: uint, slot: uint, who: principal} bool)
(define-map day-paid uint uint)
(define-map day-count uint uint)
(define-map who-count principal uint)
(define-data-var total-paid uint u0)
(define-data-var total-done uint u0)

;; templates: kind (1 iron, 2 gold, 3 crystal), qty, reward (HAMR base units)
(define-constant TEMPLATES (list
  {kind: u1, qty: u10, reward: u800000000}
  {kind: u1, qty: u15, reward: u1300000000}
  {kind: u1, qty: u25, reward: u2200000000}
  {kind: u2, qty: u3, reward: u1200000000}
  {kind: u2, qty: u5, reward: u2500000000}
  {kind: u2, qty: u8, reward: u4200000000}
  {kind: u3, qty: u1, reward: u1500000000}
  {kind: u3, qty: u2, reward: u3200000000}))

(define-read-only (get-day) (/ burn-block-height DAY-BLOCKS))
(define-read-only (day-seed (day uint))
  (let ((h (if (> (* day DAY-BLOCKS) u0) (- (* day DAY-BLOCKS) u1) u0)))
    (default-to 0x0000000000000000000000000000000000000000000000000000000000000000 (get-burn-block-info? header-hash h))))
(define-private (b (s (buff 32)) (i uint)) (buff-to-uint-be (unwrap-panic (element-at? s i))))
;; 3 distinct template indexes for a day
(define-read-only (day-slots (day uint))
  (let ((s (sha256 (day-seed day)))
        (n (len TEMPLATES))
        (i0 (mod (b s u0) n))
        (i1r (mod (b s u1) n)) (i1 (if (is-eq i1r i0) (mod (+ i1r u1) n) i1r))
        (i2a (mod (b s u2) n))
        (i2b (if (or (is-eq i2a i0) (is-eq i2a i1)) (mod (+ i2a u1) n) i2a))
        (i2 (if (or (is-eq i2b i0) (is-eq i2b i1)) (mod (+ i2b u1) n) i2b)))
    (list i0 i1 i2)))
(define-read-only (pool) (contract-call? .hamr7-core get-pool))
(define-read-only (day-limit)
  (let ((p (/ (* (pool) DAILY-POOL-BPS) u10000))) (if (< p DAILY-CAP) p DAILY-CAP)))
(define-read-only (reward-of (t {kind: uint, qty: uint, reward: uint}))
  (let ((c (/ (* (pool) ONE-POOL-BPS) u10000))) (if (< (get reward t) c) (get reward t) c)))
(define-private (slot-view (i uint))
  (let ((t (unwrap-panic (element-at? TEMPLATES i)))) (merge t {template: i, pay: (reward-of t)})))
(define-read-only (get-board (who principal))
  (let ((d (get-day)) (sl (day-slots d)))
    {day: d, slots: (map slot-view sl),
     done: (list (is-some (map-get? done {day: d, slot: u0, who: who})) (is-some (map-get? done {day: d, slot: u1, who: who})) (is-some (map-get? done {day: d, slot: u2, who: who}))),
     paid-today: (default-to u0 (map-get? day-paid d)), done-today: (default-to u0 (map-get? day-count d)), day-limit: (day-limit),
     next-day-at: (* (+ d u1) DAY-BLOCKS), burn-height: burn-block-height, paused: (var-get paused)}))
(define-read-only (get-stats (who principal))
  {total-paid: (var-get total-paid), total-done: (var-get total-done), mine: (default-to u0 (map-get? who-count who)),
   templates: TEMPLATES, daily-cap: DAILY-CAP, daily-pool-bps: DAILY-POOL-BPS, one-pool-bps: ONE-POOL-BPS})

(define-public (submit (slot uint))
  (let ((who tx-sender) (d (get-day)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (< slot SLOTS) ERR-SLOT)
    (let ((t (unwrap-panic (element-at? TEMPLATES (unwrap-panic (element-at? (day-slots d) slot)))))
          (pay (reward-of t))
          (paid (default-to u0 (map-get? day-paid d))))
      (asserts! (map-insert done {day: d, slot: slot, who: who} true) ERR-DONE)
      (asserts! (> pay u0) ERR-POOL)
      (asserts! (<= (+ paid pay) (day-limit)) ERR-DAY-CAP)
      (asserts! (>= (contract-call? .hamr7-ore balance-of who (get kind t)) (get qty t)) ERR-NO-ORE)
      (try! (contract-call? .hamr7-ore burn (get kind t) (get qty t)))
      (try! (contract-call? .hamr7-core quest-pay who pay))
      (map-set day-paid d (+ paid pay))
      (map-set day-count d (+ u1 (default-to u0 (map-get? day-count d))))
      (map-set who-count who (+ u1 (default-to u0 (map-get? who-count who))))
      (var-set total-paid (+ (var-get total-paid) pay))
      (var-set total-done (+ (var-get total-done) u1))
      (print {event: "quest-done", who: who, day: d, slot: slot, kind: (get kind t), qty: (get qty t), reward: pay})
      (ok {kind: (get kind t), burned: (get qty t), reward: pay}))))

(define-public (set-paused (on bool))
  (begin (asserts! (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)) ERR-NOT-AUTHORIZED) (ok (var-set paused on))))
