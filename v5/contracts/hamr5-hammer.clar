;; Thunder Hammer hammers, v4 (hamr5-hammer), testnet, 2026-12-12.
;; Hammer NFTs with durability and deterministic forging. An account may hold several hammers (max 20) and EQUIPS one
;; for mining. hamr5-core reads the equipped hammer's level (multiplier) and calls on-mine for every block it mines.
;;
;; Import: every account's hamr2-hammer level is copied 1:1 (import-for / import-many, anyone may trigger, nothing is
;;   paid or moved; each hamr2 hammer id and each account can be imported once). hamr2-hammer itself is untouched.
;;   Skins bought on hamr3-skins / hamr2-hammer count as owned here. Invites stay in the shared mine-referral.
;; Durability (blocks): Lv1 100, Lv2 150, Lv3 200, Lv4 300, Lv5 500. Each mined block costs 1 point of the equipped hammer.
;;   Below 20% of capacity the miner gets half of its block share (hamr5-core sends the other half to the existing game
;;   pool; nothing extra is minted). At 0 the hammer can't mine until repaired; it is never destroyed.
;; Repair: fee = 5% of that hammer's average daily output over the last 7 days (min 0.1 HAMR), 100% burned by the owner.
;; Prices / splits (payer signs everything; nothing is taken from anyone else):
;;   free Lv1 (once per account, not for imported accounts) | new Lv1 hammer at the current price | upgrades (same table
;;   as hamr2: 100/300/1000/3000 HAMR or 10/30/100/300 STX) | skins (HAMR) | forging fee:
;;     HAMR: 50% burned by the payer + 50% to the dev wallet;  STX: 50% to the hamr5-burner buyback-burn reserve + 50% dev
;;   resale between players: 5% fee, 100% burned (HAMR, by the buyer) or 100% to the buyback-burn reserve (STX).
;; Forging: two hammers of the same level (owned by you, not listed) + HAMR (half the upgrade price of the next level)
;;   -> one hammer of the next level with full durability. Deterministic, no randomness. Both input hammers are burned.
;; Pause stops new claims / purchases / upgrades / forging / listings / sales only. Equip, repair, cancel-listing and
;; switching skins always work. The owner can never move, burn, re-level or repair anyone's hammer.

(impl-trait 'SP2PABAF9FTAJYNFZH93XENAJ8FVY99RRM50D2JG9.nft-trait.nft-trait)

(define-constant OWNER tx-sender)
(define-constant MAX-LEVEL u5)
(define-constant MAX-HAMMERS u20)
(define-constant LOW-PCT u20)                 ;; below 20% of capacity -> half share
(define-constant REPAIR-BPS u500)             ;; 5% of the 7-day average daily output
(define-constant REPAIR-MIN u10000000)        ;; 0.1 HAMR
(define-constant DAY-BLOCKS u144)             ;; burn blocks per day (same day as hamr5-core)
(define-constant TRADE-FEE-BPS u500)          ;; 5% resale fee, 100% burned
(define-constant MAX-PRICE u1000000000000)    ;; any HAMR price capped at 10,000 HAMR
(define-constant MAX-STX-PRICE u1000000000)   ;; any STX price capped at 1,000 STX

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

(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
(define-data-var paused bool false)

(define-non-fungible-token hammer uint)
(define-data-var last-id uint u0)
(define-data-var live uint u0)
(define-data-var forged uint u0)
(define-data-var repaired uint u0)
(define-map hammers uint {level: uint, dur: uint, born: uint})
(define-map owned principal (list 20 uint))
(define-map equipped principal uint)
(define-map claimed principal bool)
(define-map claimed-at principal uint)
(define-map imported principal uint)          ;; account -> hamr2 hammer id it imported
(define-map imported-id uint principal)       ;; hamr2 hammer id -> account
(define-map yield {id: uint, day: uint} uint)
(define-map listing uint {seller: principal, price: uint, in-stx: bool})

(define-map multiplier uint uint)
(map-set multiplier u1 u100) (map-set multiplier u2 u150) (map-set multiplier u3 u200) (map-set multiplier u4 u300) (map-set multiplier u5 u500)
(define-map capacity uint uint)
(map-set capacity u1 u100) (map-set capacity u2 u150) (map-set capacity u3 u200) (map-set capacity u4 u300) (map-set capacity u5 u500)
(define-map price-mine uint uint)
(map-set price-mine u2 u10000000000) (map-set price-mine u3 u30000000000) (map-set price-mine u4 u100000000000) (map-set price-mine u5 u300000000000)
(define-map price-stx uint uint)
(map-set price-stx u2 u10000000) (map-set price-stx u3 u30000000) (map-set price-stx u4 u100000000) (map-set price-stx u5 u300000000)
(define-data-var new-price uint u3000000000)  ;; a new Lv1 hammer: 30 HAMR
(define-map skin-price uint uint)
(map-set skin-price u1 u1200000000) (map-set skin-price u2 u1200000000) (map-set skin-price u3 u2000000000) (map-set skin-price u4 u3000000000)
(define-map skin-owned {who: principal, skin: uint} bool)
(define-map active-skin principal uint)
(define-data-var burned-total uint u0)
(define-data-var dev-total uint u0)

;; ---------- SIP-009 (direct transfer disabled: resale only through buy-listed so the 5% fee always applies) ----------
(define-read-only (get-last-token-id) (ok (var-get last-id)))
(define-read-only (get-token-uri (id uint)) (ok none))
(define-read-only (get-owner (id uint)) (ok (nft-get-owner? hammer id)))
(define-public (transfer (id uint) (sender principal) (recipient principal)) ERR-SOULBOUND)

;; ---------- read-only ----------
(define-read-only (get-day) (/ burn-block-height DAY-BLOCKS))
(define-read-only (cap-of (lvl uint)) (default-to u0 (map-get? capacity lvl)))
(define-read-only (get-hammer (id uint))
  (match (map-get? hammers id) h
    (some (merge h {id: id, owner: (nft-get-owner? hammer id), cap: (cap-of (get level h)),
                    low: (< (* (get dur h) u100) (* (cap-of (get level h)) LOW-PCT)), listing: (map-get? listing id),
                    repair-fee: (repair-fee id), avg-daily: (avg-daily id)}))
    none))
(define-read-only (get-owned (who principal)) (default-to (list) (map-get? owned who)))
(define-read-only (get-hammers (who principal)) (map get-hammer (get-owned who)))
(define-read-only (get-equipped (who principal)) (map-get? equipped who))
(define-private (hamr2-level (who principal)) (contract-call? .hamr2-hammer get-level who))
;; level of the equipped hammer; before an account's first import, its hamr2 level (so old players mine at their level)
(define-read-only (get-level (who principal))
  (match (map-get? equipped who) id (default-to u0 (get level (map-get? hammers id)))
    (if (is-some (map-get? imported who)) u0 (hamr2-level who))))
(define-read-only (get-multiplier (who principal)) (default-to u100 (map-get? multiplier (get-level who))))
(define-read-only (get-claimed-at (who principal)) (map-get? claimed-at who))
(define-read-only (can-import (who principal))
  (match (get id (contract-call? .hamr2-hammer get-hammer-info who)) oid
    (and (is-none (map-get? imported who)) (is-none (map-get? imported-id oid)) (is-none (map-get? equipped who)))
    false))
(define-private (day-yield (k uint) (acc {id: uint, d: uint, s: uint}))
  (if (>= (get d acc) k)
    (merge acc {s: (+ (get s acc) (default-to u0 (map-get? yield {id: (get id acc), day: (- (get d acc) k)})))})
    acc))
(define-read-only (avg-daily (id uint))
  (/ (get s (fold day-yield (list u0 u1 u2 u3 u4 u5 u6) {id: id, d: (get-day), s: u0})) u7))
(define-read-only (repair-fee (id uint))
  (let ((f (/ (* (avg-daily id) REPAIR-BPS) u10000))) (if (< f REPAIR-MIN) REPAIR-MIN f)))
(define-read-only (forge-fee (lvl uint)) (/ (default-to u0 (map-get? price-mine (+ lvl u1))) u2))
(define-read-only (get-skin (who principal))
  (match (map-get? active-skin who) s s (contract-call? .hamr3-skins get-skin who)))
(define-read-only (has-skin (who principal) (skin uint))
  (or (is-some (map-get? skin-owned {who: who, skin: skin})) (contract-call? .hamr3-skins has-skin who skin)))
(define-read-only (get-dev-wallet) (contract-call? .hamr5-burner get-dev-wallet))
(define-read-only (get-level-table)
  (map level-row (list u1 u2 u3 u4 u5)))
(define-private (level-row (l uint))
  {level: l, mult: (default-to u0 (map-get? multiplier l)), cap: (cap-of l), mine: (default-to u0 (map-get? price-mine l)),
   stx: (default-to u0 (map-get? price-stx l)), forge: (if (> l u1) (forge-fee (- l u1)) u0)})
(define-read-only (get-skin-table)
  (map skin-row (list u1 u2 u3 u4 u5 u6 u7 u8)))
(define-private (skin-row (s uint)) {skin: s, hamr: (default-to u0 (map-get? skin-price s))})
(define-read-only (get-config)
  {paused: (var-get paused), new-price: (var-get new-price), low-pct: LOW-PCT, repair-bps: REPAIR-BPS, repair-min: REPAIR-MIN,
   trade-fee-bps: TRADE-FEE-BPS, max-hammers: MAX-HAMMERS, last-id: (var-get last-id), live: (var-get live), forged: (var-get forged),
   repaired: (var-get repaired), burned: (var-get burned-total), dev: (var-get dev-total), dev-wallet: (get-dev-wallet), day: (get-day)})
(define-read-only (get-listing (id uint))
  (match (map-get? listing id) l (some (merge l {id: id, level: (default-to u0 (get level (map-get? hammers id)))})) none))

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
(define-private (mint-hammer (who principal) (lvl uint))
  (let ((id (+ (var-get last-id) u1)))
    (try! (nft-mint? hammer id who))
    (var-set last-id id)
    (var-set live (+ (var-get live) u1))
    (map-set hammers id {level: lvl, dur: (cap-of lvl), born: stacks-block-height})
    (try! (add-owned who id))
    (if (is-none (map-get? equipped who)) (map-set equipped who id) true)
    (map-insert claimed-at who stacks-block-height)
    (ok id)))
;; HAMR payment: burn half (payer signs, odd unit burned), other half to the dev wallet
(define-private (pay-hamr-split (amt uint))
  (let ((dev (/ amt u2)) (burn (- amt (/ amt u2))))
    (if (> burn u0) (try! (contract-call? .hamr5-token burn burn)) true)
    (if (> dev u0) (try! (contract-call? .hamr5-token transfer dev tx-sender (get-dev-wallet) none)) true)
    (var-set burned-total (+ (var-get burned-total) burn))
    (var-set dev-total (+ (var-get dev-total) dev))
    (ok {burned: burn, dev: dev})))
(define-private (pay-stx-split (amt uint))
  (let ((dev (/ amt u2)) (res (- amt (/ amt u2))))
    (if (> res u0) (begin (try! (contract-call? .hamr5-burner deposit-reserve res)) true) true)
    (if (> dev u0) (try! (stx-transfer? dev tx-sender (get-dev-wallet))) true)
    (ok {reserve: res, dev: dev})))
(define-private (own-hammer (who principal) (id uint))
  (begin
    (asserts! (is-eq (owner-of id) (some who)) ERR-NOT-OWNER)
    (ok (unwrap! (map-get? hammers id) ERR-NO-HAMMER))))

;; ---------- import from hamr2-hammer (no payment, nothing moved) ----------
(define-private (import-inner (who principal))
  (let ((info (contract-call? .hamr2-hammer get-hammer-info who))
        (oid (unwrap! (get id info) ERR-NOTHING-TO-IMPORT)))
    (asserts! (can-import who) ERR-NOTHING-TO-IMPORT)
    (map-set imported who oid)
    (map-set imported-id oid who)
    (map-set claimed who true)
    (let ((id (try! (mint-hammer who (get level info)))))
      (map-set claimed-at who (default-to stacks-block-height (contract-call? .hamr2-hammer get-claimed-at who)))
      (print {event: "hammer-import", who: who, from-id: oid, id: id, level: (get level info)})
      (ok id))))
(define-public (import-for (who principal)) (import-inner who))
(define-private (import-step (who principal) (n uint)) (match (import-inner who) ok-id (+ n u1) e n))
(define-public (import-many (who (list 50 principal))) (ok (fold import-step who u0)))

;; ---------- player actions ----------
(define-public (claim)
  (begin
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (contract-call? .mine-referral is-member tx-sender) ERR-NO-REFERRER)
    (asserts! (not (can-import tx-sender)) ERR-CLAIMED)              ;; old players import their own level instead
    (asserts! (map-insert claimed tx-sender true) ERR-CLAIMED)
    (let ((id (try! (mint-hammer tx-sender u1))))
      (print {event: "hammer-claim", who: tx-sender, id: id})
      (ok id))))

(define-public (buy-hammer (max-price uint))
  (let ((price (var-get new-price)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (contract-call? .mine-referral is-member tx-sender) ERR-NO-REFERRER)
    (asserts! (<= price max-price) ERR-PRICE-CHANGED)
    (let ((sp (try! (pay-hamr-split price))) (id (try! (mint-hammer tx-sender u1))))
      (print {event: "hammer-buy-new", who: tx-sender, id: id, paid: price, burned: (get burned sp), dev: (get dev sp)})
      (ok {id: id, paid: price, burned: (get burned sp), dev: (get dev sp)}))))

(define-private (level-up (id uint) (h {level: uint, dur: uint, born: uint}))
  (let ((nl (+ (get level h) u1)))
    (map-set hammers id (merge h {level: nl, dur: (+ (get dur h) (- (cap-of nl) (cap-of (get level h))))}))
    nl))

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

;; repair to full: fee 100% burned by the owner. Never paused.
(define-public (repair (id uint) (max-fee uint))
  (let ((h (try! (own-hammer tx-sender id))) (fee (repair-fee id)) (cap (cap-of (get level h))))
    (asserts! (< (get dur h) cap) ERR-FULL)
    (asserts! (<= fee max-fee) ERR-PRICE-CHANGED)
    (try! (contract-call? .hamr5-token burn fee))
    (map-set hammers id (merge h {dur: cap}))
    (var-set burned-total (+ (var-get burned-total) fee))
    (var-set repaired (+ (var-get repaired) u1))
    (print {event: "hammer-repair", who: tx-sender, id: id, fee: fee, burned: fee, dur: cap})
    (ok {fee: fee, dur: cap})))

(define-public (forge (a uint) (b uint) (max-fee uint))
  (let ((who tx-sender)
        (ha (try! (own-hammer who a)))
        (hb (try! (own-hammer who b)))
        (lvl (get level ha))
        (fee (forge-fee lvl))
        (was-eq (or (is-eq (map-get? equipped who) (some a)) (is-eq (map-get? equipped who) (some b)))))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (not (is-eq a b)) (is-eq lvl (get level hb)) (< lvl MAX-LEVEL)) ERR-FORGE)
    (asserts! (and (is-none (map-get? listing a)) (is-none (map-get? listing b))) ERR-LISTED)
    (asserts! (<= fee max-fee) ERR-PRICE-CHANGED)
    (let ((sp (try! (pay-hamr-split fee))))
      (try! (nft-burn? hammer a who))
      (try! (nft-burn? hammer b who))
      (map-delete hammers a) (map-delete hammers b)
      (drop-owned who a) (drop-owned who b)
      (var-set live (- (var-get live) u2))
      (let ((id (try! (mint-hammer who (+ lvl u1)))))
        (if was-eq (map-set equipped who id) true)
        (var-set forged (+ (var-get forged) u1))
        (print {event: "hammer-forge", who: who, burned-ids: (list a b), id: id, level: (+ lvl u1), fee: fee, burned: (get burned sp), dev: (get dev sp)})
        (ok {id: id, level: (+ lvl u1), fee: fee, burned: (get burned sp), dev: (get dev sp)})))))

(define-public (equip (id uint))
  (begin
    (try! (own-hammer tx-sender id))
    (print {event: "hammer-equip", who: tx-sender, id: id})
    (ok (map-set equipped tx-sender id))))

;; ---------- resale (5% fee, 100% burned / buyback reserve) ----------
(define-public (list-hammer (id uint) (price uint) (in-stx bool))
  (begin
    (try! (own-hammer tx-sender id))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (> price u0) ERR-BAD-PARAM)
    (map-set listing id {seller: tx-sender, price: price, in-stx: in-stx})
    (print {event: "hammer-list", id: id, seller: tx-sender, price: price, in-stx: in-stx})
    (ok id)))
;; never paused
(define-public (cancel-listing (id uint))
  (let ((l (unwrap! (map-get? listing id) ERR-NOT-LISTED)))
    (asserts! (is-eq (get seller l) tx-sender) ERR-NOT-OWNER)
    (ok (map-delete listing id))))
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
        (if (> fee u0) (begin (try! (contract-call? .hamr5-burner deposit-reserve fee)) true) true)
        (try! (stx-transfer? to-seller buyer seller)))
      (begin
        (if (> fee u0) (try! (contract-call? .hamr5-token burn fee)) true)
        (try! (contract-call? .hamr5-token transfer to-seller buyer seller none))))
    (if (get in-stx l) true (var-set burned-total (+ (var-get burned-total) fee)))
    (try! (nft-transfer? hammer id seller buyer))
    (map-delete listing id)
    (drop-owned seller id)
    (try! (add-owned buyer id))
    (if (is-none (map-get? equipped buyer)) (map-set equipped buyer id) true)
    (map-insert claimed-at buyer stacks-block-height)
    (print {event: "hammer-sale", id: id, seller: seller, buyer: buyer, price: price, in-stx: (get in-stx l), fee: fee, to-seller: to-seller})
    (ok {fee: fee, to-seller: to-seller})))

;; ---------- skins (HAMR only, 50% burned + 50% dev; owned skins from hamr3-skins / hamr2-hammer count) ----------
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
;; never paused
(define-public (use-skin (skin uint))
  (begin
    (asserts! (or (is-eq skin u0) (has-skin tx-sender skin)) ERR-NO-SKIN)
    (ok (map-set active-skin tx-sender skin))))

;; ---------- mining hook (hamr5-core only) ----------
;; Imports the miner's hamr2 hammer on first use, then spends 1 durability of the equipped hammer.
;; `share` = the miner's block share before any low-durability cut; records what the hammer actually earned.
(define-public (on-mine (who principal) (share uint))
  (begin
    (asserts! (is-eq contract-caller .hamr5-core) ERR-NOT-AUTHORIZED)
    (if (can-import who) (begin (try! (import-inner who)) true) true)
    (let ((id (unwrap! (map-get? equipped who) ERR-NO-HAMMER))
          (h (unwrap! (map-get? hammers id) ERR-NO-HAMMER))
          (cap (cap-of (get level h)))
          (low (< (* (get dur h) u100) (* cap LOW-PCT)))
          (earned (if low (/ share u2) share))
          (k {id: id, day: (get-day)}))
      (asserts! (> (get dur h) u0) ERR-BROKEN)
      (map-set hammers id (merge h {dur: (- (get dur h) u1)}))
      (map-set yield k (+ earned (default-to u0 (map-get? yield k))))
      (ok {id: id, level: (get level h), low: low, dur: (- (get dur h) u1)}))))

;; ---------- admin: prices and pause only ----------
(define-public (set-paused (on bool))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "hammer-paused", on: on}) (ok (var-set paused on))))
(define-public (set-new-price (p uint))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (asserts! (and (> p u0) (<= p MAX-PRICE)) ERR-BAD-PARAM) (ok (var-set new-price p))))
(define-public (set-price (lvl uint) (mine-price uint) (stx-price uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= lvl u2) (<= lvl MAX-LEVEL) (> mine-price u0) (<= mine-price MAX-PRICE) (> stx-price u0) (<= stx-price MAX-STX-PRICE)) ERR-BAD-PARAM)
    (map-set price-mine lvl mine-price)
    (ok (map-set price-stx lvl stx-price))))
(define-public (set-skin-price (skin uint) (price uint))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= skin u1) (<= skin u8) (> price u0) (<= price MAX-PRICE)) ERR-BAD-PARAM)
    (ok (map-set skin-price skin price))))
(define-read-only (is-paused) (var-get paused))
