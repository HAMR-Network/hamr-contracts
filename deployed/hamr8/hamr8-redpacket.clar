;; hamr8-redpacket (v5, 2026-12-13; was hamr5): hamr2-redpacket redeployed on the v4 token (hamr8-token) and v4 core/hammer/burner; logic unchanged.
;; Thunder Hammer (HAMR) chat red packets, testnet (hamr8-redpacket), 2026-12-11.
;;
;;  - create: the SENDER signs; the whole total moves from the sender into this contract (escrow).
;;      kind random = "lucky draw" (random share per claim), equal = every share the same (last share takes the rounding rest).
;;      1-100 shares, every share >= 0.01 HAMR, total <= 100,000 HAMR. Expires 24 h (86,400 s of block time) after creation.
;;  - claim: the CLAIMER signs (direct call only, no contract relays); one claim per address per packet; only before expiry.
;;  - refund: after expiry, anyone may trigger it, but the unclaimed rest is ALWAYS paid to the packet's sender, never elsewhere.
;;  - The owner can only pause NEW packets (set-paused). Claims and refunds are never paused.
;;    There is no function that lets the owner (or anyone) move escrowed HAMR anywhere except: share -> claimer, rest -> sender.
;;  - No fee, no minting, no burning.
;;
;; Randomness (lucky draw), commit-reveal since the 2026-12-13 security review: a lucky-draw claim only RESERVES a share
;; (claimed shows 0 while pending). Its amount is drawn one Stacks block later from the id-header-hash of the block that
;; CONTAINS the claim tx (unknown when the tx is sent), and paid by settle (anyone; also run automatically by the next
;; claim and by refund). Pending claims settle strictly in claim order, so a post-condition abort can no longer be used
;; to retry for a bigger share. Equal-split packets pay immediately as before.

(define-constant OWNER tx-sender)
(define-constant MIN-SHARE u1000000)          ;; 0.01 HAMR (8 decimals)
(define-constant MAX-COUNT u100)
(define-constant MAX-TOTAL u10000000000000)   ;; 100,000 HAMR
(define-constant TTL u86400)                  ;; 24 hours in seconds (stacks-block-time)

(define-constant ERR-NOT-AUTHORIZED (err u900))
(define-constant ERR-PAUSED (err u901))
(define-constant ERR-COUNT (err u902))
(define-constant ERR-TOTAL-LOW (err u903))
(define-constant ERR-TOTAL-HIGH (err u904))
(define-constant ERR-NO-PACKET (err u905))
(define-constant ERR-EXPIRED (err u906))
(define-constant ERR-EMPTY (err u907))
(define-constant ERR-CLAIMED (err u908))
(define-constant ERR-NOT-EXPIRED (err u909))
(define-constant ERR-NOTHING (err u910))
(define-constant ERR-DIRECT (err u911))
(define-constant ERR-PENDING (err u912))
(define-constant STEPS (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9))

(define-data-var paused bool false)
(define-data-var last-id uint u0)

(define-map packets uint
  {sender: principal, total: uint, count: uint, random: bool, left: uint, left-count: uint,
   created: uint, expires: uint, height: uint, refunded: uint})
(define-map claimed {id: uint, who: principal} uint)                     ;; 0 while a lucky-draw claim is pending
(define-map claim-at {id: uint, n: uint} {who: principal, amount: uint, t: uint})
;; lucky draw: claims made (n < count - left-count) but not yet settled (n >= next-settle)
(define-map pend {id: uint, n: uint} {who: principal, at: uint})
(define-map next-settle uint uint)

(define-private (is-owner) (and (is-eq tx-sender OWNER) (is-eq contract-caller OWNER)))
(define-private (min-u (a uint) (b uint)) (if (< a b) a b))
(define-private (now) stacks-block-time)

;; ---------- read-only ----------
(define-read-only (get-packet (id uint)) (map-get? packets id))
(define-read-only (get-packets (ids (list 50 uint))) (map get-packet ids))
(define-read-only (get-claimed (id uint) (who principal)) (map-get? claimed {id: id, who: who}))
(define-read-only (get-claim-at (k {id: uint, n: uint})) (map-get? claim-at k))
(define-read-only (get-claims (keys (list 100 {id: uint, n: uint}))) (map get-claim-at keys))
(define-read-only (get-last-id) (var-get last-id))
(define-read-only (get-time) (now))
(define-read-only (get-config)
  {min-share: MIN-SHARE, max-count: MAX-COUNT, max-total: MAX-TOTAL, ttl: TTL, paused: (var-get paused), owner: OWNER, last-id: (var-get last-id), now: (now)})
;; one-call view for the chat card: packet + whether `who` already claimed (and how much)
(define-read-only (get-view (id uint) (who principal))
  {packet: (map-get? packets id), mine: (map-get? claimed {id: id, who: who}), now: (now)})
;; lucky draw settlement state: claims made / settled, and whether the oldest pending one can be settled now
(define-read-only (get-settle-state (id uint))
  (match (map-get? packets id) p
    (let ((made (- (get count p) (get left-count p))) (nx (default-to u0 (map-get? next-settle id))))
      (some {made: made, settled: nx, pending: (- made nx),
             ready: (match (map-get? pend {id: id, n: nx}) q (< (get at q) stacks-block-height) false)}))
    none))

;; ---------- helpers ----------
;; lucky-draw seed: the block that contains the claim tx (known only after that block exists)
(define-private (seed-of (id uint) (who principal) (n uint) (at uint))
  (let ((h (unwrap-panic (get-stacks-block-info? id-header-hash at))))
    (buff-to-uint-be (unwrap-panic (as-max-len? (unwrap-panic (slice? (sha256 (concat h (unwrap-panic (to-consensus-buff? {id: id, who: who, n: n})))) u0 u16)) u16)))))

;; lucky-draw share for settled claim n: `left` is still unpaid, `unsettled` = shares not yet settled (incl. this one).
;; left >= MIN-SHARE * unsettled always holds.
(define-private (lucky-share (left uint) (unsettled uint) (seed uint))
  (if (is-eq unsettled u1)
    left
    ;; uniform in [MIN, min(2 x average, left - MIN x (others))]
    (let ((cap (min-u (* u2 (/ left unsettled)) (- left (* MIN-SHARE (- unsettled u1))))))
      (if (<= cap MIN-SHARE) MIN-SHARE
        (+ MIN-SHARE (mod seed (+ (- cap MIN-SHARE) u1)))))))

;; equal split: every share total / count, the last one takes the rounding rest
(define-private (equal-share (p {sender: principal, total: uint, count: uint, random: bool, left: uint, left-count: uint,
                              created: uint, expires: uint, height: uint, refunded: uint}))
  (if (is-eq (get left-count p) u1) (get left p) (/ (get total p) (get count p))))

(define-private (pay (amt uint) (to principal))
  (begin (try! (as-contract? ((with-ft .hamr8-token "hamr" amt)) (try! (contract-call? .hamr8-token transfer amt tx-sender to none)))) (ok true)))

;; ---------- public ----------
(define-public (create (total uint) (count uint) (random bool))
  (let ((id (+ (var-get last-id) u1)) (who tx-sender) (t (now)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (>= count u1) (<= count MAX-COUNT)) ERR-COUNT)
    (asserts! (>= total (* count MIN-SHARE)) ERR-TOTAL-LOW)
    (asserts! (<= total MAX-TOTAL) ERR-TOTAL-HIGH)
    (try! (contract-call? .hamr8-token transfer total who current-contract none))
    (map-set packets id {sender: who, total: total, count: count, random: random, left: total, left-count: count,
                         created: t, expires: (+ t TTL), height: stacks-block-height, refunded: u0})
    (var-set last-id id)
    (print {event: "rp-create", id: id, sender: who, total: total, count: count, random: random, expires: (+ t TTL)})
    (ok id)))

;; settle the oldest pending lucky-draw claim of packet `id` if its block has passed (anyone; never paused)
(define-private (settle-inner (id uint))
  (let ((p (unwrap! (map-get? packets id) ERR-NO-PACKET))
        (nx (default-to u0 (map-get? next-settle id)))
        (q (unwrap! (map-get? pend {id: id, n: nx}) ERR-NOTHING)))
    (asserts! (< (get at q) stacks-block-height) ERR-PENDING)
    (let ((who (get who q))
          (amt (lucky-share (get left p) (- (get count p) nx) (seed-of id who nx (get at q))))
          (c (unwrap-panic (map-get? claim-at {id: id, n: nx}))))
      (try! (pay amt who))
      (map-set packets id (merge p {left: (- (get left p) amt)}))
      (map-set claimed {id: id, who: who} amt)
      (map-set claim-at {id: id, n: nx} (merge c {amount: amt}))
      (map-delete pend {id: id, n: nx})
      (map-set next-settle id (+ nx u1))
      (print {event: "rp-claim", id: id, who: who, amount: amt, n: nx, left: (- (get left p) amt), settled: true})
      (ok amt))))
(define-private (settle-fold (i uint) (acc {id: uint, n: uint}))
  (match (settle-inner (get id acc)) a (merge acc {n: (+ (get n acc) u1)}) e acc))
;; settles up to 10 pending claims of a packet; returns how many were settled
(define-public (settle (id uint))
  (ok (get n (fold settle-fold STEPS {id: id, n: u0}))))

(define-public (claim (id uint))
  (let ((p0 (unwrap! (map-get? packets id) ERR-NO-PACKET)) (who tx-sender) (t (now)))
    (asserts! (is-eq contract-caller tx-sender) ERR-DIRECT)
    (asserts! (< t (get expires p0)) ERR-EXPIRED)
    (asserts! (> (get left-count p0) u0) ERR-EMPTY)
    (asserts! (is-none (map-get? claimed {id: id, who: who})) ERR-CLAIMED)
    (if (get random p0) (begin (fold settle-fold (list u0 u1) {id: id, n: u0}) true) true)  ;; settle earlier claims first
    (let ((p (unwrap-panic (map-get? packets id))) (n (- (get count p) (get left-count p))))
      (map-set packets id (merge p {left-count: (- (get left-count p) u1)}))
      (if (get random p)
        (begin ;; reserve now, draw one block later
          (map-set pend {id: id, n: n} {who: who, at: stacks-block-height})
          (map-set claimed {id: id, who: who} u0)
          (map-set claim-at {id: id, n: n} {who: who, amount: u0, t: t})
          (print {event: "rp-claim-pending", id: id, who: who, n: n, reveal-after: stacks-block-height})
          (ok u0))
        (let ((amt (equal-share p)))
          (try! (pay amt who))
          (map-set packets id (merge p {left: (- (get left p) amt), left-count: (- (get left-count p) u1)}))
          (map-set claimed {id: id, who: who} amt)
          (map-set claim-at {id: id, n: n} {who: who, amount: amt, t: t})
          (print {event: "rp-claim", id: id, who: who, amount: amt, n: n, left: (- (get left p) amt)})
          (ok amt))))))

;; After expiry: anyone may trigger; pending lucky-draw claims are settled first, then the rest goes ONLY to the sender.
(define-public (refund (id uint))
  (begin
    (fold settle-fold STEPS {id: id, n: u0})
    (let ((p (unwrap! (map-get? packets id) ERR-NO-PACKET)) (rest (get left p))
          (nx (default-to u0 (map-get? next-settle id))))
      (asserts! (>= (now) (get expires p)) ERR-NOT-EXPIRED)
      (asserts! (or (not (get random p)) (is-eq nx (- (get count p) (get left-count p)))) ERR-PENDING)
      (asserts! (> rest u0) ERR-NOTHING)
      (try! (pay rest (get sender p)))
      (map-set packets id (merge p {left: u0, refunded: rest}))
      (print {event: "rp-refund", id: id, sender: (get sender p), amount: rest, by: tx-sender})
      (ok rest))))

;; ---------- owner (no access to escrow): pause NEW packets only ----------
(define-public (set-paused (on bool))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "rp-paused", on: on}) (ok (var-set paused on))))
