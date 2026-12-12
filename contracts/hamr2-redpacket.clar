;; Thunder Hammer (HAMR) chat red packets, testnet (hamr2-redpacket), 2026-12-11.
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
;; Randomness (lucky draw): sha256 of the previous Stacks block's id-header-hash + packet id + claimer + claim index + block time.
;; This is predictable to the block producer and can be "re-rolled" by a claimer whose transaction aborts on a post-condition
;; (the aborted claim is not recorded, the claimer pays the fee and may try again). Acceptable for testnet only;
;; mainnet needs commit-reveal / a future-block seed (see docs/SECURITY.md section 8).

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

(define-data-var paused bool false)
(define-data-var last-id uint u0)

(define-map packets uint
  {sender: principal, total: uint, count: uint, random: bool, left: uint, left-count: uint,
   created: uint, expires: uint, height: uint, refunded: uint})
(define-map claimed {id: uint, who: principal} uint)
(define-map claim-at {id: uint, n: uint} {who: principal, amount: uint, t: uint})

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

;; ---------- helpers ----------
(define-private (seed-of (id uint) (who principal) (n uint))
  (let ((h (default-to 0x00 (get-stacks-block-info? id-header-hash (- stacks-block-height u1)))))
    (buff-to-uint-be (unwrap-panic (as-max-len? (unwrap-panic (slice? (sha256 (concat h (unwrap-panic (to-consensus-buff? {id: id, who: who, n: n, t: (now)})))) u0 u16)) u16)))))

;; share for this claim. left >= MIN-SHARE * left-count always holds.
(define-private (share-of (p {sender: principal, total: uint, count: uint, random: bool, left: uint, left-count: uint,
                              created: uint, expires: uint, height: uint, refunded: uint}) (id uint) (who principal))
  (let ((left (get left p)) (lc (get left-count p)))
    (if (is-eq lc u1)
      left
      (if (get random p)
        ;; WeChat-style: uniform in [MIN, min(2 x average, left - MIN x (others))]
        (let ((cap (min-u (* u2 (/ left lc)) (- left (* MIN-SHARE (- lc u1))))))
          (if (<= cap MIN-SHARE) MIN-SHARE
            (+ MIN-SHARE (mod (seed-of id who (- (get count p) lc)) (+ (- cap MIN-SHARE) u1)))))
        (/ (get total p) (get count p))))))

(define-private (pay (amt uint) (to principal))
  (begin (try! (as-contract? ((with-ft .hamr2-token "hamr" amt)) (try! (contract-call? .hamr2-token transfer amt tx-sender to none)))) (ok true)))

;; ---------- public ----------
(define-public (create (total uint) (count uint) (random bool))
  (let ((id (+ (var-get last-id) u1)) (who tx-sender) (t (now)))
    (asserts! (not (var-get paused)) ERR-PAUSED)
    (asserts! (and (>= count u1) (<= count MAX-COUNT)) ERR-COUNT)
    (asserts! (>= total (* count MIN-SHARE)) ERR-TOTAL-LOW)
    (asserts! (<= total MAX-TOTAL) ERR-TOTAL-HIGH)
    (try! (contract-call? .hamr2-token transfer total who current-contract none))
    (map-set packets id {sender: who, total: total, count: count, random: random, left: total, left-count: count,
                         created: t, expires: (+ t TTL), height: stacks-block-height, refunded: u0})
    (var-set last-id id)
    (print {event: "rp-create", id: id, sender: who, total: total, count: count, random: random, expires: (+ t TTL)})
    (ok id)))

(define-public (claim (id uint))
  (let ((p (unwrap! (map-get? packets id) ERR-NO-PACKET)) (who tx-sender) (t (now)))
    (asserts! (is-eq contract-caller tx-sender) ERR-DIRECT)
    (asserts! (< t (get expires p)) ERR-EXPIRED)
    (asserts! (> (get left-count p) u0) ERR-EMPTY)
    (asserts! (is-none (map-get? claimed {id: id, who: who})) ERR-CLAIMED)
    (let ((amt (share-of p id who)) (n (- (get count p) (get left-count p))))
      (try! (pay amt who))
      (map-set packets id (merge p {left: (- (get left p) amt), left-count: (- (get left-count p) u1)}))
      (map-set claimed {id: id, who: who} amt)
      (map-set claim-at {id: id, n: n} {who: who, amount: amt, t: t})
      (print {event: "rp-claim", id: id, who: who, amount: amt, n: n, left: (- (get left p) amt)})
      (ok amt))))

;; After expiry: anyone may trigger; the rest goes ONLY to the packet's sender.
(define-public (refund (id uint))
  (let ((p (unwrap! (map-get? packets id) ERR-NO-PACKET)) (rest (get left p)))
    (asserts! (>= (now) (get expires p)) ERR-NOT-EXPIRED)
    (asserts! (> rest u0) ERR-NOTHING)
    (try! (pay rest (get sender p)))
    (map-set packets id (merge p {left: u0, refunded: rest}))
    (print {event: "rp-refund", id: id, sender: (get sender p), amount: rest, by: tx-sender})
    (ok rest)))

;; ---------- owner (no access to escrow): pause NEW packets only ----------
(define-public (set-paused (on bool))
  (begin (asserts! (is-owner) ERR-NOT-AUTHORIZED) (print {event: "rp-paused", on: on}) (ok (var-set paused on))))
