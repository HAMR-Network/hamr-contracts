;; Thunder Hammer (HAMR) mining settlement (hamr-claim).
;;
;; Mining runs off-chain: the game server keeps every player's mined HAMR in an off-chain "cart" balance. When a
;; player taps Claim, the server signs a voucher "address X has earned TOTAL HAMR in all" (cumulative) and the player
;; sends ONE transaction with it, paying the network fee in STX from their own wallet. This contract checks the voucher
;; and mints only the difference between TOTAL and what that address already claimed.
;;
;; What the server can NOT do, whatever it signs (all enforced here, none of it can be changed after deploy):
;;   1. Supply: the token mints only for this contract, never above 21,000,000 HAMR.
;;   2. Emission curve: total ever claimed <= the Bitcoin-style schedule since LAUNCH-TIME: one 60-second slot = one
;;      block of 50 HAMR, halving every 210,000 slots. Unclaimed slots can be claimed later, never early.
;;   3. Published books: total ever claimed <= the last checkpoint the server published on-chain, and every
;;      checkpoint's "credited" total is itself <= the emission curve at the time it is posted and can only grow.
;;   4. Speed limits: all addresses together receive at most 2 x one day's emission per UTC day; one address at most
;;      25% of one day's emission per UTC day for each day since its last claim (at most 30 days carried). When the day's
;;      total passes 1.5 x one day's emission the contract freezes claims by itself (the claim that crossed it completes).
;;  4b. Two keys: vouchers are signed by the server's hot key, checkpoints by a SECOND, separate key kept off the game
;;      server. A stolen voucher key alone can only claim what the last checkpoint still leaves unclaimed. A standby voucher
;;      key is registered at deploy: while claims are frozen, the owner or the guardian can switch to it at once.
;;   5. ONE claim = ONE transaction for the WHOLE cart: the voucher is cumulative, so any number of mined blocks is paid
;;      in a single call (one STX network fee). There is no per-block or per-address split. A claim is
;;      all-or-nothing: if the whole amount does not fit 2-4 right now it fails and nothing changes (the app checks the
;;      free read-only `preview` first and only asks the player to sign when the whole cart fits).
;;   6. No claim fee: the player receives the whole cart. The only cost is the Stacks network fee (STX) of the one
;;      claim transaction, paid by the player's own wallet.
;;   7. Block count: the voucher also carries the address's cumulative count of mined blocks. The increase is passed to
;;      hamr-node (40% of the node fee share is split by each node's own blocks per season) and hamr-pool (team
;;      points), and hamr-pass reads the cumulative count for season-pass progress. Only this contract can credit
;;      blocks there; a repeated or lower count is refused. Block counts are bounded: all addresses together can never be
;;      credited more blocks than 60-second slots have passed since LAUNCH-TIME, and a claim must pay at least a quarter
;;      of the current block reward per newly credited block.
;;   8. Ore: the voucher carries the address's cumulative ore found while mining (iron, gold, crystal, thunder, meteorite,
;;      ore6). Only
;;      the increase is minted (hamr-ore mints only for this contract). Fixed caps, per address and for everyone
;;      together: one ore at most per credited block, and the rarer kinds at most 30% / 8% / 2% of credited blocks
;;      (gold / crystal / thunder; plus a small fixed allowance). A lower count than before is refused.
;;      Thunder ore has a LIFETIME hard cap of THUNDER-CAP = 2,100 (decided 2026-12-17: Lv6 global cap 210 x 10 thunder
;;      per Lv6 fusion). Once 2,100 thunder have ever been minted, no claim mints any more thunder: the part of a voucher's
;;      thunder above what is left is simply not minted (no ore for that roll; nothing else is given instead), the rest
;;      of the claim goes through, and the skipped amount is counted in `thunder-forfeit`. Burning thunder (Lv6 fusion)
;;      never frees new supply. hamr-ore enforces the same cap on its own mint as a second lock.
;;      Thunder produced before launch on the pre-launch test chain counts against the same 2,100 (decided 2026-12-19):
;;      a one-time owner carry-over (import-thunder, then seal-thunder-import) mints what players still hold there and
;;      records the rest as burned; remaining = 2,100 - mined here - carried. Claims are refused until it is sealed.
;;  8b. Meteorite (kind 5) and ore6 (kind 6, display name in the app only): at most 0.5% of credited blocks each (per
;;      address: blocks x 50 / 10,000 + 2; everyone together: + 50), counted in the one-ore-per-block limit, and a LIFETIME
;;      hard cap RARE56-CAP = 2,100 each with exactly the thunder rules (excess not minted, counted in meteorite-forfeit /
;;      ore6-forfeit; hamr-ore refuses the excess as a second lock). Vouchers use domain "HAMR-claim-v3" (6 kinds).
;;   9. Hammer wear: the voucher may list up to 5 of the address's hammers with their cumulative wear (1 durability per
;;      block mined with that hammer). Only the increase is applied (hamr-hammer.claim-wear), and all increases together
;;      can't exceed the address's credited blocks (cumulative). A hammer that is listed for sale or no longer owned by the
;;      address is skipped and NOT recorded: that wear stays open in the server's books and follows the player (owed by the
;;      seller), never the buyer.
;;  9b. Lv6 fusion goes through fuse-lv6 here: the server's wear proof (voucher key, domain "HAMR-wear-v1", expiry) for
;;      exactly the input hammers is applied first, so hamr-hammer's "Lv5 durability >= 50%" check sees the real durability.
;;  10. Replay / cross-network: a voucher names this contract, the chain id, the address and an expiry height; it is
;;      cumulative, so sending it twice pays nothing the second time.
;; Emergency: the owner, the guardian (hamr-admin) or the freeze-only sentinel (the server's watchdog) can freeze claims
;; at once; only the owner unfreezes. While frozen, the owner or guardian may switch the voucher key to the pre-registered
;; standby key immediately. Any other key change (voucher / checkpoint / standby) goes through the same public time lock
;; as hamr-admin (owner proposes, owner or guardian may cancel, anyone executes after the delay).
;; The owner is read from hamr-admin (hand-over there is time-locked).
;; Nothing here holds STX or anyone's tokens. Spending off-chain balance in the game (upgrades, raids, shields) is
;; book-keeping on the server: that HAMR is simply never minted.

(define-constant LAUNCH-TIME u1798207200) ;; @CFG
(define-constant SIGNER0 0x0287c201c7209c8a8b359732d5510b2f7ea8913c420d4b2adf67a2135c0dfa87b9) ;; @CFG
(define-constant CP-SIGNER0 0x038f62ca0bbf3df3426a677bf8a238696a724445bcb01bdea82ae7a8322e19816f) ;; @CFG
(define-constant STANDBY0 0x0243771c5b734cc01618f45475ce38d8f40783a7847b0b415d1a822fbe433ee7e4) ;; @CFG
(define-constant SENTINEL0 'SP35JBDEY0RZMFR43MNDM6HC8MCBH3TMCPXZ8KY4D) ;; @CFG
(define-constant DAY-CAP-BPS u20000)         ;; all addresses together: 2 x one day's emission per UTC day
(define-constant TRIP-BPS u15000)            ;; auto-freeze once a UTC day's claims pass 1.5 x one day's emission
(define-constant ADDR-DAY-BPS u2500) ;; @CFG
(define-constant ADDR-CARRY-MAX u30)         ;; ... at most 30 days carried
(define-constant SPACING u60)                ;; seconds per emission slot
(define-constant HALVING u210000)            ;; slots per era
(define-constant REWARD0 u5000000000)        ;; 50 HAMR per slot in era 0
(define-constant MAX-SUPPLY u2100000000000000)
(define-constant DAY u86400)
(define-constant DOMAIN 0x48414d522d636c61696d2d7633) ;; "HAMR-claim-v3" (6 ore kinds; v2 = 4 kinds, never valid here)
(define-constant DOMAIN-CP 0x48414d522d636865636b706f696e742d7631) ;; "HAMR-checkpoint-v1"
(define-constant ERAS (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19 u20 u21 u22 u23 u24 u25 u26 u27 u28 u29 u30 u31 u32 u33))

(define-constant ERR-NOT-AUTHORIZED (err u3200))
(define-constant ERR-PAUSED (err u3201))
(define-constant ERR-EXPIRED (err u3202))
(define-constant ERR-BAD-SIG (err u3203))
(define-constant ERR-NOTHING (err u3204))
(define-constant ERR-LIMIT (err u3205))      ;; nothing fits today's limits / the curve / the checkpoint right now
(define-constant ERR-DIRECT-ONLY (err u3206))
(define-constant ERR-CHECKPOINT (err u3207))
(define-constant ERR-NONE (err u3208))
(define-constant ERR-EARLY (err u3209))
(define-constant ERR-PENDING (err u3210))
(define-constant ERR-BLOCKS (err u3212))     ;; block count over the slot clock / not backed by the paid amount / lower than before
(define-constant ERR-ORE (err u3213))        ;; ore count lower than before / above the fixed caps
(define-constant ERR-WEAR (err u3214))       ;; hammer wear lower than before / more than the newly credited blocks
(define-constant ERR-NOT-PAUSED (err u3215))
(define-constant ERR-NO-STANDBY (err u3216))
(define-constant ERR-WEAR-PROOF (err u3217))
(define-constant ERR-CARRY (err u3218))        ;; thunder carry-over: already sealed / zero row / over the cap / produced < imported
(define-constant ERR-CARRY-DUP (err u3219))    ;; thunder carry-over: this source address was already imported
(define-constant ERR-NOT-SEALED (err u3220))   ;; claims wait until seal-thunder-import has run (one time, at launch)  ;; fusion wear proof does not list exactly the input hammers / a proven hammer was skipped
(define-constant DOMAIN-WEAR 0x48414d522d776561722d7631) ;; "HAMR-wear-v1"

;; ore caps (fixed): cumulative ore of a kind <= credited blocks x BPS / 10,000 + allowance; all kinds together <= blocks
(define-constant ORE0 {iron: u0, gold: u0, crystal: u0, thunder: u0, meteorite: u0, ore6: u0})
(define-constant GOLD-BPS u3000)
(define-constant CRYSTAL-BPS u800)
(define-constant THUNDER-BPS u200)
(define-constant GOLD-ALLOW u5)
(define-constant CRYSTAL-ALLOW u3)
(define-constant THUNDER-ALLOW u2)
(define-constant METEORITE-BPS u50)           ;; kind 5: at most 0.5% of credited blocks (1 per 200)
(define-constant ORE6-BPS u50)                ;; kind 6: at most 0.5% of credited blocks (1 per 200)
(define-constant METEORITE-ALLOW u2)
(define-constant ORE6-ALLOW u2)
(define-constant GLOBAL-ALLOW u50)           ;; allowance for all addresses together (per rare kind)
(define-constant THUNDER-CAP u2100) ;; @CFG
(define-constant RARE56-CAP u2100) ;; @CFG lifetime cap of meteorite and of ore6, each

(define-data-var signer (buff 33) SIGNER0)
(define-data-var cp-signer (buff 33) CP-SIGNER0)
(define-data-var standby (optional (buff 33)) (some STANDBY0))
(define-data-var sentinel principal SENTINEL0)
(define-data-var pending-signer (optional {slot: uint, key: (buff 33), eta: uint}) none) ;; slot u0 voucher, u1 checkpoint, u2 standby
(define-map addr-day principal {day: uint, cap: uint, used: uint})
(define-data-var paused bool false)
(define-data-var total-claimed uint u0)
(define-data-var claim-count uint u0)
(define-data-var claimers uint u0)
(define-map claimed principal uint)                         ;; cumulative HAMR claimed by an address
(define-map claimed-blocks principal uint)                  ;; cumulative mined blocks credited for an address
(define-data-var total-blocks uint u0)
(define-map claimed-ore principal {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint})
(define-data-var total-ore {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint} ORE0)   ;; ore actually MINTED (all addresses)
(define-data-var thunder-forfeit uint u0)                   ;; voucher thunder not minted because THUNDER-CAP was reached
(define-data-var meteorite-forfeit uint u0)                 ;; voucher meteorite not minted because RARE56-CAP was reached
(define-data-var ore6-forfeit uint u0)                      ;; voucher ore6 not minted because RARE56-CAP was reached
;; THUNDER CARRY-OVER (one time, at launch): thunder already produced before launch on the pre-launch test chain.
;; Kept OUT of total-ore on purpose (total-ore feeds the everyone-together rate cap global-ore-fits).
(define-data-var thunder-carried uint u0)                   ;; produced before launch (minted there, incl. burned); set once by the seal
(define-data-var thunder-imported uint u0)                  ;; of that, still held by players and minted here by import-thunder
(define-data-var thunder-sealed bool false)                 ;; true after seal-thunder-import: import closed forever, claims open
(define-map thunder-src (buff 20) uint)                     ;; source address (hash160) -> amount imported (each source once)
(define-map wear-applied uint uint)                         ;; hammer id -> cumulative wear actually APPLIED on chain
(define-map wear-total principal uint)                      ;; address -> wear it applied through claims (<= its claimed blocks)
(define-map global-day uint uint)
(define-map claimer-at uint principal)                      ;; 1-based order of first claims (Genesis ranks)
(define-map claimer-index principal uint)
(define-data-var cp {seq: uint, credited: uint, spent: uint, root: (buff 32), at: uint} {seq: u0, credited: u0, spent: u0, root: 0x, at: u0})

;; ---------- emission curve ----------
(define-read-only (now) stacks-block-time)
(define-read-only (slots-at (t uint)) (if (> t LAUNCH-TIME) (/ (- t LAUNCH-TIME) SPACING) u0))
(define-private (era-sum (k uint) (acc {n: uint, sum: uint}))
  (let ((start (* k HALVING)) (n (get n acc)))
    (if (> n start)
      (let ((in-era (if (> (- n start) HALVING) HALVING (- n start))))
        (merge acc {sum: (+ (get sum acc) (* in-era (/ REWARD0 (pow u2 k))))}))
      acc)))
;; total HAMR the schedule allows after n slots (capped at 21M)
(define-read-only (emission-after (n uint))
  (let ((s (get sum (fold era-sum ERAS {n: n, sum: u0})))) (if (> s MAX-SUPPLY) MAX-SUPPLY s)))
(define-read-only (emission-at (t uint)) (emission-after (slots-at t)))
(define-read-only (emission-now) (emission-at stacks-block-time))
(define-read-only (reward-at-slot (n uint)) (let ((k (/ n HALVING))) (if (> k u33) u0 (/ REWARD0 (pow u2 k)))))
(define-read-only (day-emission) (* (/ DAY SPACING) (reward-at-slot (slots-at stacks-block-time))))
(define-read-only (global-day-cap) (/ (* (day-emission) DAY-CAP-BPS) u10000))
(define-read-only (trip-level) (/ (* (day-emission) TRIP-BPS) u10000))
;; one address's allowance for UTC day d: 25% of a day's emission x days since its last claim day (1..30)
(define-read-only (addr-room (who principal) (d uint))
  (let ((base (/ (* (day-emission) ADDR-DAY-BPS) u10000)) (r (map-get? addr-day who)))
    (match r x
      (if (is-eq (get day x) d)
        {day: d, cap: (get cap x), used: (get used x)}
        {day: d, cap: (* base (clamp-days (- d (get day x)))), used: u0})
      {day: d, cap: (* base (clamp-days (+ u1 (left d (day-of LAUNCH-TIME))))), used: u0})))
(define-private (clamp-days (n uint)) (if (< n u1) u1 (if (> n ADDR-CARRY-MAX) ADDR-CARRY-MAX n)))
(define-read-only (day-of (t uint)) (/ t DAY))

;; ---------- voucher hashing (the server signs exactly these 32 bytes) ----------
(define-read-only (voucher-hash (who principal) (total uint) (blocks uint) (ore {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint})
                                (wear (list 5 {id: uint, used: uint})) (expiry uint))
  (sha256 (concat DOMAIN (unwrap-panic (to-consensus-buff? {chain: chain-id, contract: current-contract, who: who, total: total, blocks: blocks,
                                                           ore: ore, wear: wear, expiry: expiry})))))
(define-read-only (checkpoint-hash (seq uint) (credited uint) (spent uint) (root (buff 32)))
  (sha256 (concat DOMAIN-CP (unwrap-panic (to-consensus-buff? {chain: chain-id, contract: current-contract, seq: seq, credited: credited, spent: spent, root: root})))))
(define-private (signed-by-signer (h (buff 32)) (sig (buff 65)))
  (match (secp256k1-recover? h sig) pk (is-eq pk (var-get signer)) e false))
(define-private (signed-by-cp (h (buff 32)) (sig (buff 65)))
  (match (secp256k1-recover? h sig) pk (is-eq pk (var-get cp-signer)) e false))

(define-private (min3 (a uint) (b uint) (c uint)) (let ((m (if (< a b) a b))) (if (< m c) m c)))
(define-private (left (cap uint) (used uint)) (if (> cap used) (- cap used) u0))

;; ---------- ore caps ----------
(define-private (cap-of (b uint) (bps uint) (allow uint)) (+ (/ (* b bps) u10000) allow))
(define-read-only (ore-sum (o {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint})) (+ (+ (get iron o) (get gold o)) (+ (get crystal o) (get thunder o)) (+ (get meteorite o) (get ore6 o))))
;; is cumulative ore `o` allowed for cumulative blocks `b` (one address)?
(define-read-only (ore-fits (o {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}) (b uint))
  (and (<= (ore-sum o) b)
       (<= (get gold o) (cap-of b GOLD-BPS GOLD-ALLOW))
       (<= (get crystal o) (cap-of b CRYSTAL-BPS CRYSTAL-ALLOW))
       (<= (get thunder o) (cap-of b THUNDER-BPS THUNDER-ALLOW))
       (<= (get meteorite o) (cap-of b METEORITE-BPS METEORITE-ALLOW))
       (<= (get ore6 o) (cap-of b ORE6-BPS ORE6-ALLOW))))
(define-read-only (global-ore-fits (o {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}) (b uint))
  (and (<= (ore-sum o) b)
       (<= (get gold o) (cap-of b GOLD-BPS GLOBAL-ALLOW))
       (<= (get crystal o) (cap-of b CRYSTAL-BPS GLOBAL-ALLOW))
       (<= (get thunder o) (cap-of b THUNDER-BPS GLOBAL-ALLOW))
       (<= (get meteorite o) (cap-of b METEORITE-BPS GLOBAL-ALLOW))
       (<= (get ore6 o) (cap-of b ORE6-BPS GLOBAL-ALLOW))))
(define-private (ore-ge (a {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}) (b {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}))
  (and (>= (get iron a) (get iron b)) (>= (get gold a) (get gold b)) (>= (get crystal a) (get crystal b)) (>= (get thunder a) (get thunder b))
       (>= (get meteorite a) (get meteorite b)) (>= (get ore6 a) (get ore6 b))))
(define-private (ore-sub (a {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}) (b {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}))
  {iron: (- (get iron a) (get iron b)), gold: (- (get gold a) (get gold b)), crystal: (- (get crystal a) (get crystal b)), thunder: (- (get thunder a) (get thunder b)),
   meteorite: (- (get meteorite a) (get meteorite b)), ore6: (- (get ore6 a) (get ore6 b))})
(define-private (ore-add (a {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}) (b {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}))
  {iron: (+ (get iron a) (get iron b)), gold: (+ (get gold a) (get gold b)), crystal: (+ (get crystal a) (get crystal b)), thunder: (+ (get thunder a) (get thunder b)),
   meteorite: (+ (get meteorite a) (get meteorite b)), ore6: (+ (get ore6 a) (get ore6 b))})
(define-private (mint-ore (kind uint) (n uint) (who principal))
  (if (> n u0) (contract-call? .hamr-ore mint kind n who) (ok true)))

;; thunder counted against the lifetime cap besides total-ore: before the seal what was imported, after it the produced amount
(define-read-only (thunder-carry) (if (var-get thunder-sealed) (var-get thunder-carried) (var-get thunder-imported)))
;; thunder still mintable, ever (lifetime cap; burns don't free supply): 2,100 - mined here - carried over
(define-read-only (thunder-left) (left THUNDER-CAP (+ (get thunder (var-get total-ore)) (thunder-carry))))
;; meteorite / ore6 still mintable, ever (lifetime cap RARE56-CAP each; burns don't free supply)
(define-read-only (meteorite-left) (left RARE56-CAP (get meteorite (var-get total-ore))))
(define-read-only (ore6-left) (left RARE56-CAP (get ore6 (var-get total-ore))))
;; the part of an ore increase `d` that is minted right now: everything, except thunder / meteorite / ore6 above what their
;; lifetime caps leave
(define-private (ore-mintable (d {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}))
  (let ((rt (thunder-left)) (rm (meteorite-left)) (r6 (ore6-left)))
    (merge d {thunder: (if (< (get thunder d) rt) (get thunder d) rt),
              meteorite: (if (< (get meteorite d) rm) (get meteorite d) rm),
              ore6: (if (< (get ore6 d) r6) (get ore6 d) r6)})))

;; ---------- hammer wear ----------
(define-private (wear-one (w {id: uint, used: uint}) (acc (response {who: principal, sum: uint} uint)))
  (match acc st
    (let ((id (get id w)) (prev (default-to u0 (map-get? wear-applied id))))
      (asserts! (>= (get used w) prev) ERR-WEAR)
      (let ((d (- (get used w) prev)))
        ;; recorded only when hamr-hammer applied it (owned by the claimer, not listed): skipped wear stays open off-chain
        (if (and (> d u0) (try! (contract-call? .hamr-hammer claim-wear (get who st) id d)))
          (begin
            (map-set wear-applied id (get used w))
            (ok (merge st {sum: (+ (get sum st) d)})))
          (ok st))))
    e (err e)))

;; what a claim with this voucher total would do right now (free read-only check the app runs before asking for a signature)
(define-read-only (preview (who principal) (total uint))
  (let ((prev (default-to u0 (map-get? claimed who)))
        (want (if (> total prev) (- total prev) u0))
        (d (day-of stacks-block-time))
        (tc (var-get total-claimed))
        (room-curve (left (emission-now) tc))
        (room-cp (left (- (get credited (var-get cp)) (get spent (var-get cp))) tc)) ;; REVIEW-2: spent in-game is never mintable
        (room-global (left (global-day-cap) (default-to u0 (map-get? global-day d))))
        (ar (addr-room who d))
        (room-addr (left (get cap ar) (get used ar)))
        (fits (and (> want u0) (<= want (min3 room-curve room-cp room-global)) (<= want room-addr) (not (var-get paused)) (var-get thunder-sealed))))
    {claimed: prev, want: want, fits: fits, receive: (if fits want u0), ok: fits, room-curve: room-curve, room-checkpoint: room-cp, room-global: room-global,
     room-address: room-addr, paused: (var-get paused), thunder-sealed: (var-get thunder-sealed)}))

;; ---------- player claim (player signs and pays the STX network fee) ----------
;; total / blocks / ore / wear are the address's CUMULATIVE values from the server's books; only increases are paid.
(define-public (claim (total uint) (blocks uint) (ore {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint})
                      (wear (list 5 {id: uint, used: uint})) (expiry uint) (sig (buff 65)))
  (let ((who tx-sender) (p (preview tx-sender total)) (pay (get want p)) (d (day-of stacks-block-time))
        (po (default-to ORE0 (map-get? claimed-ore tx-sender)))
        (pb (default-to u0 (map-get? claimed-blocks tx-sender))))
    (asserts! (is-eq contract-caller tx-sender) ERR-DIRECT-ONLY)
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (var-get thunder-sealed) ERR-NOT-SEALED)     ;; one-time thunder carry-over must be sealed first
    (asserts! (<= stacks-block-height expiry) ERR-EXPIRED)
    (asserts! (signed-by-signer (voucher-hash who total blocks ore wear expiry) sig) ERR-BAD-SIG)
    (asserts! (ore-ge ore po) ERR-ORE)
    (let ((dore (ore-sub ore po)) (nore (ore-sum (ore-sub ore po)))
          (mo (ore-mintable (ore-sub ore po)))                    ;; what is minted (thunder clipped at THUNDER-CAP)
          (tover (- (get thunder (ore-sub ore po)) (get thunder (ore-mintable (ore-sub ore po)))))
          (mover (- (get meteorite (ore-sub ore po)) (get meteorite (ore-mintable (ore-sub ore po)))))
          (sover (- (get ore6 (ore-sub ore po)) (get ore6 (ore-mintable (ore-sub ore po))))))
      ;; nothing to pay and nothing to mint -> refused (a thunder-only voucher after the cap is reached mints nothing)
      (asserts! (or (> pay u0) (> (ore-sum mo) u0)) ERR-NOTHING)
      (asserts! (or (is-eq pay u0) (get fits p)) ERR-LIMIT)
      ;; blocks (node activity, team points, pass progress)
      (asserts! (>= blocks pb) ERR-BLOCKS)
      (if (> blocks pb)
        (let ((db (- blocks pb)))
          (asserts! (<= (+ (var-get total-blocks) db) (slots-at stacks-block-time)) ERR-BLOCKS)
          (asserts! (>= (* pay u4) (* db (reward-at-slot (slots-at stacks-block-time)))) ERR-BLOCKS)
          (map-set claimed-blocks who blocks)
          (var-set total-blocks (+ (var-get total-blocks) db))
          (try! (contract-call? .hamr-node on-blocks who blocks))
          (try! (contract-call? .hamr-pool on-blocks who blocks))
          true)
        true)
      ;; hammer wear: all increases together <= newly credited blocks
      ;; applied wear of this address, cumulative, <= its cumulative credited blocks (skipped wear is not counted)
      (let ((w (try! (fold wear-one wear (ok {who: who, sum: u0})))) (wt (+ (default-to u0 (map-get? wear-total who)) (get sum w))))
        (asserts! (<= wt blocks) ERR-WEAR)
        (map-set wear-total who wt))
      ;; ore: fixed caps per address and for everyone together; thunder: lifetime hard cap (THUNDER-CAP)
      ;; The voucher's cumulative ore is recorded in full (so it can't be replayed); only `mo` is minted.
      (if (> nore u0)
        (let ((g (ore-add (var-get total-ore) mo)))
          (asserts! (ore-fits ore blocks) ERR-ORE)
          (asserts! (global-ore-fits g (var-get total-blocks)) ERR-ORE)
          (asserts! (<= (+ (get thunder g) (thunder-carry)) THUNDER-CAP) ERR-ORE)   ;; lifetime cap incl. the carried-over thunder
          (asserts! (<= (get meteorite g) RARE56-CAP) ERR-ORE)
          (asserts! (<= (get ore6 g) RARE56-CAP) ERR-ORE)
          (map-set claimed-ore who ore)
          (var-set total-ore g)
          (if (> tover u0)
            (begin (var-set thunder-forfeit (+ (var-get thunder-forfeit) tover))
                   (print {event: "thunder-cap-reached", who: who, not-minted: tover, minted-ever: (+ (get thunder g) (thunder-carry)), carried: (thunder-carry), cap: THUNDER-CAP}) true)
            true)
          (if (> mover u0)
            (begin (var-set meteorite-forfeit (+ (var-get meteorite-forfeit) mover))
                   (print {event: "rare-cap-reached", kind: u5, who: who, not-minted: mover, minted-ever: (get meteorite g), cap: RARE56-CAP}) true)
            true)
          (if (> sover u0)
            (begin (var-set ore6-forfeit (+ (var-get ore6-forfeit) sover))
                   (print {event: "rare-cap-reached", kind: u6, who: who, not-minted: sover, minted-ever: (get ore6 g), cap: RARE56-CAP}) true)
            true)
          (try! (mint-ore u1 (get iron mo) who))
          (try! (mint-ore u2 (get gold mo) who))
          (try! (mint-ore u3 (get crystal mo) who))
          (try! (mint-ore u4 (get thunder mo) who))
          (try! (mint-ore u5 (get meteorite mo) who))
          (try! (mint-ore u6 (get ore6 mo) who))
          true)
        true)
      (if (> pay u0)
        (begin
          (map-set claimed who (+ (get claimed p) pay))
          (map-set global-day d (+ pay (default-to u0 (map-get? global-day d))))
          (let ((ar (addr-room who d))) (map-set addr-day who (merge ar {used: (+ (get used ar) pay)})))
          (var-set total-claimed (+ (var-get total-claimed) pay))
          (try! (contract-call? .hamr-token mint pay who))   ;; the whole cart, no fee
          ;; anomaly: today's claims passed 1.5 x a day's emission -> freeze (this claim completes; owner reviews and unfreezes)
          (if (>= (default-to u0 (map-get? global-day d)) (trip-level))
            (begin (var-set paused true) (print {event: "claim-auto-freeze", day: d, claimed-today: (default-to u0 (map-get? global-day d))}) true)
            true)
          true)
        true)
      (var-set claim-count (+ (var-get claim-count) u1))
      (if (is-none (map-get? claimer-index who))
        (let ((i (+ (var-get claimers) u1))) (map-set claimer-index who i) (map-set claimer-at i who) (var-set claimers i) true)
        true)
      (print {event: "claim", who: who, total: total, blocks: blocks, ore: ore, ore-minted: mo, thunder-not-minted: tover, meteorite-not-minted: mover, ore6-not-minted: sover, paid: pay, claimed: (+ (get claimed p) pay)})
      (ok {paid: pay, claimed: (+ (get claimed p) pay), ore: mo, thunder-not-minted: tover, meteorite-not-minted: mover, ore6-not-minted: sover}))))

;; ---------- one-time thunder carry-over (owner, at launch; decided 2026-12-19) ----------
;; Thunder already mined before launch on the pre-launch test chain counts as produced here; what players still hold there
;; is minted to them once. import-thunder: owner only, before the seal, each source address once, every row > 0, all
;; rows together <= THUNDER-CAP; a bad row rolls back the whole batch. Rows go to hamr-ore.carry-mint (never total-ore,
;; claimed-ore or the vouchers' books). seal-thunder-import(produced): owner only, exactly once, imported <= produced <=
;; THUNDER-CAP; records produced, books produced - imported as burned on hamr-ore and closes the import forever.
(define-private (carry-one (r {to: principal, amount: uint, src: (buff 20)}) (acc (response uint uint)))
  (match acc n
    (begin
      (asserts! (> (get amount r) u0) ERR-CARRY)
      (asserts! (is-standard (get to r)) ERR-CARRY)
      (asserts! (<= (+ (var-get thunder-imported) (get amount r)) THUNDER-CAP) ERR-CARRY)
      (asserts! (map-insert thunder-src (get src r) (get amount r)) ERR-CARRY-DUP)
      (var-set thunder-imported (+ (var-get thunder-imported) (get amount r)))
      (try! (contract-call? .hamr-ore carry-mint (get amount r) (get to r)))
      (print {event: "thunder-import", to: (get to r), amount: (get amount r), src: (get src r)})
      (ok (+ n (get amount r))))
    e (err e)))
(define-public (import-thunder (rows (list 100 {to: principal, amount: uint, src: (buff 20)})))
  (begin
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get thunder-sealed)) ERR-CARRY)
    (fold carry-one rows (ok u0))))
(define-public (seal-thunder-import (produced uint))
  (let ((imp (var-get thunder-imported)))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get thunder-sealed)) ERR-CARRY)
    (asserts! (and (>= produced imp) (<= produced THUNDER-CAP)) ERR-CARRY)
    (var-set thunder-carried produced)
    (var-set thunder-sealed true)
    (try! (contract-call? .hamr-ore carry-burned (- produced imp)))
    (print {event: "thunder-import-sealed", produced: produced, imported: imp, burned-before-launch: (- produced imp), remaining: (thunder-left)})
    (ok produced)))
(define-read-only (get-thunder-src (src (buff 20))) (map-get? thunder-src src))

;; ---------- published books (anyone may submit; must carry the signer's signature) ----------
;; credited = all HAMR the server has ever credited to carts; spent = all of it players spent off-chain (never minted).
(define-public (post-checkpoint (seq uint) (credited uint) (spent uint) (root (buff 32)) (sig (buff 65)))
  (let ((c (var-get cp)))
    (asserts! (is-eq seq (+ (get seq c) u1)) ERR-CHECKPOINT)
    (asserts! (signed-by-cp (checkpoint-hash seq credited spent root) sig) ERR-BAD-SIG) ;; the SECOND key, not the voucher key
    (asserts! (and (>= credited (get credited c)) (>= spent (get spent c)) (<= spent credited)) ERR-CHECKPOINT)
    (asserts! (<= credited (emission-now)) ERR-CHECKPOINT)
    (asserts! (>= (- credited spent) (var-get total-claimed)) ERR-CHECKPOINT) ;; REVIEW-2: claimed <= credited - spent
    (var-set cp {seq: seq, credited: credited, spent: spent, root: root, at: stacks-block-height})
    (print {event: "checkpoint", seq: seq, credited: credited, spent: spent, root: root, claimed: (var-get total-claimed)})
    (ok seq)))

;; ---------- emergency + key rotation ----------
(define-private (owner-now) (contract-call? .hamr-admin get-owner))
(define-private (is-owner) (and (is-eq tx-sender (owner-now)) (is-eq contract-caller (owner-now))))
(define-private (is-guardian) (let ((g (get guardian (contract-call? .hamr-admin get-admin)))) (and (is-eq tx-sender g) (is-eq contract-caller g))))
(define-private (is-sentinel) (and (is-eq tx-sender (var-get sentinel)) (is-eq contract-caller (var-get sentinel))))
(define-public (freeze)
  (begin (asserts! (or (is-owner) (is-guardian) (is-sentinel)) ERR-NOT-AUTHORIZED) (print {event: "claim-freeze", by: tx-sender}) (ok (var-set paused true))))
(define-public (unfreeze)
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "claim-unfreeze"}) (ok (var-set paused false))))
;; the sentinel can only freeze; the owner may replace it at once (worst case a bad sentinel freezes claims)
(define-public (set-sentinel (who principal))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "claim-sentinel", who: who}) (ok (var-set sentinel who))))
;; while frozen: switch the voucher key to the pre-registered standby key at once (owner or guardian); the standby slot empties
(define-public (activate-standby)
  (let ((k (unwrap! (var-get standby) ERR-NO-STANDBY)))
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (var-get paused) ERR-NOT-PAUSED)
    (var-set signer k)
    (var-set standby none)
    (print {event: "claim-standby-activated", key: k})
    (ok k)))
;; time-locked key change: slot u0 voucher key, u1 checkpoint key, u2 standby key
(define-private (propose-key (slot uint) (key (buff 33)))
  (let ((eta (+ burn-block-height (get delay (contract-call? .hamr-admin get-admin)))))
    (asserts! (is-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (var-get pending-signer)) ERR-PENDING)
    (var-set pending-signer (some {slot: slot, key: key, eta: eta}))
    (print {event: "claim-propose-signer", slot: slot, key: key, eta: eta})
    (ok eta)))
(define-public (propose-signer (key (buff 33))) (propose-key u0 key))
(define-public (propose-cp-signer (key (buff 33))) (propose-key u1 key))
(define-public (propose-standby (key (buff 33))) (propose-key u2 key))
(define-public (cancel-signer)
  (begin
    (asserts! (or (is-owner) (is-guardian)) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (var-get pending-signer)) ERR-NONE)
    (var-set pending-signer none)
    (print {event: "claim-cancel-signer", by: tx-sender})
    (ok true)))
(define-public (execute-signer)
  (let ((p (unwrap! (var-get pending-signer) ERR-NONE)) (k (get key p)) (slot (get slot p)))
    (asserts! (>= burn-block-height (get eta p)) ERR-EARLY)
    (if (is-eq slot u0) (var-set signer k) (if (is-eq slot u1) (var-set cp-signer k) (var-set standby (some k))))
    (var-set pending-signer none)
    (print {event: "claim-signer", slot: slot, key: k})
    (ok k)))

;; ---------- read-only ----------
(define-read-only (get-claimed (who principal)) (default-to u0 (map-get? claimed who)))
(define-read-only (get-claimed-blocks (who principal)) (default-to u0 (map-get? claimed-blocks who)))
(define-read-only (get-claimed-ore (who principal)) (default-to ORE0 (map-get? claimed-ore who)))
(define-read-only (get-wear-applied (id uint)) (default-to u0 (map-get? wear-applied id)))
(define-read-only (get-wear-total (who principal)) (default-to u0 (map-get? wear-total who)))

;; ---------- Lv6 fusion with the server's wear proof (2026-12-18) ----------
;; The server signs, with the voucher key, the cumulative wear it has booked for each input hammer. That wear is applied to
;; the hammers first (exactly like a claim would, recorded in wear-applied), then hamr-hammer.fuse-lv6 runs (fee, thunder,
;; cooldown, Lv6 cap and its >= 50% durability check on the real durability). A proof value at or below what is already
;; applied changes nothing. Proof wear is not counted in wear-total (the hammers are burned by the same transaction).
(define-read-only (wear-proof-hash (who principal) (wear (list 10 {id: uint, used: uint})) (expiry uint))
  (sha256 (concat DOMAIN-WEAR (unwrap-panic (to-consensus-buff? {chain: chain-id, contract: current-contract, who: who, wear: wear, expiry: expiry})))))
(define-private (wear-id (w {id: uint, used: uint})) (get id w))
(define-private (proof-one (w {id: uint, used: uint}) (acc (response principal uint)))
  (match acc who
    (let ((id (get id w)) (prev (default-to u0 (map-get? wear-applied id))))
      (if (> (get used w) prev)
        (begin
          (asserts! (try! (contract-call? .hamr-hammer claim-wear who id (- (get used w) prev))) ERR-WEAR-PROOF)
          (map-set wear-applied id (get used w))
          (ok who))
        (ok who)))
    e (err e)))
(define-public (fuse-lv6 (ids (list 10 uint)) (max-fee uint) (wear (list 10 {id: uint, used: uint})) (expiry uint) (sig (buff 65)))
  (let ((who tx-sender))
    (asserts! (is-eq contract-caller tx-sender) ERR-DIRECT-ONLY)
    (asserts! (not (var-get paused)) ERR-PAUSED)            ;; claims frozen (key under suspicion) -> no proofs either
    (asserts! (<= stacks-block-height expiry) ERR-EXPIRED)
    (asserts! (is-eq (map wear-id wear) ids) ERR-WEAR-PROOF)
    (asserts! (signed-by-signer (wear-proof-hash who wear expiry) sig) ERR-BAD-SIG)
    (try! (fold proof-one wear (ok who)))
    (print {event: "fuse-wear-proof", who: who, wear: wear})
    (contract-call? .hamr-hammer fuse-lv6 ids max-fee)))
(define-read-only (get-ore-info)
  {total: (var-get total-ore), total-blocks: (var-get total-blocks),
   caps: {gold-bps: GOLD-BPS, crystal-bps: CRYSTAL-BPS, thunder-bps: THUNDER-BPS, gold-allow: GOLD-ALLOW, crystal-allow: CRYSTAL-ALLOW,
          thunder-allow: THUNDER-ALLOW, global-allow: GLOBAL-ALLOW, thunder-cap: THUNDER-CAP,
          meteorite-bps: METEORITE-BPS, ore6-bps: ORE6-BPS, meteorite-allow: METEORITE-ALLOW, ore6-allow: ORE6-ALLOW, rare56-cap: RARE56-CAP}})
;; thunder ore lifetime supply (decided 2026-12-17): cap 2,100; minted = ever minted (burns are NOT subtracted);
;; remaining = how many can still be minted, ever; forfeited = voucher thunder skipped because the cap was reached
;; minted = mined here + carried over (produced before launch); mined = mined here only; carried / imported / sealed: carry-over
(define-read-only (get-thunder-supply)
  {cap: THUNDER-CAP, minted: (+ (get thunder (var-get total-ore)) (thunder-carry)), remaining: (thunder-left), forfeited: (var-get thunder-forfeit),
   mined: (get thunder (var-get total-ore)), carried: (var-get thunder-carried), imported: (var-get thunder-imported), sealed: (var-get thunder-sealed)})
;; meteorite (kind 5) / ore6 (kind 6) lifetime supply (decided 2026-12-18): cap 2,100 each, same meaning as get-thunder-supply
(define-read-only (get-meteorite-supply)
  {cap: RARE56-CAP, minted: (get meteorite (var-get total-ore)), remaining: (meteorite-left), forfeited: (var-get meteorite-forfeit)})
(define-read-only (get-ore6-supply)
  {cap: RARE56-CAP, minted: (get ore6 (var-get total-ore)), remaining: (ore6-left), forfeited: (var-get ore6-forfeit)})
;; all three capped kinds in one read (app: warehouse / mining page)
(define-read-only (get-capped-supply)
  {thunder: (get-thunder-supply), meteorite: (get-meteorite-supply), ore6: (get-ore6-supply)})
;; what a claim of cumulative ore `ore` by `who` would mint right now (app check before asking for a signature)
(define-read-only (preview-ore (who principal) (ore {iron: uint, gold: uint, crystal: uint, thunder: uint, meteorite: uint, ore6: uint}))
  (let ((po (default-to ORE0 (map-get? claimed-ore who))))
    (if (ore-ge ore po)
      (let ((d (ore-sub ore po)) (m (ore-mintable (ore-sub ore po))))
        (some {mint: m, thunder-not-minted: (- (get thunder d) (get thunder m)), thunder-remaining: (thunder-left),
               meteorite-not-minted: (- (get meteorite d) (get meteorite m)), meteorite-remaining: (meteorite-left),
               ore6-not-minted: (- (get ore6 d) (get ore6 m)), ore6-remaining: (ore6-left)}))
      none)))
(define-read-only (get-claimers) (var-get claimers))
(define-read-only (claimer-of (i uint)) (map-get? claimer-at i))
(define-read-only (get-claimer-index (who principal)) (map-get? claimer-index who))
(define-read-only (get-checkpoint) (var-get cp))
(define-read-only (get-info)
  {launch-time: LAUNCH-TIME, spacing: SPACING, halving: HALVING, reward0: REWARD0, max-supply: MAX-SUPPLY,
   global-day-cap: (global-day-cap), trip-level: (trip-level), addr-day-bps: ADDR-DAY-BPS, cp-signer: (var-get cp-signer),
   standby: (var-get standby), sentinel: (var-get sentinel), emission-now: (emission-now), total-claimed: (var-get total-claimed),
   claims: (var-get claim-count), total-blocks: (var-get total-blocks), claimers: (var-get claimers), signer: (var-get signer), pending-signer: (var-get pending-signer),
   paused: (var-get paused), checkpoint: (var-get cp), now: stacks-block-time})
(define-read-only (get-addr-room (who principal)) (let ((ar (addr-room who (day-of stacks-block-time)))) (merge ar {room: (left (get cap ar) (get used ar))})))
(define-read-only (get-day-claimed (d uint)) (default-to u0 (map-get? global-day d)))
