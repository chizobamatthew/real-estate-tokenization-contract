;; Property Tokenization System Smart Contract
;; This contract handles real estate asset tokenization and fractional ownership

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u300))
(define-constant ERR_NOT_FOUND (err u301))
(define-constant ERR_ALREADY_EXISTS (err u302))
(define-constant ERR_INVALID_PARAMS (err u303))
(define-constant ERR_INSUFFICIENT_TOKENS (err u304))
(define-constant ERR_PROPERTY_NOT_ACTIVE (err u305))
(define-constant ERR_TRANSFER_FAILED (err u306))
(define-constant ERR_INVALID_PERCENTAGE (err u307))

;; Contract owner
(define-constant CONTRACT_OWNER tx-sender)

;; Constants
(define-constant PRECISION u1000000) ;; 6 decimal places for calculations
(define-constant MAX_PROPERTIES u10000)
(define-constant MAX_TOKENS_PER_PROPERTY u1000000)

;; Data structures
(define-map properties
  uint
  {
    property-id: uint,
    owner: principal,
    property-address: (string-ascii 256),
    property-type: (string-ascii 64),
    total-value: uint,
    total-tokens: uint,
    tokens-issued: uint,
    is-active: bool,
    creation-date: uint,
    last-valuation-date: uint,
    property-hash: (buff 32)
  }
)

(define-map property-tokens
  {property-id: uint, holder: principal}
  {
    tokens-owned: uint,
    purchase-date: uint,
    purchase-price: uint,
    is-active: bool
  }
)

(define-map user-properties principal (list 100 uint))
(define-map property-holders uint (list 1000 principal))

(define-map property-metadata
  uint
  {
    description: (string-ascii 512),
    location: (string-ascii 128),
    square-footage: uint,
    bedrooms: uint,
    bathrooms: uint,
    year-built: uint,
    property-features: (string-ascii 256)
  }
)

(define-map property-valuations
  {property-id: uint, valuation-date: uint}
  {
    appraised-value: uint,
    appraiser: principal,
    valuation-method: (string-ascii 64),
    notes: (string-ascii 256)
  }
)

;; Variables
(define-data-var next-property-id uint u1)
(define-data-var total-properties uint u0)
(define-data-var total-tokens-issued uint u0)
(define-data-var total-value-locked uint u0)

;; Private functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT_OWNER)
)

(define-private (increment-property-id)
  (let ((current-id (var-get next-property-id)))
    (var-set next-property-id (+ current-id u1))
    current-id
  )
)

(define-private (calculate-token-price (property-value uint) (total-tokens uint))
  (/ property-value total-tokens)
)

(define-private (calculate-ownership-percentage (tokens-owned uint) (total-tokens uint))
  (/ (* tokens-owned PRECISION) total-tokens)
)

(define-private (is-property-active (property-id uint))
  (match (map-get? properties property-id)
    property (get is-active property)
    false
  )
)

;; Public functions - Property Management
(define-public (tokenize-property
  (property-address (string-ascii 256))
  (property-type (string-ascii 64))
  (total-value uint)
  (total-tokens uint)
  (property-hash (buff 32))
  (description (string-ascii 512))
  (location (string-ascii 128))
  (square-footage uint)
  (bedrooms uint)
  (bathrooms uint)
  (year-built uint)
  (property-features (string-ascii 256))
)
  (let ((property-id (increment-property-id))
        (current-user-props (default-to (list) (map-get? user-properties tx-sender))))
    (begin
      (asserts! (> total-value u0) ERR_INVALID_PARAMS)
      (asserts! (> total-tokens u0) ERR_INVALID_PARAMS)
      (asserts! (<= total-tokens MAX_TOKENS_PER_PROPERTY) ERR_INVALID_PARAMS)
      (asserts! (> (len property-address) u0) ERR_INVALID_PARAMS)
      (asserts! (> (len property-type) u0) ERR_INVALID_PARAMS)
      
      ;; Create property record
      (map-set properties property-id {
        property-id: property-id,
        owner: tx-sender,
        property-address: property-address,
        property-type: property-type,
        total-value: total-value,
        total-tokens: total-tokens,
        tokens-issued: u0,
        is-active: true,
        creation-date: block-height,
        last-valuation-date: block-height,
        property-hash: property-hash
      })
      
      ;; Store metadata
      (map-set property-metadata property-id {
        description: description,
        location: location,
        square-footage: square-footage,
        bedrooms: bedrooms,
        bathrooms: bathrooms,
        year-built: year-built,
        property-features: property-features
      })
      
      ;; Initial valuation
      (map-set property-valuations {property-id: property-id, valuation-date: block-height} {
        appraised-value: total-value,
        appraiser: tx-sender,
        valuation-method: "initial",
        notes: "Initial property tokenization valuation"
      })
      
      ;; Update user properties
      (map-set user-properties tx-sender 
        (unwrap! (as-max-len? (append current-user-props property-id) u100) ERR_INVALID_PARAMS))
      
      ;; Update counters
      (var-set total-properties (+ (var-get total-properties) u1))
      (var-set total-value-locked (+ (var-get total-value-locked) total-value))
      
      (ok property-id)
    )
  )
)

(define-public (issue-tokens
  (property-id uint)
  (recipient principal)
  (token-amount uint)
)
  (match (map-get? properties property-id)
    property
    (let (
      (current-issued (get tokens-issued property))
      (total-tokens (get total-tokens property))
      (remaining-tokens (- total-tokens current-issued))
      (token-price (calculate-token-price (get total-value property) total-tokens))
      (purchase-price (* token-amount token-price))
      (current-holding (default-to {
        tokens-owned: u0,
        purchase-date: u0,
        purchase-price: u0,
        is-active: false
      } (map-get? property-tokens {property-id: property-id, holder: recipient})))
      (current-holders (default-to (list) (map-get? property-holders property-id)))
      (current-recipient-props (default-to (list) (map-get? user-properties recipient)))
    )
      (begin
        (asserts! (is-eq (get owner property) tx-sender) ERR_UNAUTHORIZED)
        (asserts! (get is-active property) ERR_PROPERTY_NOT_ACTIVE)
        (asserts! (> token-amount u0) ERR_INVALID_PARAMS)
        (asserts! (<= token-amount remaining-tokens) ERR_INSUFFICIENT_TOKENS)
        
        ;; Update property token issuance
        (map-set properties property-id (merge property {
          tokens-issued: (+ current-issued token-amount)
        }))
        
        ;; Update or create token holding
        (map-set property-tokens {property-id: property-id, holder: recipient} {
          tokens-owned: (+ (get tokens-owned current-holding) token-amount),
          purchase-date: block-height,
          purchase-price: (+ (get purchase-price current-holding) purchase-price),
          is-active: true
        })
        
        ;; Add to property holders if new holder
        (if (not (get is-active current-holding))
          (map-set property-holders property-id 
            (unwrap! (as-max-len? (append current-holders recipient) u1000) ERR_INVALID_PARAMS))
          true
        )
        
        ;; Add to recipient properties if not already present
        (if (is-none (index-of current-recipient-props property-id))
          (map-set user-properties recipient
            (unwrap! (as-max-len? (append current-recipient-props property-id) u100) ERR_INVALID_PARAMS))
          true
        )
        
        ;; Update global counters
        (var-set total-tokens-issued (+ (var-get total-tokens-issued) token-amount))
        
        (ok token-amount)
      )
    )
    ERR_NOT_FOUND
  )
)

(define-public (transfer-tokens
  (property-id uint)
  (recipient principal)
  (token-amount uint)
)
  (let (
    (sender-holding (map-get? property-tokens {property-id: property-id, holder: tx-sender}))
    (recipient-holding (default-to {
      tokens-owned: u0,
      purchase-date: u0,
      purchase-price: u0,
      is-active: false
    } (map-get? property-tokens {property-id: property-id, holder: recipient})))
    (current-holders (default-to (list) (map-get? property-holders property-id)))
    (recipient-props (default-to (list) (map-get? user-properties recipient)))
  )
    (match sender-holding
      sender-tokens
      (begin
        (asserts! (is-property-active property-id) ERR_PROPERTY_NOT_ACTIVE)
        (asserts! (> token-amount u0) ERR_INVALID_PARAMS)
        (asserts! (>= (get tokens-owned sender-tokens) token-amount) ERR_INSUFFICIENT_TOKENS)
        (asserts! (get is-active sender-tokens) ERR_INVALID_PARAMS)
        
        ;; Update sender's holding
        (map-set property-tokens {property-id: property-id, holder: tx-sender} 
          (merge sender-tokens {
            tokens-owned: (- (get tokens-owned sender-tokens) token-amount)
          }))
        
        ;; Update recipient's holding
        (map-set property-tokens {property-id: property-id, holder: recipient} {
          tokens-owned: (+ (get tokens-owned recipient-holding) token-amount),
          purchase-date: block-height,
          purchase-price: (+ (get purchase-price recipient-holding) u0), ;; Transfer at no cost
          is-active: true
        })
        
        ;; Add recipient to holders if new
        (if (not (get is-active recipient-holding))
          (map-set property-holders property-id 
            (unwrap! (as-max-len? (append current-holders recipient) u1000) ERR_INVALID_PARAMS))
          true
        )
        
        ;; Add property to recipient's portfolio if not present
        (if (is-none (index-of recipient-props property-id))
          (map-set user-properties recipient
            (unwrap! (as-max-len? (append recipient-props property-id) u100) ERR_INVALID_PARAMS))
          true
        )
        
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

(define-public (update-property-valuation
  (property-id uint)
  (new-value uint)
  (valuation-method (string-ascii 64))
  (notes (string-ascii 256))
)
  (match (map-get? properties property-id)
    property
    (begin
      (asserts! (is-eq (get owner property) tx-sender) ERR_UNAUTHORIZED)
      (asserts! (get is-active property) ERR_PROPERTY_NOT_ACTIVE)
      (asserts! (> new-value u0) ERR_INVALID_PARAMS)
      
      ;; Update property valuation
      (map-set properties property-id (merge property {
        total-value: new-value,
        last-valuation-date: block-height
      }))
      
      ;; Record valuation history
      (map-set property-valuations {property-id: property-id, valuation-date: block-height} {
        appraised-value: new-value,
        appraiser: tx-sender,
        valuation-method: valuation-method,
        notes: notes
      })
      
      ;; Update total value locked
      (var-set total-value-locked 
        (+ (- (var-get total-value-locked) (get total-value property)) new-value))
      
      (ok true)
    )
    ERR_NOT_FOUND
  )
)

(define-public (deactivate-property (property-id uint))
  (match (map-get? properties property-id)
    property
    (begin
      (asserts! (is-eq (get owner property) tx-sender) ERR_UNAUTHORIZED)
      (map-set properties property-id (merge property { is-active: false }))
      (ok true)
    )
    ERR_NOT_FOUND
  )
)

;; Read-only functions
(define-read-only (get-property-details (property-id uint))
  (match (map-get? properties property-id)
    property (ok property)
    ERR_NOT_FOUND
  )
)

(define-read-only (get-property-metadata (property-id uint))
  (match (map-get? property-metadata property-id)
    metadata (ok metadata)
    ERR_NOT_FOUND
  )
)

(define-read-only (get-token-holding (property-id uint) (holder principal))
  (match (map-get? property-tokens {property-id: property-id, holder: holder})
    holding (ok holding)
    ERR_NOT_FOUND
  )
)

(define-read-only (get-user-properties (user principal))
  (ok (default-to (list) (map-get? user-properties user)))
)

(define-read-only (get-property-holders (property-id uint))
  (ok (default-to (list) (map-get? property-holders property-id)))
)

(define-read-only (get-ownership-percentage (property-id uint) (holder principal))
  (match (map-get? property-tokens {property-id: property-id, holder: holder})
    holding
    (match (map-get? properties property-id)
      property
      (ok (calculate-ownership-percentage (get tokens-owned holding) (get total-tokens property)))
      ERR_NOT_FOUND
    )
    ERR_NOT_FOUND
  )
)

(define-read-only (get-token-price (property-id uint))
  (match (map-get? properties property-id)
    property
    (ok (calculate-token-price (get total-value property) (get total-tokens property)))
    ERR_NOT_FOUND
  )
)

(define-read-only (get-property-valuation (property-id uint) (valuation-date uint))
  (match (map-get? property-valuations {property-id: property-id, valuation-date: valuation-date})
    valuation (ok valuation)
    ERR_NOT_FOUND
  )
)

;; Analytics functions
(define-read-only (get-contract-stats)
  (ok {
    total-properties: (var-get total-properties),
    total-tokens-issued: (var-get total-tokens-issued),
    total-value-locked: (var-get total-value-locked),
    next-property-id: (var-get next-property-id)
  })
)

(define-read-only (get-property-stats (property-id uint))
  (match (map-get? properties property-id)
    property
    (let ((holders (default-to (list) (map-get? property-holders property-id))))
      (ok {
        property: property,
        total-holders: (len holders),
        ownership-distributed: (> (get tokens-issued property) u0),
        utilization-rate: (/ (* (get tokens-issued property) PRECISION) (get total-tokens property))
      })
    )
    ERR_NOT_FOUND
  )
)

(define-read-only (get-user-portfolio-stats (user principal))
  (let ((user-props (default-to (list) (map-get? user-properties user))))
    (ok {
      total-properties: (len user-props),
      properties: user-props
    })
  )
)

;; Emergency functions
(define-public (emergency-deactivate-property (property-id uint))
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (match (map-get? properties property-id)
      property
      (begin
        (map-set properties property-id (merge property { is-active: false }))
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Initialize contract
(begin
  (print "Property Tokenization System Contract deployed successfully")
)
