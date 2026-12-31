;; Thunder Hammer hammers (hamr-hammer), SIP-009 (direct transfer disabled; resale only via the market functions).
;; Multi-hammer (<= 20 per account), equip, durability (-1 per block, < 20% halves the block share, 0 stops mining),
;; repair, forging with random affixes, Lv6 (8x, durability 800, hard cap 210, only by fusing Lv5s), skins, listings and
;; buy orders (5% resale fee, 100% burned). Free Lv1 hammer once per account (invite required).
;; Each Lv6 fusion burns exactly 10 thunder (LV6-THUNDER), fixed forever: raise-lv6 has no thunder argument.
;; Mainnet changes vs. the earlier (pre-mainnet) set:
;;  * no import from older contracts. Optional one-time snapshot import (owner, before seal-import, at most IMPORT-CAP
;;    hammers): every snapshot hammer as it is (level Lv1..Lv6, durability, affixes, Lv6 fuser, equipped), each source
;;    hammer id at most once; imported Lv6 count toward LV6-CAP. IMPORT-CAP = 0 means nothing can be imported.
;;    The same one-time import also carries bought skins and the Lv6 fusion cooldown (import-skins / import-lv6-cooldown).
;;  * a listed hammer can't be equipped (listing unequips it), so its durability can't drop before a buyer gets it (L-4).
;;  * extension modules registered in hamr-admin (time-locked) may set the durability / level of a hammer owned by the
;;    signing player (Lv1..Lv5 only, never Lv6, never a listed hammer, never above the durability cap); and, once a
;;    level above Lv6 is enabled in hamr-admin (time lock), raise the signer's own unlisted Lv6+ hammer to it.
;;  * the fee wallet is read from hamr-admin (time-locked changes).
;; The owner can never move, burn, re-level or repair anyone's hammer and can't touch escrowed HAMR.

(impl-trait 'SP2PABAF9FTAJYNFZH93XENAJ8FVY99RRM50D2JG9.nft-trait.nft-trait)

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
(define-constant IMPORT-CAP u1500) ;; @CFG max hammers the one-time snapshot import may create (0 = none)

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
(define-constant ERR-IMPORT-DUP (err u1829))     ;; source hammer id already imported
(define-constant ERR-NEED-PROOF (err u1830))     ;; Lv6 fusion must go through hamr-claim.fuse-lv6 (server wear proof)

(define-private (is-owner) (and (is-eq tx-sender (contract-call? .hamr-admin get-owner)) (is-eq contract-caller (contract-call? .hamr-admin get-owner))))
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
(define-data-var imported uint u0)
(define-map imported-src uint uint)          ;; one-time import: source hammer id -> new id (each at most once)
(define-map fixed-affix uint {n: uint, pending: bool, a1: {kind: uint, tier: uint}, a2: {kind: uint, tier: uint}}) ;; affixes of imported hammers (source values)
(define-map yield {id: uint, day: uint} uint)
(define-map listing uint {seller: principal, price: uint, in-stx: bool})
(define-map wear-debt uint uint)   ;; wear that arrived while listed; applied on cancel-listing, cleared by a sale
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
;; new Lv1 hammer (no affixes): BASE price 60 HAMR, halved at every block-reward halving of hamr-claim (same clock below)
(define-data-var new-price-base uint u6000000000)
(define-constant NEW-PRICE-MIN u100000000)       ;; floor 1 HAMR: the price never reaches 0
;; emission clock, copied by the generator from hamr-claim (asserted equal): one slot = SPACING s, era = HALVING slots
(define-constant LAUNCH-TIME u1798207200)
(define-constant SPACING u60)
(define-constant HALVING u210000)
;; halvings so far = hamr-claim's era: (slots-at t) / HALVING with slots-at t = (t - LAUNCH-TIME) / SPACING
(define-read-only (halvings-at (t uint)) (if (> t LAUNCH-TIME) (/ (/ (- t LAUNCH-TIME) SPACING) HALVING) u0))
(define-read-only (price-halvings) (halvings-at stacks-block-time))
(define-read-only (new-price-after (k uint))
  (let ((p (if (> k u33) u0 (/ (var-get new-price-base) (pow u2 k))))) (if (< p NEW-PRICE-MIN) NEW-PRICE-MIN p)))
(define-read-only (current-new-price) (new-price-after (price-halvings)))
;; unix time of the next halving (the price changes in the first Stacks block at or after it)
(define-read-only (next-price-halving) (+ LAUNCH-TIME (* (+ (price-halvings) u1) (* HALVING SPACING))))
(define-map skin-price uint uint)
(map-set skin-price u1 u1200000000) (map-set skin-price u2 u1200000000) (map-set skin-price u3 u2000000000) (map-set skin-price u4 u3000000000)
(define-map skin-owned {who: principal, skin: uint} bool)
(define-map active-skin principal uint)
(define-data-var burned-total uint u0)
(define-data-var fee-total uint u0)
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

;; Lv6 fusion parameters (owner may only raise need / fee / cooldown; thunder per Lv6 is the constant LV6-THUNDER)
(define-data-var lv6-need uint u3)
(define-constant LV6-THUNDER u10)  ;; thunder burned per Lv6 fusion: fixed forever (2,100 lifetime thunder = 210 Lv6 x 10), no setter
(define-data-var lv6-fee uint u300000000000)   ;; 3,000 HAMR (fixed, not halved)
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
;; wallet picture: <base><id> once a base is set through the hamr-admin time lock (none at deploy)
(define-read-only (get-token-uri (id uint)) (ok (match (contract-call? .hamr-admin get-nft-uri) b (some (concat b (int-to-ascii id))) none)))
(define-read-only (get-owner (id uint)) (ok (nft-get-owner? hammer id)))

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
;; n = 0 (no affix / not revealed yet), 1 or 2. An imported hammer keeps its source affixes (fixed-affix).
(define-read-only (get-affixes (id uint))
  (match (map-get? fixed-affix id) fa
    (if (is-some (map-get? hammers id)) fa {n: u0, pending: false, a1: {kind: u0, tier: u0}, a2: {kind: u0, tier: u0}})
  (match (affix-seed id) s
    (let ((n (if (< (mod (byte-at s u0) u100) u30) u2 u1))
          (k1 (+ u1 (mod (byte-at s u1) u5)))
          (t1 (if (< (mod (byte-at s u2) u100) u25) u2 u1))
          (k2r (+ u1 (mod (byte-at s u3) u5)))
          (k2 (if (is-eq k2r k1) (+ u1 (mod k1 u5)) k2r))
          (t2 (if (< (mod (byte-at s u4) u100) u25) u2 u1)))
      {n: n, pending: false, a1: {kind: k1, tier: t1}, a2: (if (is-eq n u2) {kind: k2, tier: t2} {kind: u0, tier: u0})})
    {n: u0, pending: (match (map-get? hammers id) h (get rolls h) false), a1: {kind: u0, tier: u0}, a2: {kind: u0, tier: u0}})))
(define-read-only (affix-bonus (id uint) (kind uint))
  (let ((a (get-affixes id)))
    (+ (if (is-eq (get kind (get a1 a)) kind) (affix-value kind (get tier (get a1 a))) u0)
       (if (is-eq (get kind (get a2 a)) kind) (affix-value kind (get tier (get a2 a))) u0))))
(define-read-only (affix-tier (id uint) (kind uint))
  (let ((a (get-affixes id)))
    (if (is-eq (get kind (get a1 a)) kind) (get tier (get a1 a)) (if (is-eq (get kind (get a2 a)) kind) (get tier (get a2 a)) u0))))

;; ---------- read-only ----------
(define-read-only (get-day) (/ burn-block-height DAY-BLOCKS))
;; Lv1..Lv6: fixed tables here. Above Lv6: parameters of a level enabled through the hamr-admin time lock (else 0 / none).
(define-read-only (get-max-level) (contract-call? .hamr-admin get-max-level))
(define-private (ext-params (lvl uint)) (contract-call? .hamr-admin get-level-params lvl))
(define-read-only (cap-of (lvl uint)) (if (<= lvl MAX-LEVEL) (default-to u0 (map-get? capacity lvl)) (default-to u0 (get cap (ext-params lvl)))))
(define-read-only (mult-of (lvl uint)) (if (<= lvl MAX-LEVEL) (default-to u0 (map-get? multiplier lvl)) (default-to u0 (get mult (ext-params lvl)))))
;; effective capacity / durability (durability affix counted once revealed, even before it is written)
(define-read-only (hammer-cap (id uint))
  (match (map-get? hammers id) h (/ (* (cap-of (get level h)) (+ u100 (affix-bonus id u2))) u100) u0))
(define-private (pending-bonus (id uint) (h {level: uint, dur: uint, born: uint, rolls: bool, applied: bool}))
  (if (and (get rolls h) (not (get applied h))) (- (hammer-cap id) (cap-of (get level h))) u0))
(define-read-only (hammer-dur (id uint))
  (match (map-get? hammers id) h (+ (get dur h) (pending-bonus id h)) u0))
(define-read-only (get-hammer (id uint))
  (match (map-get? hammers id) h
    (some {id: id, level: (get level h), mult: (mult-of (get level h)), dur: (hammer-dur id), cap: (hammer-cap id), born: (get born h), owner: (nft-get-owner? hammer id),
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
(define-read-only (can-legacy (who principal)) false) ;; kept for API compatibility: no legacy import on mainnet
(define-read-only (get-level (who principal))
  (match (map-get? equipped who) id (default-to u0 (get level (map-get? hammers id))) u0))
(define-read-only (get-multiplier (who principal)) (let ((l (get-level who))) (if (is-eq l u0) u100 (mult-of l))))
;; affix bonuses of the equipped hammer (read by the game server)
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
  {need: (var-get lv6-need), thunder: LV6-THUNDER, fee: (var-get lv6-fee), cool-days: (var-get lv6-cool-days),
   cap: LV6-CAP, minted: (var-get lv6-minted), min-dur-pct: u50, one-own-at-a-time: true})
(define-read-only (lv6-ready-day (who principal))
  (match (map-get? last-fuse who) d (+ d (var-get lv6-cool-days)) u0))
(define-read-only (get-skin (who principal))
  (default-to u0 (map-get? active-skin who)))
(define-read-only (has-skin (who principal) (skin uint))
  (is-some (map-get? skin-owned {who: who, skin: skin})))
(define-read-only (get-fee-wallet) (contract-call? .hamr-admin get-fee-wallet))
(define-read-only (get-level-table) (map level-row (list u1 u2 u3 u4 u5 u6)))
;; levels above Lv6 (ceiling, enabled parameters, pending proposals): read from hamr-admin
(define-read-only (get-level-ext) (contract-call? .hamr-admin get-level-ext))
(define-private (level-row (l uint))
  {level: l, mult: (default-to u0 (map-get? multiplier l)), cap: (cap-of l), mine: (default-to u0 (map-get? price-mine l)),
   stx: (default-to u0 (map-get? price-stx l)), forge: (if (and (> l u1) (<= l u5)) (forge-fee (- l u1)) u0)})
(define-read-only (get-skin-table) (map skin-row (list u1 u2 u3 u4 u5 u6 u7 u8)))
(define-private (skin-row (s uint)) {skin: s, hamr: (default-to u0 (map-get? skin-price s))})
(define-read-only (get-config)
  {paused: (var-get paused), new-price: (current-new-price), new-price-base: (var-get new-price-base), new-price-min: NEW-PRICE-MIN,
   price-halvings: (price-halvings), next-price-halving: (next-price-halving), low-pct: LOW-PCT, repair-bps: REPAIR-BPS, repair-min: REPAIR-MIN,
   trade-fee-bps: TRADE-FEE-BPS, max-hammers: MAX-HAMMERS, last-id: (var-get last-id), live: (var-get live), forged: (var-get forged),
   repaired: (var-get repaired), burned: (var-get burned-total), fee-to: (var-get fee-total), ore-burned: (var-get ore-burned),
   fee-wallet: (get-fee-wallet), day: (get-day), import-max-id: IMPORT-CAP, imported: (var-get imported), import-sealed: (var-get import-sealed),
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
(define-read-only (get-imported (old-id uint)) (if (is-eq old-id u0) none none)) ;; API compatibility: no old ids on mainnet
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
  (let ((fee-to (/ amt u2)) (burn (- amt (/ amt u2))))
    (if (> burn u0) (try! (contract-call? .hamr-token burn burn)) true)
    (if (> fee-to u0) (try! (contract-call? .hamr-token transfer fee-to tx-sender (get-fee-wallet) none)) true)
    (var-set burned-total (+ (var-get burned-total) burn))
    (var-set fee-total (+ (var-get fee-total) fee-to))
    (ok {burned: burn, fee-to: fee-to})))
(define-private (pay-stx-split (amt uint))
  (let ((fee-to (/ amt u2)) (res (- amt (/ amt u2))))
    (if (> res u0) (begin (try! (contract-call? .hamr-burner deposit-reserve res)) true) true)
    (if (> fee-to u0) (try! (stx-transfer? fee-to tx-sender (get-fee-wallet))) true)
    (ok {reserve: res, fee-to: fee-to})))
(define-private (burn-ore1 (kind uint) (amt uint))
  (if (is-eq amt u0) (ok true)
    (begin
      (asserts! (>= (contract-call? .hamr-ore balance-of tx-sender kind) amt) ERR-NO-ORE)
      (var-set ore-burned (+ (var-get ore-burned) amt))
      (contract-call? .hamr-ore burn kind amt))))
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

;; ---------- optional one-time snapshot import (owner, before seal; IMPORT-CAP = 0 -> impossible) ----------
;; Every hammer of the snapshot moves as it is. One row = one source hammer id `src`: level Lv1..Lv6, durability
;; (<= its capacity), affixes k1/t1, k2/t2 (0 = none; the source values, since the source affix seed can't be
;; re-derived here), fuser (who fused a Lv6, Lv6 only), eq (the hammer the player had equipped).
;; Each src at most once; imported Lv6 count toward LV6-CAP; the address can't take the free Lv1 afterwards.
(define-private (imp-aff-ok (k uint) (t uint)) (and (>= k u1) (<= k u5) (>= t u1) (<= t u2)))
(define-private (imp-dur-pct (k uint) (t uint)) (if (is-eq k u2) (affix-value k t) u0))
(define-private (snap-one (r {to: principal, src: uint, level: uint, dur: uint, k1: uint, t1: uint, k2: uint, t2: uint, fuser: (optional principal), eq: bool})
                          (acc (response uint uint)))
  (match acc n
    (let ((to (get to r)) (lvl (get level r)) (k1 (get k1 r)) (t1 (get t1 r)) (k2 (get k2 r)) (t2 (get t2 r))
          (na (if (is-eq k1 u0) u0 (if (is-eq k2 u0) u1 u2)))
          (cap (/ (* (cap-of lvl) (+ u100 (imp-dur-pct k1 t1) (imp-dur-pct k2 t2))) u100)))
      (asserts! (< (var-get imported) IMPORT-CAP) ERR-SEALED)
      (asserts! (and (>= lvl u1) (<= lvl (get-max-level))) ERR-BAD-PARAM)
      (asserts! (or (and (is-eq k1 u0) (is-eq t1 u0) (is-eq k2 u0) (is-eq t2 u0))
                    (and (imp-aff-ok k1 t1) (or (and (is-eq k2 u0) (is-eq t2 u0)) (and (imp-aff-ok k2 t2) (not (is-eq k1 k2))))))
                ERR-BAD-PARAM)
      (asserts! (<= (get dur r) cap) ERR-BAD-PARAM)
      (asserts! (or (is-none (get fuser r)) (>= lvl u6)) ERR-BAD-PARAM)
      (asserts! (or (< lvl u6) (< (var-get lv6-minted) LV6-CAP)) ERR-LV6-CAP)
      (asserts! (map-insert imported-src (get src r) (+ (var-get last-id) u1)) ERR-IMPORT-DUP)
      (let ((id (try! (mint-hammer to lvl (get dur r) false))))
        (map-set claimed to true) ;; no extra free Lv1 later
        (if (> na u0) (map-set fixed-affix id {n: na, pending: false, a1: {kind: k1, tier: t1}, a2: {kind: k2, tier: t2}}) true)
        (if (>= lvl u6) (var-set lv6-minted (+ (var-get lv6-minted) u1)) true) ;; every hammer at Lv6 or above was a Lv6
        (match (get fuser r) f (map-set fused-by id f) true)
        (if (get eq r) (map-set equipped to id) true)
        (var-set imported (+ (var-get imported) u1))
        (print {event: "hammer-import", who: to, id: id, src: (get src r), level: lvl, dur: (get dur r), affixes: na})
        (ok (+ n u1))))
    e (err e)))
(define-read-only (get-import-src (src uint)) (map-get? imported-src src))
(define-public (import-snapshot (rows (list 50 {to: principal, src: uint, level: uint, dur: uint, k1: uint, t1: uint, k2: uint, t2: uint, fuser: (optional principal), eq: bool})))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get import-sealed)) ERR-SEALED)
    (fold snap-one rows (ok u0))))
;; ---------- one-time import, part 2: bought skins and the Lv6 fusion cooldown (same owner / seal rules) ----------
;; Skins: one row per address = the skin ids it owns (1..8) and the one it wears (0 = default look); each address once.
;; Lv6 cooldown: one row per address = whole days since its last fusion, counted in this contract's days on the
;; snapshot chain; the last-fuse day here becomes (get-day) - ago, so the days left of the cooldown carry over.
;; Skin rows and cooldown rows together are bounded by IMPORT-CAP; seal-import closes both.
(define-data-var imported-misc uint u0)
(define-map imported-skins principal bool)
(define-private (imp-skin (k uint) (acc (response principal uint)))
  (match acc who
    (begin
      (asserts! (and (>= k u1) (<= k u8)) ERR-BAD-PARAM)
      (asserts! (map-insert skin-owned {who: who, skin: k} true) ERR-IMPORT-DUP)
      (ok who))
    e (err e)))
(define-private (imp-skin-row (r {who: principal, skins: (list 8 uint), active: uint}) (acc (response uint uint)))
  (match acc n
    (let ((who (get who r)) (act (get active r)))
      (asserts! (< (var-get imported-misc) IMPORT-CAP) ERR-SEALED)
      (asserts! (> (len (get skins r)) u0) ERR-BAD-PARAM)
      (asserts! (map-insert imported-skins who true) ERR-IMPORT-DUP)
      (try! (fold imp-skin (get skins r) (ok who)))
      (asserts! (or (is-eq act u0) (is-some (index-of? (get skins r) act))) ERR-BAD-PARAM)
      (if (> act u0) (map-set active-skin who act) true)
      (var-set imported-misc (+ (var-get imported-misc) u1))
      (print {event: "skin-import", who: who, skins: (get skins r), active: act})
      (ok (+ n u1)))
    e (err e)))
(define-public (import-skins (rows (list 50 {who: principal, skins: (list 8 uint), active: uint})))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get import-sealed)) ERR-SEALED)
    (fold imp-skin-row rows (ok u0))))
(define-private (imp-fuse-row (r {who: principal, ago: uint}) (acc (response uint uint)))
  (match acc n
    (let ((day (get-day)) (ago (get ago r)))
      (asserts! (< (var-get imported-misc) IMPORT-CAP) ERR-SEALED)
      (asserts! (and (<= ago day) (<= ago u3650)) ERR-BAD-PARAM)
      (asserts! (map-insert last-fuse (get who r) (- day ago)) ERR-IMPORT-DUP)
      (var-set imported-misc (+ (var-get imported-misc) u1))
      (print {event: "lv6-cooldown-import", who: (get who r), ago: ago, last-fuse: (- day ago)})
      (ok (+ n u1)))
    e (err e)))
(define-public (import-lv6-cooldown (rows (list 50 {who: principal, ago: uint})))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get import-sealed)) ERR-SEALED)
    (fold imp-fuse-row rows (ok u0))))
(define-read-only (get-import-misc) {imported: (var-get imported-misc), hammers: (var-get imported), cap: IMPORT-CAP, sealed: (var-get import-sealed)})
;; closes the import forever (owner any time; anyone once the cap is used up)
(define-public (seal-import)
  (begin
    (asserts! (or (>= (var-get imported) IMPORT-CAP) (is-owner)) ERR-NOT-AUTHORIZED)
    (print {event: "import-sealed", imported: (var-get imported)})
    (ok (var-set import-sealed true))))

;; ---------- player actions ----------
(define-public (claim)
  (begin
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (contract-call? .hamr-referral is-member tx-sender) ERR-NO-REFERRER)
    (asserts! (map-insert claimed tx-sender true) ERR-CLAIMED)
    (let ((id (try! (mint-hammer tx-sender u1 (cap-of u1) false))))
      (print {event: "hammer-claim", who: tx-sender, id: id})
      (ok id))))

(define-public (buy-hammer (max-price uint))
  (let ((price (current-new-price)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (contract-call? .hamr-referral is-member tx-sender) ERR-NO-REFERRER)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (let ((sp (try! (pay-hamr-split price))) (id (try! (mint-hammer tx-sender u1 (cap-of u1) false))))
      (print {event: "hammer-buy-new", who: tx-sender, id: id, paid: price, halvings: (price-halvings), burned: (get burned sp), fee-to: (get fee-to sp)})
      (ok {id: id, paid: price, burned: (get burned sp), fee-to: (get fee-to sp)}))))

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
      (print {event: "hammer-upgrade", who: tx-sender, id: id, level: nl, asset: "HAMR", paid: price, burned: (get burned sp), fee-to: (get fee-to sp)})
      (ok {level: nl, paid: price, burned: (get burned sp), fee-to: (get fee-to sp)}))))

(define-public (upgrade-with-stx (id uint) (max-price uint))
  (let ((h (try! (own-hammer tx-sender id)))
        (price (unwrap! (map-get? price-stx (+ (get level h) u1)) ERR-MAX-LEVEL)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (asserts! (is-none (map-get? listing id)) ERR-LISTED)
    (let ((sp (try! (pay-stx-split price))) (nl (level-up id h)))
      (print {event: "hammer-upgrade", who: tx-sender, id: id, level: nl, asset: "STX", paid: price, buyback: (get reserve sp), fee-to: (get fee-to sp)})
      (ok {level: nl, paid: price, buyback: (get reserve sp), fee-to: (get fee-to sp)}))))

;; repair to full. with-ore: recipe ore burned + HAMR fee burned; without ore: 2x HAMR fee burned. Never paused.
(define-public (repair (id uint) (max-fee uint) (with-ore bool))
  (let ((h0 (try! (own-hammer tx-sender id))))
    (settle-affix id)
    (let ((h (unwrap! (map-get? hammers id) ERR-NO-HAMMER))
          (fee (if with-ore (repair-fee id) (* u2 (repair-fee id))))
          (cap (hammer-cap id)))
      (asserts! (< (get dur h) cap) ERR-FULL)
      (asserts! (<= fee max-fee) ERR-PRICE-CHANGED)
      (if with-ore (try! (burn-ore (unwrap! (map-get? repair-ore (if (> (get level h) MAX-LEVEL) MAX-LEVEL (get level h))) ERR-BAD-PARAM))) true)
      (try! (contract-call? .hamr-token burn fee))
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
        (print {event: "hammer-forge", who: who, burned-ids: (list a b), id: id, level: (+ lvl u1), fee: fee, burned: (get burned sp), fee-to: (get fee-to sp)})
        (ok {id: id, level: (+ lvl u1), fee: fee, burned: (get burned sp), fee-to: (get fee-to sp)})))))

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
;; Only through hamr-claim.fuse-lv6 (2026-12-18): it first applies the wear the server proves for the input hammers, so the
;; >= 50% durability check below sees the real durability (unclaimed wear can't be used to dodge it). tx-sender = the player.
(define-public (fuse-lv6 (ids (list 10 uint)) (max-fee uint))
  (let ((who tx-sender) (fee (var-get lv6-fee)) (day (get-day)))
    (asserts! (is-eq contract-caller .hamr-claim) ERR-NEED-PROOF)
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (< (var-get lv6-minted) LV6-CAP) ERR-LV6-CAP)
    (asserts! (not (holds-own-lv6 who)) ERR-LV6-OWN-HELD)
    (asserts! (is-eq (len ids) (var-get lv6-need)) ERR-LV6-INPUT)
    (asserts! (match (map-get? last-fuse who) d (>= day (+ d (var-get lv6-cool-days))) true) ERR-LV6-COOLDOWN)
    (asserts! (<= fee max-fee) ERR-PRICE-CHANGED)
    (let ((st (try! (fold fuse-check ids (ok {who: who, n: u0, eq: false})))))
      (try! (burn-ore1 u4 LV6-THUNDER))
      (let ((sp (try! (pay-hamr-split fee)))
            (id (try! (mint-hammer who u6 (cap-of u6) true))))
        (if (get eq st) (map-set equipped who id) true)
        (map-set last-fuse who day)
        (map-set fused-by id who)
        (var-set lv6-minted (+ (var-get lv6-minted) u1))
        (print {event: "hammer-fuse-lv6", who: who, burned-ids: ids, id: id, fee: fee, burned: (get burned sp), fee-to: (get fee-to sp),
                thunder: LV6-THUNDER, serial: (var-get lv6-minted)})
        (ok {id: id, serial: (var-get lv6-minted), fee: fee, burned: (get burned sp), fee-to: (get fee-to sp)})))))

(define-public (equip (id uint))
  (begin
    (try! (own-hammer tx-sender id))
    (asserts! (is-none (map-get? listing id)) ERR-LISTED) ;; L-4: listed hammers can't mine
    (print {event: "hammer-equip", who: tx-sender, id: id})
    (ok (map-set equipped tx-sender id))))

;; ---------- resale listings (5% fee, 100% burned / buyback reserve) ----------
(define-public (list-hammer (id uint) (price uint) (in-stx bool))
  (begin
    (try! (own-hammer tx-sender id))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (> price u0) ERR-BAD-PARAM)
    (settle-affix id)
    ;; L-4: listing unequips the hammer, so its durability can't drop while it is for sale
    (if (is-eq (map-get? equipped tx-sender) (some id)) (map-delete equipped tx-sender) true)
    (map-set listing id {seller: tx-sender, price: price, in-stx: in-stx})
    (print {event: "hammer-list", id: id, seller: tx-sender, price: price, in-stx: in-stx})
    (ok id)))
(define-public (cancel-listing (id uint))
  (let ((l (unwrap! (map-get? listing id) ERR-NOT-LISTED)) (debt (default-to u0 (map-get? wear-debt id))))
    (asserts! (is-eq (get seller l) tx-sender) ERR-NOT-OWNER)
    (map-delete listing id)
    (if (> debt u0)
      (match (map-get? hammers id) hh
        (begin
          (settle-affix id)
          (let ((h2 (unwrap-panic (map-get? hammers id))) (nd (if (> (get dur h2) debt) (- (get dur h2) debt) u0)))
            (map-set hammers id (merge h2 {dur: nd}))
            (map-delete wear-debt id)
            (print {event: "hammer-wear", who: tx-sender, id: id, wear: debt, dur: nd, deferred: true})
            true))
        true)
      true)
    (ok true)))
(define-private (move-hammer (id uint) (seller principal) (buyer principal))
  (begin
    (try! (nft-transfer? hammer id seller buyer))
    (map-delete listing id)
    (map-delete wear-debt id)
    (drop-owned seller id)
    (try! (add-owned buyer id))
    (if (is-none (map-get? equipped buyer)) (map-set equipped buyer id) true)
    (map-insert claimed-at buyer stacks-block-height)
    (ok true)))
;; SIP-009 transfer: ERR-SOULBOUND until external transfer is switched on through the hamr-admin time lock (off at deploy).
;; Then the same hammer rules as an in-game sale: the signer is the sender, not paused, not listed, recipient is an invited
;; player with < 20 hammers, recipient != sender. No 5% burn (the outside price is unknown to the contract).
(define-public (transfer (id uint) (sender principal) (recipient principal))
  (begin
    (asserts! (contract-call? .hamr-admin nft-transfer-on) ERR-SOULBOUND)
    (asserts! (is-eq tx-sender sender) ERR-NOT-OWNER)
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (try! (own-hammer sender id))
    (asserts! (is-none (map-get? listing id)) ERR-LISTED)
    (asserts! (not (is-eq sender recipient)) ERR-BUY-SELF)
    (asserts! (contract-call? .hamr-referral is-member recipient) ERR-NO-REFERRER)
    (settle-affix id)
    (try! (move-hammer id sender recipient))
    (print {event: "hammer-transfer", id: id, sender: sender, recipient: recipient})
    (ok true)))
(define-public (buy-listed (id uint) (expect-price uint) (expect-stx bool))
  (let ((l (unwrap! (map-get? listing id) ERR-NOT-LISTED))
        (seller (get seller l)) (buyer tx-sender) (price (get price l))
        (fee (/ (* price TRADE-FEE-BPS) u10000)) (to-seller (- price fee)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (is-eq price expect-price) (is-eq (get in-stx l) expect-stx)) ERR-PRICE-CHANGED)
    (asserts! (not (is-eq buyer seller)) ERR-BUY-SELF)
    (asserts! (is-eq (owner-of id) (some seller)) ERR-NOT-LISTED)
    (asserts! (contract-call? .hamr-referral is-member buyer) ERR-NO-REFERRER)
    (if (get in-stx l)
      (begin
        (if (> fee u0) (begin (try! (contract-call? .hamr-burner deposit-reserve fee)) true) true)
        (try! (stx-transfer? to-seller buyer seller)))
      (begin
        (if (> fee u0) (try! (contract-call? .hamr-token burn fee)) true)
        (try! (contract-call? .hamr-token transfer to-seller buyer seller none))))
    (if (get in-stx l) true (var-set burned-total (+ (var-get burned-total) fee)))
    (try! (move-hammer id seller buyer))
    (print {event: "hammer-sale", id: id, seller: seller, buyer: buyer, price: price, in-stx: (get in-stx l), fee: fee, to-seller: to-seller})
    (ok {fee: fee, to-seller: to-seller})))

;; ---------- hammer buy orders (bids): buyer escrows HAMR; seller of a matching hammer fills; buyer cancels any time ----------
;; level 1..6; kind 0 = any affixes, 1..5 = must carry that affix with tier >= `tier` (1 or 2)
(define-public (place-bid (level uint) (kind uint) (tier uint) (price uint))
  (let ((id (+ (var-get last-bid) u1)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (contract-call? .hamr-referral is-member tx-sender) ERR-NO-REFERRER)
    (asserts! (and (>= level u1) (<= level (get-max-level)) (<= kind u5) (> price u0)
                   (if (is-eq kind u0) (is-eq tier u0) (and (>= tier u1) (<= tier u2)))) ERR-BAD-PARAM)
    (try! (contract-call? .hamr-token transfer price tx-sender current-contract none))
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
    (try! (as-contract? ((with-ft .hamr-token "hamr" amt)) (try! (contract-call? .hamr-token transfer amt tx-sender buyer none))))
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
    (try! (as-contract? ((with-ft .hamr-token "hamr" price))
      (if (> fee u0) (try! (contract-call? .hamr-token burn fee)) true)
      (try! (contract-call? .hamr-token transfer to-seller tx-sender seller none))))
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
      (print {event: "skin-buy-hamr", who: tx-sender, skin: skin, paid: price, burned: (get burned sp), fee-to: (get fee-to sp)})
      (ok {skin: skin, paid: price, burned: (get burned sp), fee-to: (get fee-to sp)}))))
(define-public (use-skin (skin uint))
  (begin
    (asserts! (or (is-eq skin u0) (has-skin tx-sender skin)) ERR-NO-SKIN)
    (ok (map-set active-skin tx-sender skin))))

;; ---------- hammer wear from mining (hamr-claim only) ----------
;; Mining runs off-chain; when the player claims, hamr-claim passes the increase of a hammer's cumulative wear from the
;; signed voucher (1 durability per block mined with it; all increases together <= the newly credited blocks).
;; Applied only to a hammer still owned by `who` and not listed for sale; answers (ok true) when applied, (ok false) when
;; skipped (listed, sold, burned): hamr-claim then does NOT record it, the wear stays open in the server's books and follows the
;; player (owed by the seller), never the buyer. Never below 0. Works while paused (book-keeping only).
(define-public (claim-wear (who principal) (id uint) (n uint))
  (begin
    (asserts! (is-eq contract-caller .hamr-claim) ERR-NOT-AUTHORIZED)
    (if (and (is-eq (owner-of id) (some who)) (is-none (map-get? listing id)) (is-some (map-get? hammers id)))
      (begin
        (settle-affix id)
        (let ((h (unwrap-panic (map-get? hammers id))) (nd (if (> (get dur h) n) (- (get dur h) n) u0)))
          (map-set hammers id (merge h {dur: nd}))
          (print {event: "hammer-wear", who: who, id: id, wear: n, dur: nd})
          (ok true)))
      (begin
        (print {event: "hammer-wear-skipped", who: who, id: id, wear: n})
        (ok false)))))
;; always 0 since 2026-12-18 (wear for a listed hammer is no longer deferred here; kept for readers of the older API)
(define-read-only (get-wear-debt (id uint)) (default-to u0 (map-get? wear-debt id)))

;; ---------- extension modules (registered in hamr-admin through the time lock) ----------
;; Only on a hammer owned by the player who signed (tx-sender), not listed, Lv1..Lv5; never creates or destroys a Lv6.
(define-private (module-hammer (id uint))
  (begin
    (asserts! (contract-call? .hamr-admin is-module contract-caller) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (is-none (map-get? listing id)) ERR-LISTED)
    (let ((h (try! (own-hammer tx-sender id))))
      (asserts! (and (>= (get level h) u1) (<= (get level h) u5)) ERR-BAD-PARAM)
      (settle-affix id)
      (ok (unwrap! (map-get? hammers id) ERR-NO-HAMMER)))))
(define-public (module-set-dur (id uint) (dur uint))
  (let ((h (try! (module-hammer id))) (cap (hammer-cap id)) (d (if (> dur cap) cap dur)))
    (map-set hammers id (merge h {dur: d}))
    (print {event: "hammer-module-dur", module: contract-caller, who: tx-sender, id: id, from: (get dur h), dur: d})
    (ok d)))
;; above Lv6 (2026-12-18): a time-lock-registered module raises the signer's own, unlisted hammer that is Lv6 or higher to an
;; ENABLED level above Lv6 (hamr-admin: parameters + ceiling, both time-locked). Durability grows by the capacity difference,
;; like a normal upgrade. Never creates a Lv6 (LV6-CAP counts every Lv6 ever made; the fused-by record stays on the hammer).
(define-public (module-raise-level (id uint) (lvl uint))
  (begin
    (asserts! (contract-call? .hamr-admin is-module contract-caller) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (is-none (map-get? listing id)) ERR-LISTED)
    (let ((h0 (try! (own-hammer tx-sender id))) (old (get level h0)))
      (asserts! (and (>= old MAX-LEVEL) (> lvl old) (> lvl MAX-LEVEL)) ERR-BAD-PARAM)
      (unwrap! (ext-params lvl) ERR-MAX-LEVEL)
      (settle-affix id)
      (let ((h (unwrap! (map-get? hammers id) ERR-NO-HAMMER)) (nd (+ (get dur h) (- (cap-of lvl) (cap-of old)))))
        (map-set hammers id (merge h {level: lvl, dur: nd}))
        (print {event: "hammer-module-raise", module: contract-caller, who: tx-sender, id: id, from: old, level: lvl, dur: nd})
        (ok lvl)))))
(define-public (module-set-level (id uint) (lvl uint))
  (let ((h (try! (module-hammer id))) (old (get level h))
        (newcap (/ (* (cap-of lvl) (+ u100 (affix-bonus id u2))) u100)))
    (asserts! (and (>= lvl u1) (<= lvl u5)) ERR-BAD-PARAM)
    (let ((nd (if (> lvl old) (+ (get dur h) (- (cap-of lvl) (cap-of old))) (if (> (get dur h) newcap) newcap (get dur h)))))
      (map-set hammers id (merge h {level: lvl, dur: nd}))
      (print {event: "hammer-module-level", module: contract-caller, who: tx-sender, id: id, from: old, level: lvl, dur: nd})
      (ok lvl))))

;; ---------- admin: prices, pause, Lv6 parameters (raise only) ----------
(define-public (set-paused (on bool))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "hammer-paused", on: on}) (ok (var-set paused on))))
;; sets the BASE price (era 0); the price paid is base >> halvings, at least NEW-PRICE-MIN
(define-public (set-new-price (p uint))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (asserts! (and (>= p NEW-PRICE-MIN) (<= p MAX-PRICE)) ERR-BAD-PARAM) (print {event: "hammer-new-price-base", base: p}) (ok (var-set new-price-base p))))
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
;; need / fee / cooldown can only go UP (need <= 10 hammers, fee <= 100,000 HAMR, cooldown <= 365 days).
;; Thunder per Lv6 is NOT a parameter: it is LV6-THUNDER (10) forever, nobody can change it.
(define-public (raise-lv6 (need uint) (fee uint) (cool-days uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= need (var-get lv6-need)) (>= fee (var-get lv6-fee)) (>= cool-days (var-get lv6-cool-days))) ERR-ONLY-UP)
    (asserts! (and (<= need u10) (<= fee u10000000000000) (<= cool-days u365)) ERR-BAD-PARAM)
    (var-set lv6-need need) (var-set lv6-fee fee) (var-set lv6-cool-days cool-days)
    (print {event: "lv6-params", need: need, thunder: LV6-THUNDER, fee: fee, cool-days: cool-days})
    (ok true)))
(define-read-only (is-paused) (var-get paused))
