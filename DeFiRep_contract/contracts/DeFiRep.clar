;; title: DeFiRep
;; version: 1.0.0
;; summary: DeFi Interaction Reputation Contract
;; description: Tracks DeFi interactions, liquidation events, and computes
;;              dynamic risk scores for protocol participants on Stacks.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; --- Error codes ---
(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-ALREADY-REGISTERED   (err u101))
(define-constant ERR-NOT-REGISTERED       (err u102))
(define-constant ERR-INVALID-INTERACTION  (err u103))
(define-constant ERR-INVALID-AMOUNT       (err u104))
(define-constant ERR-PARTICIPANT-BANNED   (err u105))
(define-constant ERR-PROTOCOL-PAUSED      (err u106))

;; --- Interaction type identifiers ---
(define-constant INTERACTION-LEND              u1)
(define-constant INTERACTION-BORROW            u2)
(define-constant INTERACTION-REPAY             u3)
(define-constant INTERACTION-PROVIDE-LIQUIDITY u4)
(define-constant INTERACTION-REMOVE-LIQUIDITY  u5)
(define-constant INTERACTION-SWAP              u6)

;; --- Reputation score bounds ---
(define-constant INITIAL-REPUTATION u500)
(define-constant MAX-REPUTATION     u1000)
(define-constant MIN-REPUTATION     u0)

;; --- Risk score bounds ---
(define-constant INITIAL-RISK u100)
(define-constant MAX-RISK     u1000)
(define-constant MIN-RISK     u0)

;; --- Reputation adjustments per interaction type ---
(define-constant LEND-REP-BOOST      u10)
(define-constant BORROW-REP-BOOST    u5)
(define-constant REPAY-REP-BOOST     u15)
(define-constant LIQUIDITY-REP-BOOST u12)
(define-constant SWAP-REP-BOOST      u3)

;; --- Liquidation impact ---
(define-constant LIQUIDATION-REP-PENALTY  u75)
(define-constant LIQUIDATION-RISK-GAIN    u100)

;; --- Risk reduction per positive action ---
(define-constant REPAY-RISK-REDUCTION u10)
(define-constant LEND-RISK-REDUCTION  u5)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var total-participants  uint u0)
(define-data-var total-liquidations  uint u0)
(define-data-var total-interactions  uint u0)
(define-data-var protocol-paused     bool false)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Core participant profile - reputation, risk, and interaction counters
(define-map participant-profiles
  { participant: principal }
  {
    reputation-score:   uint,   ;; 0-1000, starts at 500
    risk-score:         uint,   ;; 0-1000, starts at 100
    total-interactions: uint,
    liquidation-count:  uint,
    lend-count:         uint,
    borrow-count:       uint,
    repay-count:        uint,
    liquidity-count:    uint,
    swap-count:         uint,
    total-volume:       uint,   ;; cumulative token units across all interactions
    is-active:          bool,
    is-banned:          bool,
    registered-at:      uint,   ;; block height of registration
    last-interaction:   uint    ;; block height of most recent interaction
  }
)

;; Immutable log of every recorded DeFi interaction
(define-map interaction-records
  { interaction-id: uint }
  {
    participant:      principal,
    interaction-type: uint,
    amount:           uint,
    block-height:     uint,
    protocol:         (string-ascii 64)
  }
)

;; Immutable log of every recorded liquidation event
(define-map liquidation-events
  { event-id: uint }
  {
    participant:  principal,
    liquidator:   principal,
    amount:       uint,
    block-height: uint,
    protocol:     (string-ascii 64)
  }
)

;; Protocols authorised to submit interaction and liquidation reports
(define-map authorized-protocols
  { protocol: principal }
  { is-authorized: bool, name: (string-ascii 64) }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

;; The contract owner OR any authorised protocol address may report data
(define-private (is-authorized-reporter)
  (or
    (is-contract-owner)
    (default-to
      false
      (get is-authorized (map-get? authorized-protocols { protocol: tx-sender }))
    )
  )
)

;; Prevent uint overflow above a ceiling
(define-private (safe-add (a uint) (b uint) (ceiling uint))
  (let ((result (+ a b)))
    (if (> result ceiling) ceiling result)
  )
)

;; Prevent uint underflow below a floor
(define-private (safe-sub (a uint) (b uint) (floor uint))
  (if (> b a)
    floor
    (let ((result (- a b)))
      (if (< result floor) floor result)
    )
  )
)

;; Dynamic risk score:
;;   base = INITIAL-RISK + (liquidations * LIQUIDATION-RISK-GAIN)
;;   reduction = (repays * REPAY-RISK-REDUCTION) + (lends * LEND-RISK-REDUCTION)
;;   final = clamp(base - reduction, MIN-RISK, MAX-RISK)
(define-private (calculate-risk-score
    (liquidations uint)
    (repays       uint)
    (lends        uint)
  )
  (let (
    (base-risk      (+ INITIAL-RISK (* liquidations LIQUIDATION-RISK-GAIN)))
    (risk-reduction (+ (* repays REPAY-RISK-REDUCTION) (* lends LEND-RISK-REDUCTION)))
    (raw-risk       (if (> risk-reduction base-risk)
                      MIN-RISK
                      (- base-risk risk-reduction)))
  )
    (if (> raw-risk MAX-RISK) MAX-RISK raw-risk)
  )
)

;; Map an interaction type to its reputation boost (returns u0 for unknowns)
(define-private (rep-boost-for (interaction-type uint))
  (if (is-eq interaction-type INTERACTION-LEND)
    LEND-REP-BOOST
    (if (is-eq interaction-type INTERACTION-BORROW)
      BORROW-REP-BOOST
      (if (is-eq interaction-type INTERACTION-REPAY)
        REPAY-REP-BOOST
        (if (or
              (is-eq interaction-type INTERACTION-PROVIDE-LIQUIDITY)
              (is-eq interaction-type INTERACTION-REMOVE-LIQUIDITY))
          LIQUIDITY-REP-BOOST
          (if (is-eq interaction-type INTERACTION-SWAP)
            SWAP-REP-BOOST
            u0
          )
        )
      )
    )
  )
)

;; Validate that the supplied type is one of the six known interaction types
(define-private (valid-interaction-type (t uint))
  (or
    (is-eq t INTERACTION-LEND)
    (is-eq t INTERACTION-BORROW)
    (is-eq t INTERACTION-REPAY)
    (is-eq t INTERACTION-PROVIDE-LIQUIDITY)
    (is-eq t INTERACTION-REMOVE-LIQUIDITY)
    (is-eq t INTERACTION-SWAP)
  )
)

;; ============================================================
;; PUBLIC FUNCTIONS
;; ============================================================

;; Register the caller as a new reputation participant.
(define-public (register-participant)
  (let ((caller tx-sender))
    (asserts! (not (var-get protocol-paused)) ERR-PROTOCOL-PAUSED)
    (asserts!
      (is-none (map-get? participant-profiles { participant: caller }))
      ERR-ALREADY-REGISTERED
    )
    (map-set participant-profiles
      { participant: caller }
      {
        reputation-score:   INITIAL-REPUTATION,
        risk-score:         INITIAL-RISK,
        total-interactions: u0,
        liquidation-count:  u0,
        lend-count:         u0,
        borrow-count:       u0,
        repay-count:        u0,
        liquidity-count:    u0,
        swap-count:         u0,
        total-volume:       u0,
        is-active:          true,
        is-banned:          false,
        registered-at:      stacks-block-height,
        last-interaction:   stacks-block-height
      }
    )
    (var-set total-participants (+ (var-get total-participants) u1))
    (ok true)
  )
)

;; Record a positive DeFi interaction for a participant.
;; Caller must be CONTRACT-OWNER or an authorised protocol address.
(define-public (record-interaction
    (participant     principal)
    (interaction-type uint)
    (amount          uint)
    (protocol        (string-ascii 64))
  )
  (let (
    (profile        (unwrap! (map-get? participant-profiles { participant: participant })
                             ERR-NOT-REGISTERED))
    (interaction-id (+ (var-get total-interactions) u1))
    (boost          (rep-boost-for interaction-type))
  )
    (asserts! (not (var-get protocol-paused))    ERR-PROTOCOL-PAUSED)
    (asserts! (is-authorized-reporter)           ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-banned profile))      ERR-PARTICIPANT-BANNED)
    (asserts! (valid-interaction-type interaction-type) ERR-INVALID-INTERACTION)
    (asserts! (> amount u0)                      ERR-INVALID-AMOUNT)

    (let (
      (new-lend-count
        (if (is-eq interaction-type INTERACTION-LEND)
          (+ (get lend-count profile) u1) (get lend-count profile)))
      (new-borrow-count
        (if (is-eq interaction-type INTERACTION-BORROW)
          (+ (get borrow-count profile) u1) (get borrow-count profile)))
      (new-repay-count
        (if (is-eq interaction-type INTERACTION-REPAY)
          (+ (get repay-count profile) u1) (get repay-count profile)))
      (new-liquidity-count
        (if (or (is-eq interaction-type INTERACTION-PROVIDE-LIQUIDITY)
                (is-eq interaction-type INTERACTION-REMOVE-LIQUIDITY))
          (+ (get liquidity-count profile) u1) (get liquidity-count profile)))
      (new-swap-count
        (if (is-eq interaction-type INTERACTION-SWAP)
          (+ (get swap-count profile) u1) (get swap-count profile)))
      (new-reputation
        (safe-add (get reputation-score profile) boost MAX-REPUTATION))
    )
      (let (
        (new-risk
          (calculate-risk-score
            (get liquidation-count profile)
            new-repay-count
            new-lend-count))
      )
        (map-set participant-profiles
          { participant: participant }
          (merge profile {
            reputation-score:   new-reputation,
            risk-score:         new-risk,
            total-interactions: (+ (get total-interactions profile) u1),
            lend-count:         new-lend-count,
            borrow-count:       new-borrow-count,
            repay-count:        new-repay-count,
            liquidity-count:    new-liquidity-count,
            swap-count:         new-swap-count,
            total-volume:       (+ (get total-volume profile) amount),
            last-interaction:   stacks-block-height
          })
        )
        (map-set interaction-records
          { interaction-id: interaction-id }
          {
            participant:      participant,
            interaction-type: interaction-type,
            amount:           amount,
            block-height:     stacks-block-height,
            protocol:         protocol
          }
        )
        (var-set total-interactions interaction-id)
        (ok interaction-id)
      )
    )
  )
)

;; Record a liquidation event against a participant.
;; Penalises reputation and raises the participant's risk score.
;; Caller must be CONTRACT-OWNER or an authorised protocol address.
(define-public (record-liquidation
    (participant principal)
    (liquidator  principal)
    (amount      uint)
    (protocol    (string-ascii 64))
  )
  (let (
    (profile  (unwrap! (map-get? participant-profiles { participant: participant })
                       ERR-NOT-REGISTERED))
    (event-id (+ (var-get total-liquidations) u1))
  )
    (asserts! (not (var-get protocol-paused))  ERR-PROTOCOL-PAUSED)
    (asserts! (is-authorized-reporter)         ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-banned profile))    ERR-PARTICIPANT-BANNED)
    (asserts! (> amount u0)                    ERR-INVALID-AMOUNT)

    (let (
      (new-liquidation-count (+ (get liquidation-count profile) u1))
      (new-reputation
        (safe-sub (get reputation-score profile) LIQUIDATION-REP-PENALTY MIN-REPUTATION))
      (new-risk
        (calculate-risk-score
          new-liquidation-count
          (get repay-count profile)
          (get lend-count profile)))
    )
      (map-set participant-profiles
        { participant: participant }
        (merge profile {
          reputation-score:   new-reputation,
          risk-score:         new-risk,
          liquidation-count:  new-liquidation-count,
          total-interactions: (+ (get total-interactions profile) u1),
          last-interaction:   stacks-block-height
        })
      )
      (map-set liquidation-events
        { event-id: event-id }
        {
          participant:  participant,
          liquidator:   liquidator,
          amount:       amount,
          block-height: stacks-block-height,
          protocol:     protocol
        }
      )
      (var-set total-liquidations event-id)
      (ok event-id)
    )
  )
)

;; Grant a protocol principal the right to report interactions.
;; Admin only.
(define-public (authorize-protocol (protocol principal) (name (string-ascii 64)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set authorized-protocols
      { protocol: protocol }
      { is-authorized: true, name: name }
    )
    (ok true)
  )
)

;; Revoke a previously authorised protocol.
;; Admin only.
(define-public (revoke-protocol (protocol principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set authorized-protocols
      { protocol: protocol }
      { is-authorized: false, name: "" }
    )
    (ok true)
  )
)

;; Ban a misbehaving participant, blocking any further interactions.
;; Admin only.
(define-public (ban-participant (participant principal))
  (let ((profile (unwrap! (map-get? participant-profiles { participant: participant })
                          ERR-NOT-REGISTERED)))
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set participant-profiles
      { participant: participant }
      (merge profile { is-banned: true, is-active: false })
    )
    (ok true)
  )
)

;; Reinstate a previously banned participant.
;; Admin only.
(define-public (unban-participant (participant principal))
  (let ((profile (unwrap! (map-get? participant-profiles { participant: participant })
                          ERR-NOT-REGISTERED)))
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set participant-profiles
      { participant: participant }
      (merge profile { is-banned: false, is-active: true })
    )
    (ok true)
  )
)

;; Pause or unpause the entire protocol.
;; Admin only.
(define-public (set-protocol-paused (paused bool))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (var-set protocol-paused paused)
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

;; Full profile for a participant (returns none if unregistered)
(define-read-only (get-participant-profile (participant principal))
  (map-get? participant-profiles { participant: participant })
)

;; Reputation score only
(define-read-only (get-reputation-score (participant principal))
  (match (map-get? participant-profiles { participant: participant })
    profile (ok (get reputation-score profile))
    ERR-NOT-REGISTERED
  )
)

;; Risk score only
(define-read-only (get-risk-score (participant principal))
  (match (map-get? participant-profiles { participant: participant })
    profile (ok (get risk-score profile))
    ERR-NOT-REGISTERED
  )
)

;; Number of liquidations suffered by the participant
(define-read-only (get-liquidation-count (participant principal))
  (match (map-get? participant-profiles { participant: participant })
    profile (ok (get liquidation-count profile))
    ERR-NOT-REGISTERED
  )
)

;; Classify the participant into a qualitative risk tier
;;   low      -> risk  0 - 200
;;   medium   -> risk 201 - 500
;;   high     -> risk 501 - 800
;;   critical -> risk 801 - 1000
(define-read-only (get-risk-tier (participant principal))
  (match (map-get? participant-profiles { participant: participant })
    profile
      (let ((r (get risk-score profile)))
        (ok
          (if (<= r u200) "low"
            (if (<= r u500) "medium"
              (if (<= r u800) "high"
                "critical"
              )
            )
          )
        )
      )
    ERR-NOT-REGISTERED
  )
)

;; Fetch a single recorded interaction by ID
(define-read-only (get-interaction-record (interaction-id uint))
  (map-get? interaction-records { interaction-id: interaction-id })
)

;; Fetch a single liquidation event by ID
(define-read-only (get-liquidation-event (event-id uint))
  (map-get? liquidation-events { event-id: event-id })
)

;; Protocol-wide statistics
(define-read-only (get-protocol-stats)
  {
    total-participants: (var-get total-participants),
    total-liquidations: (var-get total-liquidations),
    total-interactions: (var-get total-interactions),
    is-paused:          (var-get protocol-paused)
  }
)

;; Check whether a principal is an authorised reporter
(define-read-only (is-protocol-authorized (protocol principal))
  (default-to
    false
    (get is-authorized (map-get? authorized-protocols { protocol: protocol }))
  )
)

;; Check whether a principal is already registered
(define-read-only (is-participant-registered (participant principal))
  (is-some (map-get? participant-profiles { participant: participant }))
)
