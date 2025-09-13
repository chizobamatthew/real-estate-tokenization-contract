;; Rental Income Distribution Smart Contract
;; This contract manages automated rental income distribution to token holders

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u400))
(define-constant ERR_NOT_FOUND (err u401))
(define-constant ERR_ALREADY_EXISTS (err u402))
(define-constant ERR_INVALID_PARAMS (err u403))
(define-constant ERR_INSUFFICIENT_FUNDS (err u404))
(define-constant ERR_DISTRIBUTION_FAILED (err u405))
(define-constant ERR_PROPERTY_NOT_ACTIVE (err u406))
(define-constant ERR_ALREADY_DISTRIBUTED (err u407))

;; Contract owner
(define-constant CONTRACT_OWNER tx-sender)

;; Constants
(define-constant PRECISION u1000000) ;; 6 decimal places for calculations
(define-constant BASIS_POINTS u10000) ;; For percentage calculations
(define-constant MAX_MANAGEMENT_FEE u1000) ;; 10% maximum management fee

;; Data structures
(define-map rental-properties
  uint
  {
    property-id: uint,
    property-manager: principal,
    monthly-rent: uint,
    management-fee-rate: uint, ;; in basis points (100 = 1%)
    is-active: bool,
    total-collected: uint,
    total-distributed: uint,
    creation-date: uint,
    last-collection-date: uint
  }
)

(define-map income-distributions
  {property-id: uint, period: uint}
  {
    distribution-id: uint,
    property-id: uint,
    period: uint,
    total-income: uint,
    management-fees: uint,
    net-distributable: uint,
    distribution-date: uint,
    is-distributed: bool,
    recipient-count: uint
  }
)

(define-map holder-distributions
  {property-id: uint, period: uint, holder: principal}
  {
    holder: principal,
    tokens-owned: uint,
    ownership-percentage: uint,
    distribution-amount: uint,
    claimed: bool,
    claim-date: (optional uint)
  }
)

(define-map property-expenses
  {property-id: uint, expense-id: uint}
  {
    expense-id: uint,
    property-id: uint,
    expense-type: (string-ascii 64),
    amount: uint,
    description: (string-ascii 256),
    recorded-by: principal,
    expense-date: uint,
    is-approved: bool
  }
)

(define-map property-income-history
  {property-id: uint, period: uint}
  {
    period: uint,
    gross-income: uint,
    total-expenses: uint,
    net-income: uint,
    occupancy-rate: uint,
    recorded-date: uint
  }
)

(define-map unclaimed-distributions principal uint)

;; Variables
(define-data-var next-distribution-id uint u1)
(define-data-var next-expense-id uint u1)
(define-data-var total-income-collected uint u0)
(define-data-var total-income-distributed uint u0)
(define-data-var total-management-fees uint u0)

;; Private functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT_OWNER)
)

(define-private (increment-distribution-id)
  (let ((current-id (var-get next-distribution-id)))
    (var-set next-distribution-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-expense-id)
  (let ((current-id (var-get next-expense-id)))
    (var-set next-expense-id (+ current-id u1))
    current-id
  )
)

(define-private (calculate-management-fee (income uint) (fee-rate uint))
  (/ (* income fee-rate) BASIS_POINTS)
)

(define-private (calculate-distribution-amount (net-amount uint) (ownership-percentage uint))
  (/ (* net-amount ownership-percentage) PRECISION)
)

(define-private (is-property-manager (property-id uint) (user principal))
  (match (map-get? rental-properties property-id)
    property (is-eq (get property-manager property) user)
    false
  )
)

;; Public functions - Property Management
(define-public (register-rental-property
  (property-id uint)
  (monthly-rent uint)
  (management-fee-rate uint)
)
  (begin
    (asserts! (> monthly-rent u0) ERR_INVALID_PARAMS)
    (asserts! (<= management-fee-rate MAX_MANAGEMENT_FEE) ERR_INVALID_PARAMS)
    (asserts! (is-none (map-get? rental-properties property-id)) ERR_ALREADY_EXISTS)
    
    (map-set rental-properties property-id {
      property-id: property-id,
      property-manager: tx-sender,
      monthly-rent: monthly-rent,
      management-fee-rate: management-fee-rate,
      is-active: true,
      total-collected: u0,
      total-distributed: u0,
      creation-date: block-height,
      last-collection-date: u0
    })
    
    (ok property-id)
  )
)

(define-public (record-rental-income
  (property-id uint)
  (period uint)
  (gross-income uint)
  (occupancy-rate uint)
)
  (match (map-get? rental-properties property-id)
    property
    (begin
      (asserts! (is-property-manager property-id tx-sender) ERR_UNAUTHORIZED)
      (asserts! (get is-active property) ERR_PROPERTY_NOT_ACTIVE)
      (asserts! (> gross-income u0) ERR_INVALID_PARAMS)
      (asserts! (<= occupancy-rate u100) ERR_INVALID_PARAMS)
      
      ;; Update property totals
      (map-set rental-properties property-id (merge property {
        total-collected: (+ (get total-collected property) gross-income),
        last-collection-date: block-height
      }))
      
      ;; Record income history
      (map-set property-income-history {property-id: property-id, period: period} {
        period: period,
        gross-income: gross-income,
        total-expenses: u0, ;; Will be updated when expenses are added
        net-income: gross-income, ;; Will be recalculated with expenses
        occupancy-rate: occupancy-rate,
        recorded-date: block-height
      })
      
      ;; Update global statistics
      (var-set total-income-collected (+ (var-get total-income-collected) gross-income))
      
      (ok gross-income)
    )
    ERR_NOT_FOUND
  )
)

(define-public (record-expense
  (property-id uint)
  (expense-type (string-ascii 64))
  (amount uint)
  (description (string-ascii 256))
)
  (let ((expense-id (increment-expense-id)))
    (begin
      (asserts! (is-property-manager property-id tx-sender) ERR_UNAUTHORIZED)
      (asserts! (> amount u0) ERR_INVALID_PARAMS)
      (asserts! (> (len expense-type) u0) ERR_INVALID_PARAMS)
      
      (map-set property-expenses {property-id: property-id, expense-id: expense-id} {
        expense-id: expense-id,
        property-id: property-id,
        expense-type: expense-type,
        amount: amount,
        description: description,
        recorded-by: tx-sender,
        expense-date: block-height,
        is-approved: true ;; Auto-approve for property managers
      })
      
      (ok expense-id)
    )
  )
)

(define-public (distribute-income
  (property-id uint)
  (period uint)
  (holders-data (list 100 {holder: principal, tokens: uint, percentage: uint}))
)
  (match (map-get? rental-properties property-id)
    property
    (match (map-get? property-income-history {property-id: property-id, period: period})
      income-record
      (let (
        (distribution-id (increment-distribution-id))
        (gross-income (get gross-income income-record))
        (management-fees (calculate-management-fee gross-income (get management-fee-rate property)))
        (net-distributable (- gross-income management-fees))
      )
        (begin
          (asserts! (is-property-manager property-id tx-sender) ERR_UNAUTHORIZED)
          (asserts! (get is-active property) ERR_PROPERTY_NOT_ACTIVE)
          (asserts! (is-none (map-get? income-distributions {property-id: property-id, period: period})) ERR_ALREADY_DISTRIBUTED)
          
          ;; Create distribution record
          (map-set income-distributions {property-id: property-id, period: period} {
            distribution-id: distribution-id,
            property-id: property-id,
            period: period,
            total-income: gross-income,
            management-fees: management-fees,
            net-distributable: net-distributable,
            distribution-date: block-height,
            is-distributed: true,
            recipient-count: (len holders-data)
          })
          
          ;; Note: Individual holder distributions will be calculated and claimed separately
          ;; This simplified version records the distribution availability
          
          ;; Update property totals
          (map-set rental-properties property-id (merge property {
            total-distributed: (+ (get total-distributed property) net-distributable)
          }))
          
          ;; Update global statistics
          (var-set total-income-distributed (+ (var-get total-income-distributed) net-distributable))
          (var-set total-management-fees (+ (var-get total-management-fees) management-fees))
          
          (ok distribution-id)
        )
      )
      ERR_NOT_FOUND
    )
    ERR_NOT_FOUND
  )
)

(define-private (process-single-holder-distribution 
  (holder-info {holder: principal, tokens: uint, percentage: uint})
)
  (let (
    (current-unclaimed (default-to u0 (map-get? unclaimed-distributions (get holder holder-info))))
  )
    (begin
      ;; This is just a placeholder - actual distribution amounts are calculated per property/period
      ;; The real distribution processing happens in the lambda above
      true
    )
  )
)

(define-private (process-holder-distribution (data {property-id: uint, period: uint, holder: principal, tokens: uint, percentage: uint, net-amount: uint}))
  (let (
    (distribution-amount (calculate-distribution-amount (get net-amount data) (get percentage data)))
  )
    (begin
      (map-set holder-distributions {
        property-id: (get property-id data), 
        period: (get period data), 
        holder: (get holder data)
      } {
        holder: (get holder data),
        tokens-owned: (get tokens data),
        ownership-percentage: (get percentage data),
        distribution-amount: distribution-amount,
        claimed: false,
        claim-date: none
      })
      
      ;; Add to unclaimed distributions
      (map-set unclaimed-distributions (get holder data) 
        (+ (default-to u0 (map-get? unclaimed-distributions (get holder data))) distribution-amount))
      
      true
    )
  )
)

(define-public (claim-distribution
  (property-id uint)
  (period uint)
  (tokens-owned uint)
  (ownership-percentage uint)
)
  (match (map-get? income-distributions {property-id: property-id, period: period})
    distribution
    (let (
      (distribution-amount (calculate-distribution-amount (get net-distributable distribution) ownership-percentage))
      (holder-key {property-id: property-id, period: period, holder: tx-sender})
      (existing-claim (map-get? holder-distributions holder-key))
    )
      (begin
        (asserts! (get is-distributed distribution) ERR_NOT_FOUND)
        (asserts! (is-none existing-claim) ERR_ALREADY_DISTRIBUTED)
        (asserts! (> distribution-amount u0) ERR_INVALID_PARAMS)
        
        ;; Create claim record
        (map-set holder-distributions holder-key {
          holder: tx-sender,
          tokens-owned: tokens-owned,
          ownership-percentage: ownership-percentage,
          distribution-amount: distribution-amount,
          claimed: true,
          claim-date: (some block-height)
        })
        
        (ok distribution-amount)
      )
    )
    ERR_NOT_FOUND
  )
)

(define-public (update-management-fee-rate
  (property-id uint)
  (new-rate uint)
)
  (match (map-get? rental-properties property-id)
    property
    (begin
      (asserts! (is-property-manager property-id tx-sender) ERR_UNAUTHORIZED)
      (asserts! (<= new-rate MAX_MANAGEMENT_FEE) ERR_INVALID_PARAMS)
      
      (map-set rental-properties property-id (merge property {
        management-fee-rate: new-rate
      }))
      
      (ok true)
    )
    ERR_NOT_FOUND
  )
)

;; Read-only functions
(define-read-only (get-rental-property (property-id uint))
  (match (map-get? rental-properties property-id)
    property (ok property)
    ERR_NOT_FOUND
  )
)

(define-read-only (get-income-distribution (property-id uint) (period uint))
  (match (map-get? income-distributions {property-id: property-id, period: period})
    distribution (ok distribution)
    ERR_NOT_FOUND
  )
)

(define-read-only (get-holder-distribution (property-id uint) (period uint) (holder principal))
  (match (map-get? holder-distributions {property-id: property-id, period: period, holder: holder})
    distribution (ok distribution)
    ERR_NOT_FOUND
  )
)

(define-read-only (get-property-income-history (property-id uint) (period uint))
  (match (map-get? property-income-history {property-id: property-id, period: period})
    history (ok history)
    ERR_NOT_FOUND
  )
)

(define-read-only (get-property-expense (property-id uint) (expense-id uint))
  (match (map-get? property-expenses {property-id: property-id, expense-id: expense-id})
    expense (ok expense)
    ERR_NOT_FOUND
  )
)

(define-read-only (get-unclaimed-distributions (holder principal))
  (ok (default-to u0 (map-get? unclaimed-distributions holder)))
)

;; Analytics functions
(define-read-only (get-contract-stats)
  (ok {
    total-income-collected: (var-get total-income-collected),
    total-income-distributed: (var-get total-income-distributed),
    total-management-fees: (var-get total-management-fees),
    next-distribution-id: (var-get next-distribution-id),
    next-expense-id: (var-get next-expense-id)
  })
)

(define-read-only (get-property-financial-summary (property-id uint))
  (match (map-get? rental-properties property-id)
    property
    (ok {
      property: property,
      collection-rate: (if (> (get monthly-rent property) u0)
                        (/ (* (get total-collected property) u100) 
                           (* (get monthly-rent property) u12)) ;; Assuming annual calculation
                        u0),
      distribution-efficiency: (if (> (get total-collected property) u0)
                                (/ (* (get total-distributed property) PRECISION) 
                                   (get total-collected property))
                                u0)
    })
    ERR_NOT_FOUND
  )
)

(define-read-only (get-holder-income-summary (holder principal))
  (ok {
    total-unclaimed: (default-to u0 (map-get? unclaimed-distributions holder))
  })
)

;; Emergency functions
(define-public (emergency-pause-property (property-id uint))
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (match (map-get? rental-properties property-id)
      property
      (begin
        (map-set rental-properties property-id (merge property { is-active: false }))
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

(define-public (emergency-approve-expense (property-id uint) (expense-id uint))
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (match (map-get? property-expenses {property-id: property-id, expense-id: expense-id})
      expense
      (begin
        (map-set property-expenses {property-id: property-id, expense-id: expense-id}
          (merge expense { is-approved: true }))
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Initialize contract
(begin
  (print "Rental Income Distribution Contract deployed successfully")
)
