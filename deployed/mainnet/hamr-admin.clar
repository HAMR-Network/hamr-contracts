;; Thunder Hammer (HAMR) admin: fee wallet + extension modules, behind a public time lock.
;;
;; The owner starts as the deploying address and is read by every contract in the set from get-owner here.
;; GUARDIAN is a separate key that can CANCEL a pending proposal and freeze claims; it can never execute anything.
;;
;; 0. Owner / guardian hand-over (time-locked, same DELAY):
;;    - the owner may propose a new owner (e.g. moving to a hardware wallet); the guardian may cancel;
;;    - the guardian may propose a new owner ONLY as recovery for a lost owner key; the owner may cancel;
;;    - the owner may propose a new guardian; owner or guardian may cancel;
;;    - after eta ANYONE may execute. Every proposal prints an event and stays visible for the whole delay.
;;
;; 1. Fee wallet. Every contract in this set that pays a fee share reads get-fee-wallet from here, so there is exactly
;;    one place it can change. A change is two steps: propose-wallet records it with eta = burn-block-height + DELAY and
;;    prints an event (visible on-chain for the whole delay) -> after eta ANYONE may call execute-wallet.
;;    The owner or the guardian can cancel a pending proposal before it executes.
;;
;; 2. Extension modules ("gameplay modules"). New game modes can be added later without redeploying the core set.
;;    The owner proposes to ADD or REMOVE a module contract; same delay, same cancel, anyone executes after eta.
;;    A registered module may (each check is enforced by the target contract, not by the module):
;;      - set the durability / level of a hammer owned by the player who signed the transaction
;;        (level 1..5 only, never Lv6, never above the level's durability cap, never a listed hammer);
;;      - grant items (rename cards, chat bubble time) to a player;
;;      - burn or move only the HAMR of the player who signed (normal SIP-010 rules, as for any contract).
;;    A module can NEVER: mint HAMR or ore, change the 21,000,000 cap, the block reward / halving / difficulty, the burn
;;    rules or fee rates, move anyone else's HAMR, touch escrowed assets, or create or destroy a Lv6 hammer.
;;    The registry itself can only add or remove module addresses. Removing is the emergency switch (still delayed,
;;    so pause the module's own contract first if it is misbehaving).
;;
;; Nothing here holds assets or mints anything.

(define-constant DEPLOYER tx-sender)
(define-constant GUARDIAN 'SP2BBSG4CMYQVESNDGS4N9RSGCMX20FZP17KWNTXV) ;; @CFG guardian at deploy (cancel / freeze only)
(define-constant DELAY u1008) ;; @CFG burn blocks (~7 days on mainnet)
(define-constant ERR-NOT-AUTHORIZED (err u3000))
(define-constant ERR-NONE (err u3001))
(define-constant ERR-EARLY (err u3002))
(define-constant ERR-BAD (err u3003))
(define-constant ERR-PENDING (err u3004))
(define-constant MAX-MODULES u32)

(define-data-var owner principal DEPLOYER)
(define-data-var guardian principal GUARDIAN)
(define-data-var pending-owner (optional {who: principal, eta: uint, by-guardian: bool}) none)
(define-data-var pending-guardian (optional {who: principal, eta: uint}) none)
(define-data-var fee-wallet principal 'SP3S6089HEG5P5CT9WKX0A6T3T030GF4NTYCT64X1) ;; @CFG fee wallet at deploy
(define-data-var pending-wallet (optional {wallet: principal, eta: uint}) none)
(define-map modules principal bool)
(define-data-var module-count uint u0)
(define-map pending-module principal {on: bool, eta: uint})

(define-private (is-owner) (and (is-eq tx-sender (var-get owner)) (is-eq contract-caller (var-get owner))))
(define-private (is-guardian) (and (is-eq tx-sender (var-get guardian)) (is-eq contract-caller (var-get guardian))))
(define-read-only (get-owner) (var-get owner))
(define-read-only (get-guardian) (var-get guardian))

;; ---------- owner / guardian hand-over ----------
(define-public (propose-owner (who principal))
  (let ((eta (+ burn-block-height DELAY)) (g (is-guardian)))
    (asserts! (or (is-owner) g) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (var-get pending-owner)) ERR-PENDING)
    (asserts! (not (is-eq who (var-get guardian))) ERR-BAD) ;; owner and guardian stay two different keys
    (var-set pending-owner (some {who: who, eta: eta, by-guardian: g}))
    (print {event: "admin-propose-owner", who: who, eta: eta, by-guardian: g})
    (ok eta)))
;; the side that did NOT propose cancels (the proposer may also withdraw its own proposal)
(define-public (cancel-owner)
  (let ((p (unwrap! (var-get pending-owner) ERR-NONE)))
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (var-set pending-owner none)
    (print {event: "admin-cancel-owner", by: tx-sender})
    (ok true)))
(define-public (execute-owner)
  (let ((p (unwrap! (var-get pending-owner) ERR-NONE)))
    (asserts! (>= burn-block-height (get eta p)) ERR-EARLY)
    (var-set owner (get who p))
    (var-set pending-owner none)
    (print {event: "admin-owner", who: (get who p)})
    (ok (get who p))))
(define-public (propose-guardian (who principal))
  (let ((eta (+ burn-block-height DELAY)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (var-get pending-guardian)) ERR-PENDING)
    (asserts! (not (is-eq who (var-get owner))) ERR-BAD)
    (var-set pending-guardian (some {who: who, eta: eta}))
    (print {event: "admin-propose-guardian", who: who, eta: eta})
    (ok eta)))
(define-public (cancel-guardian)
  (begin
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (var-get pending-guardian)) ERR-NONE)
    (var-set pending-guardian none)
    (print {event: "admin-cancel-guardian", by: tx-sender})
    (ok true)))
(define-public (execute-guardian)
  (let ((p (unwrap! (var-get pending-guardian) ERR-NONE)))
    (asserts! (>= burn-block-height (get eta p)) ERR-EARLY)
    (var-set guardian (get who p))
    (var-set pending-guardian none)
    (print {event: "admin-guardian", who: (get who p)})
    (ok (get who p))))

;; ---------- fee wallet ----------
(define-read-only (get-fee-wallet) (var-get fee-wallet))
(define-public (propose-wallet (w principal))
  (let ((eta (+ burn-block-height DELAY)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (var-get pending-wallet)) ERR-PENDING)
    (var-set pending-wallet (some {wallet: w, eta: eta}))
    (print {event: "admin-propose-wallet", wallet: w, eta: eta})
    (ok eta)))
(define-public (cancel-wallet)
  (begin
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (var-get pending-wallet)) ERR-NONE)
    (var-set pending-wallet none)
    (print {event: "admin-cancel-wallet", by: tx-sender})
    (ok true)))
(define-public (execute-wallet)
  (let ((p (unwrap! (var-get pending-wallet) ERR-NONE)))
    (asserts! (>= burn-block-height (get eta p)) ERR-EARLY)
    (var-set fee-wallet (get wallet p))
    (var-set pending-wallet none)
    (print {event: "admin-wallet", wallet: (get wallet p)})
    (ok (get wallet p))))

;; ---------- modules ----------
(define-read-only (is-module (m principal)) (default-to false (map-get? modules m)))
(define-public (propose-module (m principal) (on bool))
  (let ((eta (+ burn-block-height DELAY)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq on (is-module m))) ERR-BAD)
    (asserts! (map-insert pending-module m {on: on, eta: eta}) ERR-PENDING)
    (print {event: "admin-propose-module", module: m, on: on, eta: eta})
    (ok eta)))
(define-public (cancel-module (m principal))
  (begin
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (map-delete pending-module m) ERR-NONE)
    (print {event: "admin-cancel-module", module: m, by: tx-sender})
    (ok true)))
(define-public (execute-module (m principal))
  (let ((p (unwrap! (map-get? pending-module m) ERR-NONE)))
    (asserts! (>= burn-block-height (get eta p)) ERR-EARLY)
    (map-delete pending-module m)
    (if (get on p)
      (begin (asserts! (< (var-get module-count) MAX-MODULES) ERR-BAD) (map-set modules m true) (var-set module-count (+ (var-get module-count) u1)))
      (begin (map-delete modules m) (var-set module-count (- (var-get module-count) u1))))
    (print {event: "admin-module", module: m, on: (get on p)})
    (ok (get on p))))

(define-read-only (get-admin)
  {owner: (var-get owner), guardian: (var-get guardian), deployer: DEPLOYER, delay: DELAY, pending-owner: (var-get pending-owner), pending-guardian: (var-get pending-guardian), fee-wallet: (var-get fee-wallet), pending-wallet: (var-get pending-wallet),
   module-count: (var-get module-count), now: burn-block-height})
(define-read-only (get-pending-module (m principal)) (map-get? pending-module m))

;; ---------- 3. hammer levels above Lv6 (time-locked; 2026-12-18) ----------
;; Lv1..Lv6 are fixed in the hammer contract. Higher levels need BOTH (a) their parameters (durability capacity and mining
;; multiplier, each >= the level below; Lv6 = 800 / 800) and (b) the level ceiling raised to include them. Each is a
;; proposal with the same DELAY as everything else here; owner or guardian can cancel; anyone executes after eta.
;; The ceiling can only go up (<= 12). A level's parameters can no longer change once the ceiling includes it.
;; Only a module registered above (also time-locked) can move a hammer above Lv6, and only the signer's own unlisted
;; hammer that is already Lv6 or higher (hamr-hammer.module-raise-level).
(define-constant BASE-MAX-LEVEL u6)
(define-constant EXT-MAX-LEVEL u12)  ;; hard ceiling of the ceiling (at least 8 was asked for; 12 = fixed safe value)
(define-constant LV6-CAP-DUR u800)    ;; Lv6 durability capacity in hamr-hammer (fixed table)
(define-constant LV6-MULT u800)       ;; Lv6 multiplier in hamr-hammer (fixed table, 8x)
(define-constant EXT-MAX-CAP u20000)  ;; bound on a level's durability capacity
(define-constant EXT-MAX-MULT u20000) ;; bound on a level's multiplier (200x)
(define-data-var max-level uint BASE-MAX-LEVEL)
(define-map level-params uint {mult: uint, cap: uint})
(define-map pending-level uint {mult: uint, cap: uint, eta: uint})
(define-data-var pending-max (optional {level: uint, eta: uint}) none)
(define-read-only (get-max-level) (var-get max-level))
;; parameters of an ENABLED level above 6 (none for Lv1..Lv6 and for any level above the ceiling)
(define-read-only (get-level-params (l uint)) (if (and (> l BASE-MAX-LEVEL) (<= l (var-get max-level))) (map-get? level-params l) none))
(define-read-only (get-level-ext)
  {max-level: (var-get max-level), base: BASE-MAX-LEVEL, limit: EXT-MAX-LEVEL, delay: DELAY, pending-max: (var-get pending-max),
   levels: (map level-ext-row (list u7 u8 u9 u10 u11 u12))})
(define-private (level-ext-row (l uint)) {level: l, params: (map-get? level-params l), pending: (map-get? pending-level l), enabled: (<= l (var-get max-level))})
(define-private (below-params (l uint))
  (if (is-eq l (+ BASE-MAX-LEVEL u1)) (some {mult: LV6-MULT, cap: LV6-CAP-DUR}) (map-get? level-params (- l u1))))
(define-public (propose-level-params (l uint) (mult uint) (cap uint))
  (let ((eta (+ burn-block-height DELAY)) (b (unwrap! (below-params l) ERR-BAD)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (> l BASE-MAX-LEVEL) (<= l EXT-MAX-LEVEL) (> l (var-get max-level))) ERR-BAD)
    (asserts! (and (>= mult (get mult b)) (>= cap (get cap b)) (<= mult EXT-MAX-MULT) (<= cap EXT-MAX-CAP)) ERR-BAD)
    (asserts! (map-insert pending-level l {mult: mult, cap: cap, eta: eta}) ERR-PENDING)
    (print {event: "admin-propose-level-params", level: l, mult: mult, cap: cap, eta: eta})
    (ok eta)))
(define-public (cancel-level-params (l uint))
  (begin
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (map-delete pending-level l) ERR-NONE)
    (print {event: "admin-cancel-level-params", level: l, by: tx-sender})
    (ok true)))
(define-public (execute-level-params (l uint))
  (let ((p (unwrap! (map-get? pending-level l) ERR-NONE)) (b (unwrap! (below-params l) ERR-BAD)))
    (asserts! (>= burn-block-height (get eta p)) ERR-EARLY)
    (asserts! (> l (var-get max-level)) ERR-BAD) ;; frozen once enabled
    (asserts! (and (>= (get mult p) (get mult b)) (>= (get cap p) (get cap b))) ERR-BAD) ;; still above the level below
    (asserts! (match (map-get? level-params (+ l u1)) up (and (<= (get mult p) (get mult up)) (<= (get cap p) (get cap up))) true) ERR-BAD)
    (map-delete pending-level l)
    (map-set level-params l {mult: (get mult p), cap: (get cap p)})
    (print {event: "admin-level-params", level: l, mult: (get mult p), cap: (get cap p)})
    (ok l)))
(define-private (has-params-upto (l uint) (acc {n: uint, ok: bool}))
  (if (and (> l BASE-MAX-LEVEL) (<= l (get n acc))) (merge acc {ok: (and (get ok acc) (is-some (map-get? level-params l)))}) acc))
(define-public (propose-max-level (n uint))
  (let ((eta (+ burn-block-height DELAY)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (> n (var-get max-level)) (<= n EXT-MAX-LEVEL)) ERR-BAD)
    (asserts! (is-none (var-get pending-max)) ERR-PENDING)
    (var-set pending-max (some {level: n, eta: eta}))
    (print {event: "admin-propose-max-level", level: n, eta: eta})
    (ok eta)))
(define-public (cancel-max-level)
  (begin
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (var-get pending-max)) ERR-NONE)
    (var-set pending-max none)
    (print {event: "admin-cancel-max-level", by: tx-sender})
    (ok true)))
(define-public (execute-max-level)
  (let ((p (unwrap! (var-get pending-max) ERR-NONE)) (n (get level p)))
    (asserts! (>= burn-block-height (get eta p)) ERR-EARLY)
    (asserts! (> n (var-get max-level)) ERR-BAD) ;; never down
    (asserts! (get ok (fold has-params-upto (list u7 u8 u9 u10 u11 u12) {n: n, ok: true})) ERR-BAD)
    (var-set max-level n)
    (var-set pending-max none)
    (print {event: "admin-max-level", level: n})
    (ok n)))

;; ---------- 4. hammer NFT: wallet picture (token-uri base) and external transfer (time-locked; both OFF at deploy) ----------
(define-data-var nft-uri (optional (string-ascii 200)) none)
(define-data-var nft-transfer bool false)
(define-data-var pending-nft-uri (optional {uri: (optional (string-ascii 200)), eta: uint}) none)
(define-data-var pending-nft-transfer (optional {on: bool, eta: uint}) none)
(define-read-only (get-nft-uri) (var-get nft-uri))
(define-read-only (nft-transfer-on) (var-get nft-transfer))
(define-read-only (get-nft-ext) {uri: (var-get nft-uri), transfer: (var-get nft-transfer), pending-uri: (var-get pending-nft-uri), pending-transfer: (var-get pending-nft-transfer), delay: DELAY})
(define-public (propose-nft-uri (uri (optional (string-ascii 200))))
  (let ((eta (+ burn-block-height DELAY)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (var-get pending-nft-uri)) ERR-PENDING)
    (var-set pending-nft-uri (some {uri: uri, eta: eta}))
    (print {event: "admin-propose-nft-uri", uri: uri, eta: eta})
    (ok eta)))
(define-public (cancel-nft-uri)
  (begin
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (var-get pending-nft-uri)) ERR-NONE)
    (var-set pending-nft-uri none)
    (print {event: "admin-cancel-nft-uri", by: tx-sender})
    (ok true)))
(define-public (execute-nft-uri)
  (let ((p (unwrap! (var-get pending-nft-uri) ERR-NONE)))
    (asserts! (>= burn-block-height (get eta p)) ERR-EARLY)
    (var-set nft-uri (get uri p))
    (var-set pending-nft-uri none)
    (print {event: "admin-nft-uri", uri: (get uri p)})
    (ok true)))
(define-public (propose-nft-transfer (on bool))
  (let ((eta (+ burn-block-height DELAY)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq on (var-get nft-transfer))) ERR-BAD)
    (asserts! (is-none (var-get pending-nft-transfer)) ERR-PENDING)
    (var-set pending-nft-transfer (some {on: on, eta: eta}))
    (print {event: "admin-propose-nft-transfer", on: on, eta: eta})
    (ok eta)))
(define-public (cancel-nft-transfer)
  (begin
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (var-get pending-nft-transfer)) ERR-NONE)
    (var-set pending-nft-transfer none)
    (print {event: "admin-cancel-nft-transfer", by: tx-sender})
    (ok true)))
(define-public (execute-nft-transfer)
  (let ((p (unwrap! (var-get pending-nft-transfer) ERR-NONE)))
    (asserts! (>= burn-block-height (get eta p)) ERR-EARLY)
    (var-set nft-transfer (get on p))
    (var-set pending-nft-transfer none)
    (print {event: "admin-nft-transfer", on: (get on p)})
    (ok (get on p))))
