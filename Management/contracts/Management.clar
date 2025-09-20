;; title: Nexus Estate Management
;; version: 1.0.0
;; summary: Advanced property portfolio management system for decentralized real estate operations
;; description: A comprehensive smart contract for managing residential and commercial properties,
;;              handling ownership transfers, rental agreements, and property valuations on the Stacks blockchain
;; traits: property-manager, rental-coordinator, valuation-assessor
;;
;; token definitions
(define-fungible-token nexus-credits)
(define-non-fungible-token estate-certificate uint)

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_PROPERTY_NOT_FOUND (err u404))
(define-constant ERR_INVALID_PARAMETERS (err u400))
(define-constant ERR_INSUFFICIENT_FUNDS (err u402))
(define-constant ERR_PROPERTY_OCCUPIED (err u409))
(define-constant ERR_RENTAL_EXPIRED (err u410))
(define-constant MIN_PROPERTY_VALUE u50000)
(define-constant MAX_RENTAL_DURATION u365)
(define-constant PLATFORM_FEE_PERCENTAGE u250) ;; 2.5%

;; data vars
(define-data-var next-property-id uint u1)
(define-data-var total-managed-value uint u0)
(define-data-var platform-treasury uint u0)
(define-data-var maintenance-fund uint u0)

;; data maps
(define-map estate-registry
  uint
  {
    owner: principal,
    property-type: (string-ascii 32),
    location-hash: (buff 32),
    valuation: uint,
    square-footage: uint,
    construction-year: uint,
    status: (string-ascii 16),
    last-updated: uint
  }
)

(define-map rental-agreements
  uint
  {
    tenant: principal,
    monthly-rate: uint,
    deposit-amount: uint,
    lease-start: uint,
    lease-duration: uint,
    terms-hash: (buff 32),
    status: (string-ascii 16)
  }
)

(define-map property-metrics
  uint
  {
    total-rental-income: uint,
    occupancy-rate: uint,
    maintenance-costs: uint,
    appreciation-rate: uint,
    last-assessment: uint
  }
)

(define-map authorized-assessors principal bool)
(define-map property-maintenance-queue uint (list 10 (string-ascii 64)))

;; public functions

;; Register a new property in the estate management system
(define-public (register-estate-property 
    (property-type (string-ascii 32))
    (location-hash (buff 32))
    (valuation uint)
    (square-footage uint)
    (construction-year uint))
  (let
    (
      (property-id (var-get next-property-id))
      (current-block-height block-height)
    )
    (asserts! (>= valuation MIN_PROPERTY_VALUE) ERR_INVALID_PARAMETERS)
    (asserts! (> square-footage u0) ERR_INVALID_PARAMETERS)
    (asserts! (>= construction-year u1900) ERR_INVALID_PARAMETERS)
    
    ;; Mint property NFT certificate
    (try! (nft-mint? estate-certificate property-id tx-sender))
    
    ;; Register property details
    (map-set estate-registry property-id
      {
        owner: tx-sender,
        property-type: property-type,
        location-hash: location-hash,
        valuation: valuation,
        square-footage: square-footage,
        construction-year: construction-year,
        status: "available",
        last-updated: current-block-height
      }
    )
    
    ;; Initialize property metrics
    (map-set property-metrics property-id
      {
        total-rental-income: u0,
        occupancy-rate: u0,
        maintenance-costs: u0,
        appreciation-rate: u0,
        last-assessment: current-block-height
      }
    )
    
    ;; Update global counters
    (var-set next-property-id (+ property-id u1))
    (var-set total-managed-value (+ (var-get total-managed-value) valuation))
    
    (ok property-id)
  )
)

;; Create a rental agreement for a property
(define-public (establish-rental-agreement
    (property-id uint)
    (tenant principal)
    (monthly-rate uint)
    (deposit-amount uint)
    (lease-duration uint)
    (terms-hash (buff 32)))
  (let
    (
      (property-data (unwrap! (map-get? estate-registry property-id) ERR_PROPERTY_NOT_FOUND))
      (current-block-height block-height)
    )
    (asserts! (is-eq (get owner property-data) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status property-data) "available") ERR_PROPERTY_OCCUPIED)
    (asserts! (<= lease-duration MAX_RENTAL_DURATION) ERR_INVALID_PARAMETERS)
    (asserts! (> monthly-rate u0) ERR_INVALID_PARAMETERS)
    
    ;; Update property status to occupied
    (map-set estate-registry property-id
      (merge property-data { status: "occupied", last-updated: current-block-height })
    )
    
    ;; Create rental agreement
    (map-set rental-agreements property-id
      {
        tenant: tenant,
        monthly-rate: monthly-rate,
        deposit-amount: deposit-amount,
        lease-start: current-block-height,
        lease-duration: lease-duration,
        terms-hash: terms-hash,
        status: "active"
      }
    )
    
    (ok true)
  )
)

;; Process monthly rental payment
(define-public (process-rental-payment (property-id uint))
  (let
    (
      (property-data (unwrap! (map-get? estate-registry property-id) ERR_PROPERTY_NOT_FOUND))
      (rental-data (unwrap! (map-get? rental-agreements property-id) ERR_PROPERTY_NOT_FOUND))
      (metrics-data (unwrap! (map-get? property-metrics property-id) ERR_PROPERTY_NOT_FOUND))
      (monthly-rate (get monthly-rate rental-data))
      (platform-fee (/ (* monthly-rate PLATFORM_FEE_PERCENTAGE) u10000))
      (owner-payment (- monthly-rate platform-fee))
    )
    (asserts! (is-eq tx-sender (get tenant rental-data)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status rental-data) "active") ERR_RENTAL_EXPIRED)
    
    ;; Transfer payment to property owner
    (try! (ft-transfer? nexus-credits owner-payment tx-sender (get owner property-data)))
    
    ;; Transfer platform fee
    (try! (ft-transfer? nexus-credits platform-fee tx-sender CONTRACT_OWNER))
    (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
    
    ;; Update property metrics
    (map-set property-metrics property-id
      (merge metrics-data 
        { total-rental-income: (+ (get total-rental-income metrics-data) monthly-rate) }
      )
    )
    
    (ok true)
  )
)

;; Transfer property ownership
(define-public (transfer-estate-ownership (property-id uint) (new-owner principal))
  (let
    (
      (property-data (unwrap! (map-get? estate-registry property-id) ERR_PROPERTY_NOT_FOUND))
      (current-block-height block-height)
    )
    (asserts! (is-eq (get owner property-data) tx-sender) ERR_UNAUTHORIZED)
    
    ;; Transfer NFT certificate
    (try! (nft-transfer? estate-certificate property-id tx-sender new-owner))
    
    ;; Update property registry
    (map-set estate-registry property-id
      (merge property-data 
        { 
          owner: new-owner, 
          last-updated: current-block-height 
        }
      )
    )
    
    (ok true)
  )
)

;; Update property valuation (authorized assessors only)
(define-public (update-property-valuation (property-id uint) (new-valuation uint))
  (let
    (
      (property-data (unwrap! (map-get? estate-registry property-id) ERR_PROPERTY_NOT_FOUND))
      (metrics-data (unwrap! (map-get? property-metrics property-id) ERR_PROPERTY_NOT_FOUND))
      (current-valuation (get valuation property-data))
      (current-block-height block-height)
    )
    (asserts! (default-to false (map-get? authorized-assessors tx-sender)) ERR_UNAUTHORIZED)
    (asserts! (>= new-valuation MIN_PROPERTY_VALUE) ERR_INVALID_PARAMETERS)
    
    ;; Calculate appreciation rate
    (let
      (
        (appreciation-rate 
          (if (> new-valuation current-valuation)
            (/ (* (- new-valuation current-valuation) u10000) current-valuation)
            u0
          )
        )
      )
      
      ;; Update property valuation
      (map-set estate-registry property-id
        (merge property-data 
          { 
            valuation: new-valuation, 
            last-updated: current-block-height 
          }
        )
      )
      
      ;; Update metrics
      (map-set property-metrics property-id
        (merge metrics-data 
          { 
            appreciation-rate: appreciation-rate,
            last-assessment: current-block-height
          }
        )
      )
      
      ;; Update total managed value
      (var-set total-managed-value 
        (+ (- (var-get total-managed-value) current-valuation) new-valuation)
      )
      
      (ok true)
    )
  )
)

;; read only functions

;; Get property details
(define-read-only (get-estate-details (property-id uint))
  (map-get? estate-registry property-id)
)

;; Get rental agreement information
(define-read-only (get-rental-details (property-id uint))
  (map-get? rental-agreements property-id)
)

;; Get property performance metrics
(define-read-only (get-property-metrics (property-id uint))
  (map-get? property-metrics property-id)
)

;; Get total portfolio value
(define-read-only (get-total-portfolio-value)
  (var-get total-managed-value)
)

;; Check if rental is active and not expired
(define-read-only (is-rental-current (property-id uint))
  (match (map-get? rental-agreements property-id)
    rental-data
      (let
        (
          (lease-end (+ (get lease-start rental-data) (get lease-duration rental-data)))
        )
        (and 
          (is-eq (get status rental-data) "active")
          (< block-height lease-end)
        )
      )
    false
  )
)

;; Get platform statistics
(define-read-only (get-platform-statistics)
  {
    total-properties: (- (var-get next-property-id) u1),
    total-managed-value: (var-get total-managed-value),
    platform-treasury: (var-get platform-treasury),
    maintenance-fund: (var-get maintenance-fund)
  }
)

;; private functions

;; Calculate property yield
(define-private (calculate-property-yield (property-id uint))
  (match (map-get? property-metrics property-id)
    metrics-data
      (match (map-get? estate-registry property-id)
        property-data
          (let
            (
              (annual-income (* (get total-rental-income metrics-data) u12))
              (property-value (get valuation property-data))
            )
            (if (> property-value u0)
              (/ (* annual-income u10000) property-value)
              u0
            )
          )
        u0
      )
    u0
  )
)

;; Validate property ownership
(define-private (validate-property-owner (property-id uint) (claimed-owner principal))
  (match (map-get? estate-registry property-id)
    property-data
      (is-eq (get owner property-data) claimed-owner)
    false
  )
)