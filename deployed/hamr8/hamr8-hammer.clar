;; Thunder Hammer hammers, v5b (hamr8-hammer), testnet, 2026-12-13. Same as hamr6-hammer except the Lv6 rule
;; (2026-12-13): every Lv6 records who fused it (fused-by). fuse-lv6 is refused (u1828) while the caller
;; holds (listed ones included) a Lv6 that the caller fused. Sell / trade it away and you may fuse again (the 7-day
;; cooldown still applies). Bought Lv6 (fused by someone else) never block fusing; buying / bidding Lv6 is unlimited
;; (only the 20-hammer cap). No lifetime limit.
;; Same rules as hamr5-hammer (multi-hammer, equip, durability, repair, forging, resale, skins) plus:
;;  * Lv6 (Thor hammer): 8x hash power, durability 800, server-wide hard cap 210, can never be bought or upgraded into;
;;    only made by fuse-lv6: N Lv5 hammers (each >= 50% durability) + M thunder ore + F HAMR (50% burned, 50% dev),
;;    once per address per D days. Defaults N=3, M=10, F=3,000 HAMR, D=7. The owner may only RAISE N, M, F, D.
;;    No success rate: fusion always succeeds. All inputs are destroyed (hammers burned, ore burned, 50% HAMR burned).
;;  * Ore recipes: forging and repairing also burn ore (hamr8-ore). Repair without ore costs 2x HAMR (all burned) so a
;;    broken hammer can never get stuck; there is no way to pay for ore with STX or buy ore from the project.
;;  * Random affixes: every FORGED or FUSED hammer gets 1-2 affixes (crit / durability / raid / vein / repair discount,
;;    tier I or II). The roll uses the id-header-hash of the Stacks block that contains the forging tx, which nobody knows
;;    when the tx is sent, so it can't be predicted or retried (it is revealed one Stacks block later). Affixes belong to
;;    the hammer and move with it on resale. Claimed, bought (new Lv1), imported and upgraded hammers have no affixes.
;;  * Buy orders (bids): a buyer escrows HAMR for "a hammer of level L [with affix K tier >= T]"; any owner of a
;;    matching hammer fills it directly; the buyer can cancel any time and gets the full escrow back (never paused).
;;    Fee = the resale rule (5% of the price, 100% burned).
;; Import: hamr5-hammer hammers with id <= IMPORT-MAX-ID (the snapshot) are copied 1:1 (owner, level, durability,
;;   equipped) by anyone via import-old / import-many; each old id once; the owner can close the window (seal-import).
;;   Accounts whose hamr2 hammer was never imported into hamr5 import it here on first use (import-legacy / on-mine).
;;   Skins owned on hamr5-hammer (incl. hamr3-skins) count as owned here. Nothing on hamr5/hamr2 is touched.
;; The owner can never move, burn, re-level or repair anyone's hammer and can't touch escrowed HAMR.
;; Security review 2026-12-13: the hamr2 legacy import (import-legacy / first mine) also closes with seal-import,
;; so after the seal no hammer can enter this contract from an older contract (an un-paused hamr2-hammer could
;; otherwise be used to bring in levels bought there).

;; impl-trait omitted on testnet (no canonical trait deployed); restore for mainnet
(define-constant OWNER tx-sender)
(define-constant MAX-LEVEL u6)
(define-constant FORGE-MAX u4)                ;; forge Lv1..Lv4 pairs; Lv6 only by fuse-lv6
(define-constant MAX-HAMMERS u20)
(define-constant LV6-CAP u210)                ;; hard cap, can never change
(define-constant LOW-PCT u20)
(define-constant REPAIR-BPS u500)
(define-constant REPAIR-MIN u10000000)        ;; 0.1 HAMR
(define-constant DAY-BLOCKS u144)
(define-constant TRADE-FEE-BPS u500)          ;; 5% resale fee, 100% burned
(define-constant MAX-PRICE u1000000000000)    ;; 10,000 HAMR
(define-constant MAX-STX-PRICE u1000000000)
(define-constant IMPORT-MAX-ID u64) ;; @SNAP hamr5-hammer last-id at the snapshot

(define-constant ERR-NOT-AUTHORIZED (err u1800))
(define-constant ERR-PAUSED (err u1801))
(define-constant ERR-NO-HAMMER (err u1802))
(define-constant ERR-NOT-OWNER (err u1803))
(define-constant ERR-MAX-LEVEL (err u1804))
(define-constant ERR-PRICE-CHANGED (err u1805))
(define-constant ERR-CLAIMED (err u1806))
(define-constant ERR-NO-REFERRER (err u1807))
(define-constant ERR-TOO-MANY (err u1808))
(define-constant ERR-BROKEN (err u1809))
(define-constant ERR-FULL (err u1810))
(define-constant ERR-FORGE (err u1811))
(define-constant ERR-LISTED (err u1812))
(define-constant ERR-NOT-LISTED (err u1813))
(define-constant ERR-BUY-SELF (err u1814))
(define-constant ERR-BAD-PARAM (err u1815))
(define-constant ERR-NO-SKIN (err u1816))
(define-constant ERR-SKIN-OWNED (err u1817))
(define-constant ERR-NOTHING-TO-IMPORT (err u1818))
(define-constant ERR-SOULBOUND (err u1819))
(define-constant ERR-LV6-CAP (err u1820))
(define-constant ERR-LV6-COOLDOWN (err u1821))
(define-constant ERR-LV6-INPUT (err u1822))       ;; wrong count / not Lv5 / durability < 50%
(define-constant ERR-NO-ORE (err u1823))
(define-constant ERR-ONLY-UP (err u1824))
(define-constant ERR-SEALED (err u1825))
(define-constant ERR-NO-BID (err u1826))
(define-constant ERR-BID-MISMATCH (err u1827))
(define-constant ERR-LV6-OWN-HELD (err u1828))  ;; caller still holds a Lv6 they fused

(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
(define-data-var paused bool false)
(define-data-var import-sealed bool false)

(define-non-fungible-token hammer uint)
(define-data-var last-id uint u0)
(define-data-var live uint u0)
(define-data-var forged uint u0)
(define-data-var repaired uint u0)
(define-data-var lv6-minted uint u0)
;; rolls = gets affixes (forged / fused); applied = durability affix already added to dur
(define-map hammers uint {level: uint, dur: uint, born: uint, rolls: bool, applied: bool})
(define-map owned principal (list 20 uint))
(define-map equipped principal uint)
(define-map claimed principal bool)
(define-map claimed-at principal uint)
(define-map imported-old uint uint)           ;; hamr5 id -> new id
(define-map legacy principal bool)            ;; hamr2 hammer imported here
(define-map yield {id: uint, day: uint} uint)
(define-map listing uint {seller: principal, price: uint, in-stx: bool})
(define-map last-fuse principal uint)         ;; day of the last Lv6 fusion
(define-map fused-by uint principal)          ;; Lv6 id -> who fused it

(define-map multiplier uint uint)
(map-set multiplier u1 u100) (map-set multiplier u2 u150) (map-set multiplier u3 u200) (map-set multiplier u4 u300) (map-set multiplier u5 u500) (map-set multiplier u6 u800)
(define-map capacity uint uint)
(map-set capacity u1 u100) (map-set capacity u2 u150) (map-set capacity u3 u200) (map-set capacity u4 u300) (map-set capacity u5 u500) (map-set capacity u6 u800)
(define-map price-mine uint uint)
(map-set price-mine u2 u10000000000) (map-set price-mine u3 u30000000000) (map-set price-mine u4 u100000000000) (map-set price-mine u5 u300000000000)
(define-map price-stx uint uint)
(map-set price-stx u2 u10000000) (map-set price-stx u3 u30000000) (map-set price-stx u4 u100000000) (map-set price-stx u5 u300000000)
(define-data-var new-price uint u3000000000)  ;; new Lv1 hammer: 30 HAMR (no affixes)
(define-map skin-price uint uint)
(map-set skin-price u1 u1200000000) (map-set skin-price u2 u1200000000) (map-set skin-price u3 u2000000000) (map-set skin-price u4 u3000000000)
(define-map skin-owned {who: principal, skin: uint} bool)
(define-map active-skin principal uint)
(define-data-var burned-total uint u0)
(define-data-var dev-total uint u0)
(define-data-var ore-burned uint u0)

;; ore recipes (whole ore units): forge from level L (pair of L -> L+1); repair of a level-L hammer
(define-map forge-ore uint {iron: uint, gold: uint, crystal: uint, thunder: uint})
(map-set forge-ore u1 {iron: u3, gold: u0, crystal: u0, thunder: u0})
(map-set forge-ore u2 {iron: u5, gold: u2, crystal: u0, thunder: u0})
(map-set forge-ore u3 {iron: u8, gold: u4, crystal: u1, thunder: u0})
(map-set forge-ore u4 {iron: u12, gold: u6, crystal: u3, thunder: u0})
(define-map repair-ore uint {iron: uint, gold: uint, crystal: uint, thunder: uint})
(map-set repair-ore u1 {iron: u1, gold: u0, crystal: u0, thunder: u0})
(map-set repair-ore u2 {iron: u1, gold: u0, crystal: u0, thunder: u0})
(map-set repair-ore u3 {iron: u2, gold: u0, crystal: u0, thunder: u0})
(map-set repair-ore u4 {iron: u2, gold: u1, crystal: u0, thunder: u0})
(map-set repair-ore u5 {iron: u3, gold: u1, crystal: u0, thunder: u0})
(map-set repair-ore u6 {iron: u4, gold: u2, crystal: u1, thunder: u0})

;; Lv6 fusion parameters (owner may only raise them)
(define-data-var lv6-need uint u3)
(define-data-var lv6-thunder uint u10)
(define-data-var lv6-fee uint u300000000000)   ;; 3,000 HAMR
(define-data-var lv6-cool-days uint u7)

;; hammer bids (buy orders, HAMR escrowed here)
(define-data-var last-bid uint u0)
(define-map bids uint {buyer: principal, level: uint, kind: uint, tier: uint, price: uint, created: uint})
(define-data-var bid-escrow uint u0)
;; per-buyer bid index (append-only; read-only helper for the App)
(define-map bidder-n principal uint)
(define-map bidder-id {who: principal, i: uint} uint)
(define-constant IDX20 (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19))

;; ---------- SIP-009 (direct transfer disabled: resale only through the market functions so the 5% fee applies) ----------
(define-read-only (get-last-token-id) (ok (var-get last-id)))
(define-read-only (get-token-uri (id uint)) (ok none))
(define-read-only (get-owner (id uint)) (ok (nft-get-owner? hammer id)))
(define-public (transfer (id uint) (sender principal) (recipient principal)) ERR-SOULBOUND)

;; ---------- affixes ----------
;; kinds: 1 crit (bps chance the block share is paid again from the game pool), 2 durability (+% capacity),
;;        3 raid (+ points of steal chance), 4 vein (+% target on vein grabs), 5 repair (-% HAMR repair fee)
(define-read-only (affix-value (kind uint) (tier uint))
  (if (is-eq kind u1) (if (is-eq tier u2) u200 u100)
    (if (is-eq kind u2) (if (is-eq tier u2) u20 u10)
      (if (is-eq kind u3) (if (is-eq tier u2) u3 u2)
        (if (is-eq kind u4) (if (is-eq tier u2) u20 u10)
          (if (is-eq kind u5) (if (is-eq tier u2) u20 u10) u0))))))
(define-private (byte-at (s (buff 32)) (i uint)) (buff-to-uint-be (unwrap-panic (element-at? s i))))
(define-read-only (affix-seed (id uint))
  (match (map-get? hammers id) h
    (if (and (get rolls h) (< (get born h) stacks-block-height))
      (match (get-stacks-block-info? id-header-hash (get born h)) hh
        (some (sha256 (concat hh (unwrap-panic (to-consensus-buff? id)))))
        none)
      none)
    none))
;; n = 0 (no affix / not revealed yet), 1 or 2
(define-read-only (get-affixes (id uint))
  (match (affix-seed id) s
    (let ((n (if (< (mod (byte-at s u0) u100) u30) u2 u1))
          (k1 (+ u1 (mod (byte-at s u1) u5)))
          (t1 (if (< (mod (byte-at s u2) u100) u25) u2 u1))
          (k2r (+ u1 (mod (byte-at s u3) u5)))
          (k2 (if (is-eq k2r k1) (+ u1 (mod k1 u5)) k2r))
          (t2 (if (< (mod (byte-at s u4) u100) u25) u2 u1)))
      {n: n, pending: false, a1: {kind: k1, tier: t1}, a2: (if (is-eq n u2) {kind: k2, tier: t2} {kind: u0, tier: u0})})
    {n: u0, pending: (match (map-get? hammers id) h (get rolls h) false), a1: {kind: u0, tier: u0}, a2: {kind: u0, tier: u0}}))
(define-read-only (affix-bonus (id uint) (kind uint))
  (let ((a (get-affixes id)))
    (+ (if (is-eq (get kind (get a1 a)) kind) (affix-value kind (get tier (get a1 a))) u0)
       (if (is-eq (get kind (get a2 a)) kind) (affix-value kind (get tier (get a2 a))) u0))))
(define-read-only (affix-tier (id uint) (kind uint))
  (let ((a (get-affixes id)))
    (if (is-eq (get kind (get a1 a)) kind) (get tier (get a1 a)) (if (is-eq (get kind (get a2 a)) kind) (get tier (get a2 a)) u0))))

;; ---------- read-only ----------
(define-read-only (get-day) (/ burn-block-height DAY-BLOCKS))
(define-read-only (cap-of (lvl uint)) (default-to u0 (map-get? capacity lvl)))
;; effective capacity / durability (durability affix counted once revealed, even before it is written)
(define-read-only (hammer-cap (id uint))
  (match (map-get? hammers id) h (/ (* (cap-of (get level h)) (+ u100 (affix-bonus id u2))) u100) u0))
(define-private (pending-bonus (id uint) (h {level: uint, dur: uint, born: uint, rolls: bool, applied: bool}))
  (if (and (get rolls h) (not (get applied h))) (- (hammer-cap id) (cap-of (get level h))) u0))
(define-read-only (hammer-dur (id uint))
  (match (map-get? hammers id) h (+ (get dur h) (pending-bonus id h)) u0))
(define-read-only (get-hammer (id uint))
  (match (map-get? hammers id) h
    (some {id: id, level: (get level h), dur: (hammer-dur id), cap: (hammer-cap id), born: (get born h), owner: (nft-get-owner? hammer id),
           low: (< (* (hammer-dur id) u100) (* (hammer-cap id) LOW-PCT)), listing: (map-get? listing id),
           affixes: (get-affixes id), repair-fee: (repair-fee id), avg-daily: (avg-daily id)})
    none))
(define-read-only (get-owned (who principal)) (default-to (list) (map-get? owned who)))
(define-read-only (get-fused-by (id uint)) (map-get? fused-by id))
(define-private (own-lv6-step (id uint) (st {who: principal, hit: bool}))
  (if (get hit st) st (merge st {hit: (is-eq (map-get? fused-by id) (some (get who st)))})))
;; does `who` currently hold (listed ones included) a Lv6 that `who` fused
(define-read-only (holds-own-lv6 (who principal)) (get hit (fold own-lv6-step (get-owned who) {who: who, hit: false})))
(define-read-only (get-hammers (who principal)) (map get-hammer (get-owned who)))
(define-read-only (get-equipped (who principal)) (map-get? equipped who))
(define-private (hamr2-level (who principal)) (contract-call? .hamr2-hammer get-level who))
(define-read-only (can-legacy (who principal))
  (and (not (var-get import-sealed)) (contract-call? .hamr5-hammer can-import who) (is-none (map-get? legacy who)) (is-none (map-get? equipped who))))
(define-read-only (get-level (who principal))
  (match (map-get? equipped who) id (default-to u0 (get level (map-get? hammers id)))
    (if (can-legacy who) (hamr2-level who) u0)))
(define-read-only (get-multiplier (who principal)) (default-to u100 (map-get? multiplier (get-level who))))
;; affix bonuses of the equipped hammer (hamr8-core reads raid / vein bonuses)
(define-read-only (get-bonus (who principal))
  (match (map-get? equipped who) id
    {crit: (affix-bonus id u1), dur: (affix-bonus id u2), steal: (affix-bonus id u3), vein: (affix-bonus id u4), repair: (affix-bonus id u5)}
    {crit: u0, dur: u0, steal: u0, vein: u0, repair: u0}))
(define-read-only (get-claimed-at (who principal)) (map-get? claimed-at who))
(define-private (day-yield (k uint) (acc {id: uint, d: uint, s: uint}))
  (if (>= (get d acc) k)
    (merge acc {s: (+ (get s acc) (default-to u0 (map-get? yield {id: (get id acc), day: (- (get d acc) k)})))})
    acc))
(define-read-only (avg-daily (id uint))
  (/ (get s (fold day-yield (list u0 u1 u2 u3 u4 u5 u6) {id: id, d: (get-day), s: u0})) u7))
(define-read-only (repair-fee (id uint))
  (let ((f0 (/ (* (avg-daily id) REPAIR-BPS) u10000))
        (f (/ (* f0 (- u100 (affix-bonus id u5))) u100)))
    (if (< f REPAIR-MIN) REPAIR-MIN f)))
(define-read-only (forge-fee (lvl uint)) (/ (default-to u0 (map-get? price-mine (+ lvl u1))) u2))
(define-read-only (get-recipes)
  {forge: (list (map-get? forge-ore u1) (map-get? forge-ore u2) (map-get? forge-ore u3) (map-get? forge-ore u4)),
   forge-fee: (list (forge-fee u1) (forge-fee u2) (forge-fee u3) (forge-fee u4)),
   repair: (list (map-get? repair-ore u1) (map-get? repair-ore u2) (map-get? repair-ore u3) (map-get? repair-ore u4) (map-get? repair-ore u5) (map-get? repair-ore u6)),
   lv6: (get-lv6-info)})
(define-read-only (get-lv6-info)
  {need: (var-get lv6-need), thunder: (var-get lv6-thunder), fee: (var-get lv6-fee), cool-days: (var-get lv6-cool-days),
   cap: LV6-CAP, minted: (var-get lv6-minted), min-dur-pct: u50, one-own-at-a-time: true})
(define-read-only (lv6-ready-day (who principal))
  (match (map-get? last-fuse who) d (+ d (var-get lv6-cool-days)) u0))
(define-read-only (get-skin (who principal))
  (match (map-get? active-skin who) s s (contract-call? .hamr5-hammer get-skin who)))
(define-read-only (has-skin (who principal) (skin uint))
  (or (is-some (map-get? skin-owned {who: who, skin: skin})) (contract-call? .hamr5-hammer has-skin who skin)))
(define-read-only (get-dev-wallet) (contract-call? .hamr8-burner get-dev-wallet))
(define-read-only (get-level-table) (map level-row (list u1 u2 u3 u4 u5 u6)))
(define-private (level-row (l uint))
  {level: l, mult: (default-to u0 (map-get? multiplier l)), cap: (cap-of l), mine: (default-to u0 (map-get? price-mine l)),
   stx: (default-to u0 (map-get? price-stx l)), forge: (if (and (> l u1) (<= l u5)) (forge-fee (- l u1)) u0)})
(define-read-only (get-skin-table) (map skin-row (list u1 u2 u3 u4 u5 u6 u7 u8)))
(define-private (skin-row (s uint)) {skin: s, hamr: (default-to u0 (map-get? skin-price s))})
(define-read-only (get-config)
  {paused: (var-get paused), new-price: (var-get new-price), low-pct: LOW-PCT, repair-bps: REPAIR-BPS, repair-min: REPAIR-MIN,
   trade-fee-bps: TRADE-FEE-BPS, max-hammers: MAX-HAMMERS, last-id: (var-get last-id), live: (var-get live), forged: (var-get forged),
   repaired: (var-get repaired), burned: (var-get burned-total), dev: (var-get dev-total), ore-burned: (var-get ore-burned),
   dev-wallet: (get-dev-wallet), day: (get-day), import-max-id: IMPORT-MAX-ID, import-sealed: (var-get import-sealed),
   last-bid: (var-get last-bid), bid-escrow: (var-get bid-escrow)})
(define-read-only (get-listing (id uint))
  (match (map-get? listing id) l (some (merge l {id: id, level: (default-to u0 (get level (map-get? hammers id))), affixes: (get-affixes id)})) none))
(define-read-only (get-bid (id uint)) (match (map-get? bids id) b (some (merge b {id: id})) none))
;; hammers `who` currently has listed for sale
(define-private (listed-step (id uint) (acc (list 20 uint))) (if (is-some (map-get? listing id)) (unwrap-panic (as-max-len? (append acc id) u20)) acc))
(define-read-only (get-my-listings (who principal)) (fold listed-step (get-owned who) (list)))
;; `who`'s bids, 20 per page from index `start`; bid is none once filled / cancelled
(define-private (bid-row (k uint) (acc {who: principal, start: uint, out: (list 20 {i: uint, id: uint, bid: (optional {buyer: principal, level: uint, kind: uint, tier: uint, price: uint, created: uint})})}))
  (let ((i (+ (get start acc) k)))
    (match (map-get? bidder-id {who: (get who acc), i: i}) id
      (merge acc {out: (unwrap-panic (as-max-len? (append (get out acc) {i: i, id: id, bid: (map-get? bids id)}) u20))})
      acc)))
(define-read-only (get-my-bids (who principal) (start uint))
  {count: (default-to u0 (map-get? bidder-n who)), rows: (get out (fold bid-row IDX20 {who: who, start: start, out: (list)}))})
(define-read-only (get-imported (old-id uint)) (map-get? imported-old old-id))
;; does hammer `id` satisfy bid `b`
(define-read-only (bid-match (bid-id uint) (id uint))
  (match (map-get? bids bid-id) b
    (match (map-get? hammers id) h
      (and (is-eq (get level h) (get level b))
           (or (is-eq (get kind b) u0) (>= (affix-tier id (get kind b)) (get tier b))))
      false)
    false))

;; ---------- internals ----------
(define-private (owner-of (id uint)) (nft-get-owner? hammer id))
(define-private (add-owned (who principal) (id uint))
  (begin
    (map-set owned who (unwrap! (as-max-len? (append (get-owned who) id) u20) ERR-TOO-MANY))
    (ok true)))
(define-data-var filter-id uint u0)
(define-private (not-id (x uint)) (not (is-eq x (var-get filter-id))))
(define-private (drop-owned (who principal) (id uint))
  (begin
    (var-set filter-id id)
    (map-set owned who (filter not-id (get-owned who)))
    (if (is-eq (map-get? equipped who) (some id)) (map-delete equipped who) true)
    true))
(define-private (mint-hammer (who principal) (lvl uint) (dur uint) (rolls bool))
  (let ((id (+ (var-get last-id) u1)))
    (try! (nft-mint? hammer id who))
    (var-set last-id id)
    (var-set live (+ (var-get live) u1))
    (map-set hammers id {level: lvl, dur: dur, born: stacks-block-height, rolls: rolls, applied: false})
    (try! (add-owned who id))
    (if (is-none (map-get? equipped who)) (map-set equipped who id) true)
    (map-insert claimed-at who stacks-block-height)
    (ok id)))
(define-private (burn-hammer (who principal) (id uint))
  (begin
    (try! (nft-burn? hammer id who))
    (map-delete hammers id)
    (drop-owned who id)
    (var-set live (- (var-get live) u1))
    (ok true)))
;; writes a revealed durability affix into dur once
(define-private (settle-affix (id uint))
  (match (map-get? hammers id) h
    (let ((b (pending-bonus id h)))
      (if (and (get rolls h) (not (get applied h)) (is-some (affix-seed id)))
        (begin (map-set hammers id (merge h {dur: (+ (get dur h) b), applied: true})) true)
        true))
    true))
(define-private (pay-hamr-split (amt uint))
  (let ((dev (/ amt u2)) (burn (- amt (/ amt u2))))
    (if (> burn u0) (try! (contract-call? .hamr8-token burn burn)) true)
    (if (> dev u0) (try! (contract-call? .hamr8-token transfer dev tx-sender (get-dev-wallet) none)) true)
    (var-set burned-total (+ (var-get burned-total) burn))
    (var-set dev-total (+ (var-get dev-total) dev))
    (ok {burned: burn, dev: dev})))
(define-private (pay-stx-split (amt uint))
  (let ((dev (/ amt u2)) (res (- amt (/ amt u2))))
    (if (> res u0) (begin (try! (contract-call? .hamr8-burner deposit-reserve res)) true) true)
    (if (> dev u0) (try! (stx-transfer? dev tx-sender (get-dev-wallet))) true)
    (ok {reserve: res, dev: dev})))
(define-private (burn-ore1 (kind uint) (amt uint))
  (if (is-eq amt u0) (ok true)
    (begin
      (asserts! (>= (contract-call? .hamr8-ore balance-of tx-sender kind) amt) ERR-NO-ORE)
      (var-set ore-burned (+ (var-get ore-burned) amt))
      (contract-call? .hamr8-ore burn kind amt))))
(define-private (burn-ore (r {iron: uint, gold: uint, crystal: uint, thunder: uint}))
  (begin
    (try! (burn-ore1 u1 (get iron r)))
    (try! (burn-ore1 u2 (get gold r)))
    (try! (burn-ore1 u3 (get crystal r)))
    (burn-ore1 u4 (get thunder r))))
(define-private (own-hammer (who principal) (id uint))
  (begin
    (asserts! (is-eq (owner-of id) (some who)) ERR-NOT-OWNER)
    (ok (unwrap! (map-get? hammers id) ERR-NO-HAMMER))))

;; ---------- import ----------
;; hamr5-hammer -> here, by old id (owner, level, durability, equipped copied as they are on hamr5 now)
(define-private (import-old-inner (old uint))
  (let ((o (unwrap! (contract-call? .hamr5-hammer get-hammer old) ERR-NOTHING-TO-IMPORT))
        (who (unwrap! (get owner o) ERR-NOTHING-TO-IMPORT))
        (lvl (get level o))
        (dur (if (> (get dur o) (cap-of lvl)) (cap-of lvl) (get dur o))))
    (asserts! (not (var-get import-sealed)) ERR-SEALED)
    (asserts! (and (> old u0) (<= old IMPORT-MAX-ID)) ERR-NOTHING-TO-IMPORT)
    (asserts! (is-none (map-get? imported-old old)) ERR-NOTHING-TO-IMPORT)
    (let ((id (try! (mint-hammer who lvl dur false))))
      (map-set imported-old old id)
      (map-set claimed who true)
      (match (contract-call? .hamr5-hammer get-claimed-at who) c (map-set claimed-at who c) true)
      (if (is-eq (contract-call? .hamr5-hammer get-equipped who) (some old)) (map-set equipped who id) true)
      (print {event: "hammer-import", who: who, from-id: old, id: id, level: lvl, dur: dur})
      (ok id))))
(define-public (import-old (old uint)) (import-old-inner old))
(define-private (import-step (old uint) (n uint)) (match (import-old-inner old) ok-id (+ n u1) e n))
(define-public (import-many (olds (list 50 uint))) (ok (fold import-step olds u0)))
(define-public (seal-import)
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "import-sealed"}) (ok (var-set import-sealed true))))
;; hamr2 hammer that was never imported into hamr5 (no payment, nothing moved)
(define-private (legacy-inner (who principal))
  (let ((info (contract-call? .hamr2-hammer get-hammer-info who)))
    (asserts! (can-legacy who) ERR-NOTHING-TO-IMPORT)
    (map-set legacy who true)
    (map-set claimed who true)
    (let ((id (try! (mint-hammer who (get level info) (cap-of (get level info)) false))))
      (map-set claimed-at who (default-to stacks-block-height (contract-call? .hamr2-hammer get-claimed-at who)))
      (print {event: "hammer-import-legacy", who: who, id: id, level: (get level info)})
      (ok id))))
(define-public (import-legacy (who principal)) (legacy-inner who))

;; ---------- player actions ----------
(define-public (claim)
  (begin
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (contract-call? .mine-referral is-member tx-sender) ERR-NO-REFERRER)
    (asserts! (not (can-legacy tx-sender)) ERR-CLAIMED)
    (asserts! (is-none (contract-call? .hamr5-hammer get-claimed-at tx-sender)) ERR-CLAIMED)
    (asserts! (map-insert claimed tx-sender true) ERR-CLAIMED)
    (let ((id (try! (mint-hammer tx-sender u1 (cap-of u1) false))))
      (print {event: "hammer-claim", who: tx-sender, id: id})
      (ok id))))

(define-public (buy-hammer (max-price uint))
  (let ((price (var-get new-price)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (contract-call? .mine-referral is-member tx-sender) ERR-NO-REFERRER)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (let ((sp (try! (pay-hamr-split price))) (id (try! (mint-hammer tx-sender u1 (cap-of u1) false))))
      (print {event: "hammer-buy-new", who: tx-sender, id: id, paid: price, burned: (get burned sp), dev: (get dev sp)})
      (ok {id: id, paid: price, burned: (get burned sp), dev: (get dev sp)}))))

(define-private (level-up (id uint) (h {level: uint, dur: uint, born: uint, rolls: bool, applied: bool}))
  (let ((nl (+ (get level h) u1)))
    (map-set hammers id (merge h {level: nl, dur: (+ (get dur h) (- (cap-of nl) (cap-of (get level h))))}))
    nl))

;; upgrades stop at Lv5 (there is no Lv6 price): Lv6 only by fuse-lv6
(define-public (upgrade-with-hamr (id uint) (max-price uint))
  (let ((h (try! (own-hammer tx-sender id)))
        (price (unwrap! (map-get? price-mine (+ (get level h) u1)) ERR-MAX-LEVEL)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (asserts! (is-none (map-get? listing id)) ERR-LISTED)
    (let ((sp (try! (pay-hamr-split price))) (nl (level-up id h)))
      (print {event: "hammer-upgrade", who: tx-sender, id: id, level: nl, asset: "HAMR", paid: price, burned: (get burned sp), dev: (get dev sp)})
      (ok {level: nl, paid: price, burned: (get burned sp), dev: (get dev sp)}))))

(define-public (upgrade-with-stx (id uint) (max-price uint))
  (let ((h (try! (own-hammer tx-sender id)))
        (price (unwrap! (map-get? price-stx (+ (get level h) u1)) ERR-MAX-LEVEL)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (asserts! (is-none (map-get? listing id)) ERR-LISTED)
    (let ((sp (try! (pay-stx-split price))) (nl (level-up id h)))
      (print {event: "hammer-upgrade", who: tx-sender, id: id, level: nl, asset: "STX", paid: price, buyback: (get reserve sp), dev: (get dev sp)})
      (ok {level: nl, paid: price, buyback: (get reserve sp), dev: (get dev sp)}))))

;; repair to full. with-ore: recipe ore burned + HAMR fee burned; without ore: 2x HAMR fee burned. Never paused.
(define-public (repair (id uint) (max-fee uint) (with-ore bool))
  (let ((h0 (try! (own-hammer tx-sender id))))
    (settle-affix id)
    (let ((h (unwrap! (map-get? hammers id) ERR-NO-HAMMER))
          (fee (if with-ore (repair-fee id) (* u2 (repair-fee id))))
          (cap (hammer-cap id)))
      (asserts! (< (get dur h) cap) ERR-FULL)
      (asserts! (<= fee max-fee) ERR-PRICE-CHANGED)
      (if with-ore (try! (burn-ore (unwrap! (map-get? repair-ore (get level h)) ERR-BAD-PARAM))) true)
      (try! (contract-call? .hamr8-token burn fee))
      (map-set hammers id (merge h {dur: cap}))
      (var-set burned-total (+ (var-get burned-total) fee))
      (var-set repaired (+ (var-get repaired) u1))
      (print {event: "hammer-repair", who: tx-sender, id: id, fee: fee, burned: fee, with-ore: with-ore, dur: cap})
      (ok {fee: fee, dur: cap, with-ore: with-ore}))))

;; two hammers of the same level L (1..4) + recipe ore + HAMR fee -> one Lv L+1 with 1-2 random affixes
(define-public (forge (a uint) (b uint) (max-fee uint))
  (let ((who tx-sender)
        (ha (try! (own-hammer who a)))
        (hb (try! (own-hammer who b)))
        (lvl (get level ha))
        (fee (forge-fee lvl))
        (was-eq (or (is-eq (map-get? equipped who) (some a)) (is-eq (map-get? equipped who) (some b)))))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (not (is-eq a b)) (is-eq lvl (get level hb)) (<= lvl FORGE-MAX)) ERR-FORGE)
    (asserts! (and (is-none (map-get? listing a)) (is-none (map-get? listing b))) ERR-LISTED)
    (asserts! (<= fee max-fee) ERR-PRICE-CHANGED)
    (try! (burn-ore (unwrap! (map-get? forge-ore lvl) ERR-FORGE)))
    (let ((sp (try! (pay-hamr-split fee))))
      (try! (burn-hammer who a))
      (try! (burn-hammer who b))
      (let ((id (try! (mint-hammer who (+ lvl u1) (cap-of (+ lvl u1)) true))))
        (if was-eq (map-set equipped who id) true)
        (var-set forged (+ (var-get forged) u1))
        (print {event: "hammer-forge", who: who, burned-ids: (list a b), id: id, level: (+ lvl u1), fee: fee, burned: (get burned sp), dev: (get dev sp)})
        (ok {id: id, level: (+ lvl u1), fee: fee, burned: (get burned sp), dev: (get dev sp)})))))

;; ---------- Lv6 fusion ----------
(define-private (fuse-check (id uint) (acc (response {who: principal, n: uint, eq: bool} uint)))
  (match acc st
    (let ((who (get who st)) (h (try! (own-hammer who id))))
      (settle-affix id)
      (asserts! (is-eq (get level h) u5) ERR-LV6-INPUT)
      (asserts! (is-none (map-get? listing id)) ERR-LISTED)
      (asserts! (>= (* (hammer-dur id) u100) (* (hammer-cap id) u50)) ERR-LV6-INPUT)
      (let ((eq (or (get eq st) (is-eq (map-get? equipped who) (some id)))))
        (try! (burn-hammer who id))
        (ok {who: who, n: (+ (get n st) u1), eq: eq})))
    e (err e)))
(define-public (fuse-lv6 (ids (list 10 uint)) (max-fee uint))
  (let ((who tx-sender) (fee (var-get lv6-fee)) (day (get-day)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (< (var-get lv6-minted) LV6-CAP) ERR-LV6-CAP)
    (asserts! (not (holds-own-lv6 who)) ERR-LV6-OWN-HELD)
    (asserts! (is-eq (len ids) (var-get lv6-need)) ERR-LV6-INPUT)
    (asserts! (match (map-get? last-fuse who) d (>= day (+ d (var-get lv6-cool-days))) true) ERR-LV6-COOLDOWN)
    (asserts! (<= fee max-fee) ERR-PRICE-CHANGED)
    (let ((st (try! (fold fuse-check ids (ok {who: who, n: u0, eq: false})))))
      (try! (burn-ore1 u4 (var-get lv6-thunder)))
      (let ((sp (try! (pay-hamr-split fee)))
            (id (try! (mint-hammer who u6 (cap-of u6) true))))
        (if (get eq st) (map-set equipped who id) true)
        (map-set last-fuse who day)
        (map-set fused-by id who)
        (var-set lv6-minted (+ (var-get lv6-minted) u1))
        (print {event: "hammer-fuse-lv6", who: who, burned-ids: ids, id: id, fee: fee, burned: (get burned sp), dev: (get dev sp),
                thunder: (var-get lv6-thunder), serial: (var-get lv6-minted)})
        (ok {id: id, serial: (var-get lv6-minted), fee: fee, burned: (get burned sp), dev: (get dev sp)})))))

(define-public (equip (id uint))
  (begin
    (try! (own-hammer tx-sender id))
    (print {event: "hammer-equip", who: tx-sender, id: id})
    (ok (map-set equipped tx-sender id))))

;; ---------- resale listings (5% fee, 100% burned / buyback reserve) ----------
(define-public (list-hammer (id uint) (price uint) (in-stx bool))
  (begin
    (try! (own-hammer tx-sender id))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (> price u0) ERR-BAD-PARAM)
    (settle-affix id)
    (map-set listing id {seller: tx-sender, price: price, in-stx: in-stx})
    (print {event: "hammer-list", id: id, seller: tx-sender, price: price, in-stx: in-stx})
    (ok id)))
(define-public (cancel-listing (id uint))
  (let ((l (unwrap! (map-get? listing id) ERR-NOT-LISTED)))
    (asserts! (is-eq (get seller l) tx-sender) ERR-NOT-OWNER)
    (ok (map-delete listing id))))
(define-private (move-hammer (id uint) (seller principal) (buyer principal))
  (begin
    (try! (nft-transfer? hammer id seller buyer))
    (map-delete listing id)
    (drop-owned seller id)
    (try! (add-owned buyer id))
    (if (is-none (map-get? equipped buyer)) (map-set equipped buyer id) true)
    (map-insert claimed-at buyer stacks-block-height)
    (ok true)))
(define-public (buy-listed (id uint) (expect-price uint) (expect-stx bool))
  (let ((l (unwrap! (map-get? listing id) ERR-NOT-LISTED))
        (seller (get seller l)) (buyer tx-sender) (price (get price l))
        (fee (/ (* price TRADE-FEE-BPS) u10000)) (to-seller (- price fee)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (is-eq price expect-price) (is-eq (get in-stx l) expect-stx)) ERR-PRICE-CHANGED)
    (asserts! (not (is-eq buyer seller)) ERR-BUY-SELF)
    (asserts! (is-eq (owner-of id) (some seller)) ERR-NOT-LISTED)
    (asserts! (contract-call? .mine-referral is-member buyer) ERR-NO-REFERRER)
    (if (get in-stx l)
      (begin
        (if (> fee u0) (begin (try! (contract-call? .hamr8-burner deposit-reserve fee)) true) true)
        (try! (stx-transfer? to-seller buyer seller)))
      (begin
        (if (> fee u0) (try! (contract-call? .hamr8-token burn fee)) true)
        (try! (contract-call? .hamr8-token transfer to-seller buyer seller none))))
    (if (get in-stx l) true (var-set burned-total (+ (var-get burned-total) fee)))
    (try! (move-hammer id seller buyer))
    (print {event: "hammer-sale", id: id, seller: seller, buyer: buyer, price: price, in-stx: (get in-stx l), fee: fee, to-seller: to-seller})
    (ok {fee: fee, to-seller: to-seller})))

;; ---------- hammer buy orders (bids): buyer escrows HAMR; seller of a matching hammer fills; buyer cancels any time ----------
;; level 1..6; kind 0 = any affixes, 1..5 = must carry that affix with tier >= `tier` (1 or 2)
(define-public (place-bid (level uint) (kind uint) (tier uint) (price uint))
  (let ((id (+ (var-get last-bid) u1)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (contract-call? .mine-referral is-member tx-sender) ERR-NO-REFERRER)
    (asserts! (and (>= level u1) (<= level MAX-LEVEL) (<= kind u5) (> price u0)
                   (if (is-eq kind u0) (is-eq tier u0) (and (>= tier u1) (<= tier u2)))) ERR-BAD-PARAM)
    (try! (contract-call? .hamr8-token transfer price tx-sender current-contract none))
    (map-set bids id {buyer: tx-sender, level: level, kind: kind, tier: tier, price: price, created: stacks-block-height})
    (var-set last-bid id)
    (let ((n (default-to u0 (map-get? bidder-n tx-sender)))) (map-set bidder-id {who: tx-sender, i: n} id) (map-set bidder-n tx-sender (+ n u1)))
    (var-set bid-escrow (+ (var-get bid-escrow) price))
    (print {event: "hammer-bid", id: id, buyer: tx-sender, level: level, kind: kind, tier: tier, price: price})
    (ok id)))
;; never paused: full escrow back to the buyer
(define-public (cancel-bid (bid-id uint))
  (let ((b (unwrap! (map-get? bids bid-id) ERR-NO-BID)) (buyer (get buyer b)) (amt (get price b)))
    (asserts! (is-eq buyer tx-sender) ERR-NOT-OWNER)
    (map-delete bids bid-id)
    (var-set bid-escrow (- (var-get bid-escrow) amt))
    (try! (as-contract? ((with-ft .hamr8-token "hamr" amt)) (try! (contract-call? .hamr8-token transfer amt tx-sender buyer none))))
    (print {event: "hammer-bid-cancel", id: bid-id, buyer: buyer, refund: amt})
    (ok amt)))
(define-public (fill-bid (bid-id uint) (id uint) (expect-price uint))
  (let ((b (unwrap! (map-get? bids bid-id) ERR-NO-BID))
        (seller tx-sender) (buyer (get buyer b)) (price (get price b))
        (fee (/ (* price TRADE-FEE-BPS) u10000)) (to-seller (- price fee)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (try! (own-hammer seller id))
    (asserts! (is-eq price expect-price) ERR-PRICE-CHANGED)
    (asserts! (not (is-eq buyer seller)) ERR-BUY-SELF)
    (asserts! (is-none (map-get? listing id)) ERR-LISTED)
    (asserts! (bid-match bid-id id) ERR-BID-MISMATCH)
    (settle-affix id)
    (map-delete bids bid-id)
    (var-set bid-escrow (- (var-get bid-escrow) price))
    (try! (as-contract? ((with-ft .hamr8-token "hamr" price))
      (if (> fee u0) (try! (contract-call? .hamr8-token burn fee)) true)
      (try! (contract-call? .hamr8-token transfer to-seller tx-sender seller none))))
    (var-set burned-total (+ (var-get burned-total) fee))
    (try! (move-hammer id seller buyer))
    (print {event: "hammer-bid-fill", bid: bid-id, id: id, seller: seller, buyer: buyer, price: price, fee: fee, to-seller: to-seller})
    (ok {fee: fee, to-seller: to-seller})))

;; ---------- skins ----------
(define-public (buy-skin-with-hamr (skin uint) (max-price uint))
  (let ((price (unwrap! (map-get? skin-price skin) ERR-NO-SKIN)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (asserts! (not (has-skin tx-sender skin)) ERR-SKIN-OWNED)
    (let ((sp (try! (pay-hamr-split price))))
      (map-set skin-owned {who: tx-sender, skin: skin} true)
      (map-set active-skin tx-sender skin)
      (print {event: "skin-buy-hamr", who: tx-sender, skin: skin, paid: price, burned: (get burned sp), dev: (get dev sp)})
      (ok {skin: skin, paid: price, burned: (get burned sp), dev: (get dev sp)}))))
(define-public (use-skin (skin uint))
  (begin
    (asserts! (or (is-eq skin u0) (has-skin tx-sender skin)) ERR-NO-SKIN)
    (ok (map-set active-skin tx-sender skin))))

;; ---------- mining hook (hamr8-core only) ----------
(define-public (on-mine (who principal) (share uint))
  (begin
    (asserts! (is-eq contract-caller .hamr8-core) ERR-NOT-AUTHORIZED)
    (if (can-legacy who) (begin (try! (legacy-inner who)) true) true)
    (let ((id (unwrap! (map-get? equipped who) ERR-NO-HAMMER)))
      (settle-affix id)
      (let ((h (unwrap! (map-get? hammers id) ERR-NO-HAMMER))
            (cap (hammer-cap id))
            (low (< (* (get dur h) u100) (* cap LOW-PCT)))
            (earned (if low (/ share u2) share))
            (k {id: id, day: (get-day)}))
        (asserts! (> (get dur h) u0) ERR-BROKEN)
        (map-set hammers id (merge h {dur: (- (get dur h) u1)}))
        (map-set yield k (+ earned (default-to u0 (map-get? yield k))))
        (ok {id: id, level: (get level h), low: low, dur: (- (get dur h) u1), crit: (affix-bonus id u1)})))))

;; ---------- admin: prices, pause, Lv6 parameters (raise only) ----------
(define-public (set-paused (on bool))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "hammer-paused", on: on}) (ok (var-set paused on))))
(define-public (set-new-price (p uint))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (asserts! (and (> p u0) (<= p MAX-PRICE)) ERR-BAD-PARAM) (ok (var-set new-price p))))
(define-public (set-price (lvl uint) (mine-price uint) (stx-price uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= lvl u2) (<= lvl u5) (> mine-price u0) (<= mine-price MAX-PRICE) (> stx-price u0) (<= stx-price MAX-STX-PRICE)) ERR-BAD-PARAM)
    (map-set price-mine lvl mine-price)
    (ok (map-set price-stx lvl stx-price))))
(define-public (set-skin-price (skin uint) (price uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= skin u1) (<= skin u8) (> price u0) (<= price MAX-PRICE)) ERR-BAD-PARAM)
    (ok (map-set skin-price skin price))))
;; each Lv6 parameter can only go UP (need <= 10 hammers, thunder <= 1,000, fee <= 100,000 HAMR, cooldown <= 365 days)
(define-public (raise-lv6 (need uint) (thunder uint) (fee uint) (cool-days uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= need (var-get lv6-need)) (>= thunder (var-get lv6-thunder)) (>= fee (var-get lv6-fee)) (>= cool-days (var-get lv6-cool-days))) ERR-ONLY-UP)
    (asserts! (and (<= need u10) (<= thunder u1000) (<= fee u10000000000000) (<= cool-days u365)) ERR-BAD-PARAM)
    (var-set lv6-need need) (var-set lv6-thunder thunder) (var-set lv6-fee fee) (var-set lv6-cool-days cool-days)
    (print {event: "lv6-params", need: need, thunder: thunder, fee: fee, cool-days: cool-days})
    (ok true)))
(define-read-only (is-paused) (var-get paused))
