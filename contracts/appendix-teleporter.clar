;; appendix-teleporter
;; Moves key requirements to footnotes mid-review
;; This contract dynamically reorganizes specification structure based on review cycles

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-location (err u202))
(define-constant err-review-active (err u203))
(define-constant err-requirement-locked (err u204))

;; Location constants
(define-constant location-main-body u1)
(define-constant location-appendix u2)
(define-constant location-footnote u3)
(define-constant location-archived u4)

;; Data Variables
(define-data-var review-cycle-active bool false)
(define-data-var current-review-id uint u0)
(define-data-var total-requirements uint u0)
(define-data-var relocation-threshold uint u5)

;; Data Maps
;; Map to store requirement details
(define-map requirements
  { requirement-id: uint }
  {
    title: (string-ascii 100),
    original-location: uint,
    current-location: uint,
    importance-level: uint,
    relocation-count: uint,
    is-locked: bool,
    created-at: uint,
    last-moved: uint
  }
)

;; Map to track review cycles
(define-map review-cycles
  { review-id: uint }
  {
    start-block: uint,
    end-block: uint,
    requirements-relocated: uint,
    initiated-by: principal,
    status: (string-ascii 20)
  }
)

;; Map to track location occupancy
(define-map location-stats
  { location: uint }
  {
    requirement-count: uint,
    last-updated: uint
  }
)

;; Map to track access patterns during reviews
(define-map requirement-access
  { requirement-id: uint, accessor: principal }
  {
    access-count: uint,
    last-accessed: uint,
    during-review: bool
  }
)

;; Map to store relocation history
(define-map relocation-log
  { log-id: uint }
  {
    requirement-id: uint,
    from-location: uint,
    to-location: uint,
    timestamp: uint,
    review-id: uint
  }
)

(define-data-var next-log-id uint u0)

;; Initialize location statistics
(define-private (initialize-locations)
  (begin
    (map-set location-stats { location: location-main-body } { requirement-count: u0, last-updated: u0 })
    (map-set location-stats { location: location-appendix } { requirement-count: u0, last-updated: u0 })
    (map-set location-stats { location: location-footnote } { requirement-count: u0, last-updated: u0 })
    (map-set location-stats { location: location-archived } { requirement-count: u0, last-updated: u0 })
    true
  )
)

;; Add a new requirement
(define-public (add-requirement (title (string-ascii 100)) (importance uint) (initial-location uint))
  (let
    (
      (new-id (+ (var-get total-requirements) u1))
    )
    (begin
      (asserts! (or (is-eq initial-location location-main-body)
                   (is-eq initial-location location-appendix)
                   (is-eq initial-location location-footnote))
               err-invalid-location)
      (map-set requirements
        { requirement-id: new-id }
        {
          title: title,
          original-location: initial-location,
          current-location: initial-location,
          importance-level: importance,
          relocation-count: u0,
          is-locked: false,
          created-at: stacks-block-height,
          last-moved: stacks-block-height
        }
      )
      (update-location-count initial-location u1)
      (var-set total-requirements new-id)
      (ok new-id)
    )
  )
)

;; Update location count helper
(define-private (update-location-count (location uint) (change uint))
  (let
    (
      (current-stats (default-to 
        { requirement-count: u0, last-updated: u0 }
        (map-get? location-stats { location: location })
      ))
    )
    (map-set location-stats
      { location: location }
      {
        requirement-count: (+ (get requirement-count current-stats) change),
        last-updated: stacks-block-height
      }
    )
  )
)

;; Start a review cycle
(define-public (start-review-cycle)
  (begin
    (asserts! (not (var-get review-cycle-active)) err-review-active)
    (let
      (
        (new-review-id (+ (var-get current-review-id) u1))
      )
      (begin
        (var-set review-cycle-active true)
        (var-set current-review-id new-review-id)
        (map-set review-cycles
          { review-id: new-review-id }
          {
            start-block: stacks-block-height,
            end-block: u0,
            requirements-relocated: u0,
            initiated-by: tx-sender,
            status: "active"
          }
        )
        (ok new-review-id)
      )
    )
  )
)

;; End review cycle
(define-public (end-review-cycle)
  (begin
    (asserts! (var-get review-cycle-active) err-not-found)
    (let
      (
        (review-id (var-get current-review-id))
        (review-data (unwrap! (map-get? review-cycles { review-id: review-id }) err-not-found))
      )
      (begin
        (map-set review-cycles
          { review-id: review-id }
          (merge review-data {
            end-block: stacks-block-height,
            status: "completed"
          })
        )
        (var-set review-cycle-active false)
        (ok review-id)
      )
    )
  )
)

;; Relocate a requirement
(define-public (relocate-requirement (requirement-id uint) (new-location uint))
  (let
    (
      (requirement (unwrap! (map-get? requirements { requirement-id: requirement-id }) err-not-found))
      (current-loc (get current-location requirement))
    )
    (begin
      (asserts! (not (get is-locked requirement)) err-requirement-locked)
      (asserts! (or (is-eq new-location location-main-body)
                   (is-eq new-location location-appendix)
                   (is-eq new-location location-footnote)
                   (is-eq new-location location-archived))
               err-invalid-location)
      ;; Update requirement location
      (map-set requirements
        { requirement-id: requirement-id }
        (merge requirement {
          current-location: new-location,
          relocation-count: (+ (get relocation-count requirement) u1),
          last-moved: stacks-block-height
        })
      )
      ;; Log the relocation
      (let
        (
          (log-id (var-get next-log-id))
        )
        (begin
          (map-set relocation-log
            { log-id: log-id }
            {
              requirement-id: requirement-id,
              from-location: current-loc,
              to-location: new-location,
              timestamp: stacks-block-height,
              review-id: (var-get current-review-id)
            }
          )
          (var-set next-log-id (+ log-id u1))
        )
      )
      ;; Update location counts
      (if (not (is-eq current-loc new-location))
        (begin
          (update-location-count current-loc u0)
          (update-location-count new-location u1)
          true
        )
        true
      )
      (ok true)
    )
  )
)

;; Get requirement location
(define-read-only (get-requirement-location (requirement-id uint))
  (match (map-get? requirements { requirement-id: requirement-id })
    requirement (ok {
      requirement-id: requirement-id,
      title: (get title requirement),
      current-location: (get current-location requirement),
      original-location: (get original-location requirement),
      relocation-count: (get relocation-count requirement)
    })
    err-not-found
  )
)

;; Get location name
(define-read-only (get-location-name (location uint))
  (if (is-eq location location-main-body)
    (ok "Main Body")
    (if (is-eq location location-appendix)
      (ok "Appendix")
      (if (is-eq location location-footnote)
        (ok "Footnote")
        (if (is-eq location location-archived)
          (ok "Archived")
          err-invalid-location
        )
      )
    )
  )
)

;; Record requirement access
(define-public (access-requirement (requirement-id uint))
  (let
    (
      (requirement (unwrap! (map-get? requirements { requirement-id: requirement-id }) err-not-found))
      (access-data (default-to
        { access-count: u0, last-accessed: u0, during-review: false }
        (map-get? requirement-access { requirement-id: requirement-id, accessor: tx-sender })
      ))
    )
    (ok (map-set requirement-access
      { requirement-id: requirement-id, accessor: tx-sender }
      {
        access-count: (+ (get access-count access-data) u1),
        last-accessed: stacks-block-height,
        during-review: (var-get review-cycle-active)
      }
    ))
  )
)

;; Get access statistics for a requirement
(define-read-only (get-access-stats (requirement-id uint) (accessor principal))
  (match (map-get? requirement-access { requirement-id: requirement-id, accessor: accessor })
    stats (ok stats)
    err-not-found
  )
)

;; Lock/unlock a requirement (owner only)
(define-public (set-requirement-lock (requirement-id uint) (locked bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let
      (
        (requirement (unwrap! (map-get? requirements { requirement-id: requirement-id }) err-not-found))
      )
      (ok (map-set requirements
        { requirement-id: requirement-id }
        (merge requirement { is-locked: locked })
      ))
    )
  )
)

;; Get location statistics
(define-read-only (get-location-statistics (location uint))
  (match (map-get? location-stats { location: location })
    stats (ok stats)
    err-not-found
  )
)

;; Get review cycle details
(define-read-only (get-review-cycle (review-id uint))
  (match (map-get? review-cycles { review-id: review-id })
    cycle (ok cycle)
    err-not-found
  )
)

;; Get current review status
(define-read-only (get-current-review-status)
  (ok {
    active: (var-get review-cycle-active),
    current-id: (var-get current-review-id),
    total-requirements: (var-get total-requirements)
  })
)

;; Get relocation log entry
(define-read-only (get-relocation-log-entry (log-id uint))
  (match (map-get? relocation-log { log-id: log-id })
    entry (ok entry)
    err-not-found
  )
)

;; Get comprehensive requirement details
(define-read-only (get-requirement-details (requirement-id uint))
  (match (map-get? requirements { requirement-id: requirement-id })
    req (ok req)
    err-not-found
  )
)

;; Check if requirement is in appendix
(define-read-only (is-in-appendix (requirement-id uint))
  (match (map-get? requirements { requirement-id: requirement-id })
    req (ok (or 
      (is-eq (get current-location req) location-appendix)
      (is-eq (get current-location req) location-footnote)
    ))
    err-not-found
  )
)

;; Get total requirements count
(define-read-only (get-total-requirements)
  (ok (var-get total-requirements))
)

;; Initialize the contract
(initialize-locations)

;; title: appendix-teleporter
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

