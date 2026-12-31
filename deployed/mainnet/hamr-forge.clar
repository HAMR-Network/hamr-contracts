;; Thunder Hammer workshop: Lv7 Asgard / Lv8 Ragnarok (hamr-forge). 2026-12-28 18:50 rules (kiki approved), module built 2026-12-29.
;; A gameplay MODULE of hamr-hammer: it must be registered in hamr-admin through the public time lock before it can do anything.
;;
;; Three routes. Each upgrades the signer's OWN, unlisted hammer IN PLACE (same hammer id, same affixes, fused-by record kept)
;; with hamr-hammer.module-raise-level; no route consumes or burns another hammer (no Lv5 anywhere):
;;   route 1  Lv6 -> Lv7         4,500 HAMR + 75 USDT worth of STX
;;   route 2  Lv7 -> Lv8         9,000 HAMR + 150 USDT worth of STX
;;   route 3  Lv6 -> Lv8 direct  15,000 HAMR + 250 USDT worth of STX (materials = route 1 + route 2)
;; Price batches per TARGET level (route 1 -> Lv7; routes 2 and 3 -> Lv8): every 21 made the price goes up 10% of the base,
;; linear (batch 0 = 1.0x ... batch 9 = 1.9x, then it stays at 1.9x). HAMR and STX alike.
;; Lv6 / Lv7 / Lv8 share the 210 of hamr-hammer's fixed LV6-CAP (every Lv7 / Lv8 is one of the Lv6 raised in place); a guard
;; of 210 per target level is kept here as well.
;; Money (kiki): STX 100% to the fee wallet (hamr-admin get-fee-wallet). HAMR 60% to the fee wallet (developer), 40% (the rest,
;; so rounding never loses a sat) to the node reward pool (hamr-node add-reward). Nothing is burned. This contract holds nothing.
;;
;; The game server keeps the materials (Lv7 / Lv8 shards, meteorite, glowstone, crystal, Heart of Thor) and the durability
;; check (>= 50%) on its ledger. It reserves them and signs a FORGE PERMIT with its voucher key - the key hamr-claim holds
;; (get-info signer), so it follows hamr-claim's time-locked key rotation and freeze. Domain "HAMR-forge-v1", bound to this
;; contract and chain: a claim voucher or wear proof can never be replayed here and a permit can never be used there.
;; The permit fixes who / hammer / route / batch / STX amount / one-time ref / expiry (unix seconds). The HAMR price is
;; computed HERE from the permit's batch, which can never be below the batch the chain is in now.
;;
;; What this contract can never do: touch anyone but the signer (tx-sender, who must call it directly), create or destroy a
;; Lv6, lower a level, move a listed hammer, change a level's parameters, mint anything, or take more than the signer sees in
;; the wallet's post-conditions. The owner (hamr-admin get-owner) can only pause new forges.

(define-constant DOMAIN 0x48414d522d666f7267652d7631) ;; "HAMR-forge-v1"
(define-constant BATCH u21)
(define-constant BATCHES u10)
(define-constant STEP-BPS u1000)            ;; +10% of the base per batch, linear
(define-constant DEV-BPS u6000)             ;; 60% developer / fee wallet, 40% nodes
(define-constant LEVEL-CAP u210)            ;; guard per target level (the real limit is hamr-hammer LV6-CAP 210, shared)
(define-constant MAX-USTX u2000000000)      ;; 2,000 STX: sanity bound on one permit's STX amount
(define-constant MAX-TTL u3600)             ;; a permit can't be valid for more than 1 hour from now
(define-constant ERR-NOT-AUTHORIZED (err u2600))
(define-constant ERR-PAUSED (err u2601))
(define-constant ERR-ROUTE (err u2602))
(define-constant ERR-PARAM (err u2603))
(define-constant ERR-USED (err u2604))
(define-constant ERR-LATE (err u2605))
(define-constant ERR-BATCH (err u2606))
(define-constant ERR-SOLD-OUT (err u2607))
(define-constant ERR-BAD-SIG (err u2608))
(define-constant ERR-FROZEN (err u2609))
(define-constant ERR-NO-HAMMER (err u2610))
(define-constant ERR-NOT-OWNER (err u2611))
(define-constant ERR-BASE (err u2612))
(define-constant ERR-NO-HAMR (err u2613))
(define-constant ERR-NO-STX (err u2614))
(define-constant ERR-DIRECT (err u2615))

(define-data-var paused bool false)
(define-data-var made7 uint u0)
(define-data-var made8 uint u0)
(define-data-var n-route (list 3 uint) (list u0 u0 u0))
(define-data-var sum-hamr uint u0)
(define-data-var sum-ustx uint u0)
(define-map used (buff 16) {who: principal, id: uint, route: uint, to: uint, batch: uint, hamr: uint, ustx: uint, height: uint, time: uint})

;; ---------- read-only ----------
;; route -> target level, required level of the hammer, HAMR base (8 decimals)
(define-read-only (route-of (r uint))
  (if (is-eq r u1) (some {to: u7, base: u6, hamr: u450000000000})
    (if (is-eq r u2) (some {to: u8, base: u7, hamr: u900000000000})
      (if (is-eq r u3) (some {to: u8, base: u6, hamr: u1500000000000}) none))))
(define-read-only (made-of (lvl uint)) (if (is-eq lvl u7) (var-get made7) (if (is-eq lvl u8) (var-get made8) u0)))
(define-read-only (batch-of (lvl uint)) (let ((b (/ (made-of lvl) BATCH))) (if (>= b BATCHES) (- BATCHES u1) b)))
(define-read-only (price-at (base uint) (b uint)) (/ (* base (+ u10000 (* STEP-BPS b))) u10000))
(define-read-only (hamr-price (route uint) (b uint)) (match (route-of route) r (some (price-at (get hamr r) b)) none))
(define-read-only (split-of (v uint)) (let ((d (/ (* v DEV-BPS) u10000))) {dev: d, node: (- v d)}))
(define-read-only (get-used (ref (buff 16))) (map-get? used ref))
(define-read-only (permit-hash (who principal) (id uint) (route uint) (batch uint) (ustx uint) (ref (buff 16)) (expiry uint))
  (sha256 (concat DOMAIN (unwrap-panic (to-consensus-buff? {chain: chain-id, contract: current-contract, who: who, id: id, route: route,
    batch: batch, ustx: ustx, ref: ref, expiry: expiry})))))
(define-read-only (get-info)
  {paused: (var-get paused), made7: (var-get made7), made8: (var-get made8), batch7: (batch-of u7), batch8: (batch-of u8),
   left7: (- LEVEL-CAP (var-get made7)), left8: (- LEVEL-CAP (var-get made8)), routes: (var-get n-route),
   hamr-now: (list (price-at u450000000000 (batch-of u7)) (price-at u900000000000 (batch-of u8)) (price-at u1500000000000 (batch-of u8))),
   sum-hamr: (var-get sum-hamr), sum-ustx: (var-get sum-ustx), batch: BATCH, batches: BATCHES, step-bps: STEP-BPS, dev-bps: DEV-BPS,
   level-cap: LEVEL-CAP, fee-to: (fee-to), now: stacks-block-time})

;; ---------- internals ----------
(define-private (fee-to) (contract-call? .hamr-admin get-fee-wallet))
(define-private (owner-now) (contract-call? .hamr-admin get-owner))
(define-private (bump (r uint) (l (list 3 uint)))
  (list (+ (unwrap-panic (element-at? l u0)) (if (is-eq r u1) u1 u0))
        (+ (unwrap-panic (element-at? l u1)) (if (is-eq r u2) u1 u0))
        (+ (unwrap-panic (element-at? l u2)) (if (is-eq r u3) u1 u0))))

;; ---------- forge ----------
(define-public (forge (id uint) (route uint) (batch uint) (ustx uint) (ref (buff 16)) (expiry uint) (sig (buff 65)))
  (let ((who tx-sender)
        (r (unwrap! (route-of route) ERR-ROUTE))
        (to (get to r))
        (ci (contract-call? .hamr-claim get-info))
        (hamr (price-at (get hamr r) batch))
        (s (split-of hamr))
        (wallet (fee-to)))
    (asserts! (is-eq contract-caller tx-sender) ERR-DIRECT)       ;; the player signs and calls this directly
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (not (get paused ci)) ERR-FROZEN)                    ;; claims frozen (key compromise drill) -> forges stop too
    (asserts! (is-eq (len ref) u16) ERR-PARAM)
    (asserts! (and (> ustx u0) (<= ustx MAX-USTX)) ERR-PARAM)
    (asserts! (<= stacks-block-time expiry) ERR-LATE)
    (asserts! (<= expiry (+ stacks-block-time MAX-TTL)) ERR-PARAM)
    (asserts! (is-none (map-get? used ref)) ERR-USED)
    (asserts! (and (>= batch (batch-of to)) (< batch BATCHES)) ERR-BATCH)
    (asserts! (< (made-of to) LEVEL-CAP) ERR-SOLD-OUT)
    (asserts! (match (secp256k1-recover? (permit-hash who id route batch ustx ref expiry) sig) pk (is-eq pk (get signer ci)) e false) ERR-BAD-SIG)
    (let ((h (unwrap! (contract-call? .hamr-hammer get-hammer id) ERR-NO-HAMMER)))
      (asserts! (is-eq (get owner h) (some who)) ERR-NOT-OWNER)
      (asserts! (is-eq (get level h) (get base r)) ERR-BASE))      ;; route 2 needs a Lv7; routes 1 / 3 a Lv6
    (asserts! (>= (stx-get-balance who) ustx) ERR-NO-STX)
    (asserts! (>= (unwrap-panic (contract-call? .hamr-token get-balance who)) hamr) ERR-NO-HAMR)
    (try! (stx-transfer? ustx who wallet))                                ;; STX 100% -> fee wallet
    (try! (contract-call? .hamr-token transfer (get dev s) who wallet none)) ;; HAMR 60% -> fee wallet (developer)
    (try! (contract-call? .hamr-node add-reward .hamr-token (get node s)))    ;; HAMR 40% -> node reward pool
    (try! (contract-call? .hamr-hammer module-raise-level id to))           ;; in place; durability + (cap(to) - cap(from))
    (if (is-eq to u7) (var-set made7 (+ (var-get made7) u1)) (var-set made8 (+ (var-get made8) u1)))
    (var-set n-route (bump route (var-get n-route)))
    (var-set sum-hamr (+ (var-get sum-hamr) hamr))
    (var-set sum-ustx (+ (var-get sum-ustx) ustx))
    (map-set used ref {who: who, id: id, route: route, to: to, batch: batch, hamr: hamr, ustx: ustx, height: stacks-block-height, time: stacks-block-time})
    (print {event: "forge", ref: ref, who: who, id: id, route: route, from: (get base r), to: to, batch: batch, hamr: hamr,
            dev: (get dev s), node: (get node s), ustx: ustx, fee-to: wallet, made: (made-of to)})
    (ok {id: id, to: to, batch: batch, hamr: hamr, ustx: ustx, made: (made-of to)})))

;; ---------- owner: pause new forges only ----------
(define-public (set-paused (on bool))
  (begin
    (asserts! (and (is-eq tx-sender (owner-now)) (is-eq contract-caller (owner-now))) ERR-NOT-AUTHORIZED)
    (print {event: "forge-paused", on: on})
    (ok (var-set paused on))))
