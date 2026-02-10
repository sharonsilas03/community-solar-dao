;; Community Solar Financing DAO
;; A decentralized platform for funding rural and community solar grid installations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-member (err u101))
(define-constant err-already-member (err u102))
(define-constant err-insufficient-stake (err u103))
(define-constant err-invalid-project (err u104))
(define-constant err-voting-closed (err u105))
(define-constant err-already-voted (err u106))
(define-constant err-project-not-approved (err u107))
(define-constant err-invalid-milestone (err u108))
(define-constant err-insufficient-funds (err u109))
(define-constant err-cooldown-active (err u110))
(define-constant err-invalid-amount (err u111))
(define-constant err-project-not-found (err u112))
(define-constant err-voting-active (err u113))
(define-constant err-unauthorized (err u114))
(define-constant err-project-complete (err u115))

;; Configuration constants
(define-constant minimum-stake u1000000)
(define-constant voting-period u144)
(define-constant quorum-percentage u50)
(define-constant cooldown-period u1440)
(define-constant min-project-amount u5000000)
(define-constant max-milestones u10)

;; Data Variables
(define-data-var project-counter uint u0)
(define-data-var total-treasury uint u0)
(define-data-var total-members uint u0)
(define-data-var total-staked uint u0)

;; Member data structure
(define-map members
  principal
  {
    stake-amount: uint,
    joined-at: uint,
    voting-power: uint,
    unstake-requested: uint,
    total-votes-cast: uint
  }
)

;; Project data structure
(define-map projects
  uint
  {
    sponsor: principal,
    title: (string-ascii 100),
    location: (string-ascii 50),
    capacity-kw: uint,
    total-cost: uint,
    funding-requested: uint,
    funds-released: uint,
    created-at: uint,
    voting-ends-at: uint,
    votes-for: uint,
    votes-against: uint,
    status: (string-ascii 20),
    total-milestones: uint,
    completed-milestones: uint,
    description: (string-ascii 200)
  }
)

;; Vote tracking
(define-map votes
  { project-id: uint, voter: principal }
  { vote: bool, weight: uint, voted-at: uint }
)

;; Milestone tracking
(define-map milestones
  { project-id: uint, milestone-id: uint }
  {
    description: (string-ascii 100),
    amount: uint,
    completed: bool,
    verified-at: uint,
    verifier: (optional principal)
  }
)

;; Treasury contributions
(define-map contributions
  principal
  { total-contributed: uint, contribution-count: uint }
)

;; Read-only functions

(define-read-only (get-member-details (member principal))
  (map-get? members member)
)

(define-read-only (get-project-details (project-id uint))
  (map-get? projects project-id)
)

(define-read-only (get-milestone-details (project-id uint) (milestone-id uint))
  (map-get? milestones { project-id: project-id, milestone-id: milestone-id })
)

(define-read-only (get-vote-details (project-id uint) (voter principal))
  (map-get? votes { project-id: project-id, voter: voter })
)

(define-read-only (get-treasury-balance)
  (var-get total-treasury)
)

(define-read-only (get-total-members)
  (var-get total-members)
)

(define-read-only (get-total-staked)
  (var-get total-staked)
)

(define-read-only (get-project-count)
  (var-get project-counter)
)

(define-read-only (get-contribution-stats (contributor principal))
  (map-get? contributions contributor)
)

(define-read-only (is-member (address principal))
  (is-some (map-get? members address))
)

(define-read-only (calculate-quorum (project-id uint))
  (let
    (
      (total-stake (var-get total-staked))
      (required-votes (/ (* total-stake quorum-percentage) u100))
    )
    required-votes
  )
)

(define-read-only (has-voted (project-id uint) (voter principal))
  (is-some (map-get? votes { project-id: project-id, voter: voter }))
)

(define-read-only (get-voting-status (project-id uint) (current-block uint))
  (match (map-get? projects project-id)
    project-data
    (let
      (
        (voting-end (get voting-ends-at project-data))
        (total-votes (+ (get votes-for project-data) (get votes-against project-data)))
        (required-quorum (calculate-quorum project-id))
      )
      {
        status: (get status project-data),
        votes-for: (get votes-for project-data),
        votes-against: (get votes-against project-data),
        total-votes: total-votes,
        required-quorum: required-quorum,
        voting-active: (< current-block voting-end),
        blocks-remaining: (if (< current-block voting-end) (- voting-end current-block) u0)
      }
    )
    { status: "not-found", votes-for: u0, votes-against: u0, total-votes: u0, required-quorum: u0, voting-active: false, blocks-remaining: u0 }
  )
)

;; Public functions

(define-public (register-member (stake-amount uint))
  (let
    (
      (sender tx-sender)
      (existing-member (map-get? members sender))
    )
    (asserts! (is-none existing-member) err-already-member)
    (asserts! (>= stake-amount minimum-stake) err-insufficient-stake)
    
    (try! (stx-transfer? stake-amount sender (as-contract tx-sender)))
    
    (map-set members sender
      {
        stake-amount: stake-amount,
        joined-at: stacks-block-height,
        voting-power: stake-amount,
        unstake-requested: u0,
        total-votes-cast: u0
      }
    )
    
    (var-set total-members (+ (var-get total-members) u1))
    (var-set total-staked (+ (var-get total-staked) stake-amount))
    
    (ok true)
  )
)

(define-public (add-stake (additional-amount uint))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (current-stake (get stake-amount member-data))
      (new-stake (+ current-stake additional-amount))
    )
    (asserts! (> additional-amount u0) err-invalid-amount)
    
    (try! (stx-transfer? additional-amount sender (as-contract tx-sender)))
    
    (map-set members sender
      (merge member-data
        {
          stake-amount: new-stake,
          voting-power: new-stake
        }
      )
    )
    
    (var-set total-staked (+ (var-get total-staked) additional-amount))
    
    (ok new-stake)
  )
)

(define-public (request-unstake)
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
    )
    (map-set members sender
      (merge member-data
        {
          unstake-requested: stacks-block-height
        }
      )
    )
    
    (ok stacks-block-height)
  )
)

(define-public (complete-unstake)
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (unstake-time (get unstake-requested member-data))
      (stake-amount (get stake-amount member-data))
    )
    (asserts! (> unstake-time u0) err-cooldown-active)
    (asserts! (>= stacks-block-height (+ unstake-time cooldown-period)) err-cooldown-active)
    
    (try! (as-contract (stx-transfer? stake-amount tx-sender sender)))
    
    (map-delete members sender)
    (var-set total-members (- (var-get total-members) u1))
    (var-set total-staked (- (var-get total-staked) stake-amount))
    
    (ok stake-amount)
  )
)

(define-public (contribute-to-treasury (amount uint))
  (let
    (
      (sender tx-sender)
      (current-contribution (default-to { total-contributed: u0, contribution-count: u0 }
        (map-get? contributions sender)))
    )
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (stx-transfer? amount sender (as-contract tx-sender)))
    
    (map-set contributions sender
      {
        total-contributed: (+ (get total-contributed current-contribution) amount),
        contribution-count: (+ (get contribution-count current-contribution) u1)
      }
    )
    
    (var-set total-treasury (+ (var-get total-treasury) amount))
    
    (ok true)
  )
)

(define-public (submit-project
  (title (string-ascii 100))
  (location (string-ascii 50))
  (capacity-kw uint)
  (funding-requested uint)
  (total-milestones uint)
  (description (string-ascii 200)))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (project-id (+ (var-get project-counter) u1))
    )
    (asserts! (>= funding-requested min-project-amount) err-invalid-amount)
    (asserts! (and (> total-milestones u0) (<= total-milestones max-milestones)) err-invalid-milestone)
    (asserts! (>= (get stake-amount member-data) minimum-stake) err-insufficient-stake)
    
    (map-set projects project-id
      {
        sponsor: sender,
        title: title,
        location: location,
        capacity-kw: capacity-kw,
        total-cost: funding-requested,
        funding-requested: funding-requested,
        funds-released: u0,
        created-at: stacks-block-height,
        voting-ends-at: (+ stacks-block-height voting-period),
        votes-for: u0,
        votes-against: u0,
        status: "voting",
        total-milestones: total-milestones,
        completed-milestones: u0,
        description: description
      }
    )
    
    (var-set project-counter project-id)
    
    (ok project-id)
  )
)

(define-public (cast-vote (project-id uint) (vote-for bool))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (project-data (unwrap! (map-get? projects project-id) err-project-not-found))
      (voting-power (get voting-power member-data))
    )
    (asserts! (< stacks-block-height (get voting-ends-at project-data)) err-voting-closed)
    (asserts! (is-eq (get status project-data) "voting") err-voting-closed)
    (asserts! (is-none (map-get? votes { project-id: project-id, voter: sender })) err-already-voted)
    
    (map-set votes { project-id: project-id, voter: sender }
      {
        vote: vote-for,
        weight: voting-power,
        voted-at: stacks-block-height
      }
    )
    
    (if vote-for
      (map-set projects project-id
        (merge project-data
          { votes-for: (+ (get votes-for project-data) voting-power) }
        )
      )
      (map-set projects project-id
        (merge project-data
          { votes-against: (+ (get votes-against project-data) voting-power) }
        )
      )
    )
    
    (map-set members sender
      (merge member-data
        {
          total-votes-cast: (+ (get total-votes-cast member-data) u1)
        }
      )
    )
    
    (ok true)
  )
)

(define-public (finalize-voting (project-id uint))
  (let
    (
      (project-data (unwrap! (map-get? projects project-id) err-project-not-found))
      (votes-for (get votes-for project-data))
      (votes-against (get votes-against project-data))
      (total-votes (+ votes-for votes-against))
      (required-quorum (calculate-quorum project-id))
    )
    (asserts! (>= stacks-block-height (get voting-ends-at project-data)) err-voting-active)
    (asserts! (is-eq (get status project-data) "voting") err-voting-closed)
    
    (let
      (
        (passed (and (>= total-votes required-quorum) (> votes-for votes-against)))
        (new-status (if passed "approved" "rejected"))
      )
      (map-set projects project-id
        (merge project-data { status: new-status })
      )
      
      (ok passed)
    )
  )
)

(define-public (create-milestone
  (project-id uint)
  (milestone-id uint)
  (description (string-ascii 100))
  (amount uint))
  (let
    (
      (sender tx-sender)
      (project-data (unwrap! (map-get? projects project-id) err-project-not-found))
    )
    (asserts! (is-eq sender (get sponsor project-data)) err-unauthorized)
    (asserts! (is-eq (get status project-data) "approved") err-project-not-approved)
    (asserts! (<= milestone-id (get total-milestones project-data)) err-invalid-milestone)
    (asserts! (> amount u0) err-invalid-amount)
    
    (map-set milestones { project-id: project-id, milestone-id: milestone-id }
      {
        description: description,
        amount: amount,
        completed: false,
        verified-at: u0,
        verifier: none
      }
    )
    
    (ok true)
  )
)

(define-public (complete-milestone (project-id uint) (milestone-id uint))
  (let
    (
      (sender tx-sender)
      (project-data (unwrap! (map-get? projects project-id) err-project-not-found))
      (milestone-data (unwrap! (map-get? milestones { project-id: project-id, milestone-id: milestone-id })
        err-invalid-milestone))
      (milestone-amount (get amount milestone-data))
    )
    (asserts! (is-eq sender (get sponsor project-data)) err-unauthorized)
    (asserts! (is-eq (get status project-data) "approved") err-project-not-approved)
    (asserts! (not (get completed milestone-data)) err-project-complete)
    (asserts! (>= (var-get total-treasury) milestone-amount) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? milestone-amount tx-sender sender)))
    
    (map-set milestones { project-id: project-id, milestone-id: milestone-id }
      (merge milestone-data
        {
          completed: true,
          verified-at: stacks-block-height,
          verifier: (some sender)
        }
      )
    )
    
    (map-set projects project-id
      (merge project-data
        {
          completed-milestones: (+ (get completed-milestones project-data) u1),
          funds-released: (+ (get funds-released project-data) milestone-amount),
          status: (if (is-eq (+ (get completed-milestones project-data) u1) (get total-milestones project-data))
            "completed"
            "approved")
        }
      )
    )
    
    (var-set total-treasury (- (var-get total-treasury) milestone-amount))
    
    (ok milestone-amount)
  )
)

(define-public (update-project-status (project-id uint) (new-status (string-ascii 20)))
  (let
    (
      (sender tx-sender)
      (project-data (unwrap! (map-get? projects project-id) err-project-not-found))
    )
    (asserts! (is-eq sender contract-owner) err-owner-only)
    
    (map-set projects project-id
      (merge project-data { status: new-status })
    )
    
    (ok true)
  )
)

;; title: solar-financing-dao
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

