;; Rural E-Commerce Token (Bazaar Token)
;; A decentralized marketplace platform for rural merchants and village traders
;; Enables secure peer-to-peer trading with reputation system and escrow protection

;; ===========================================
;; CONSTANTS AND ERROR CODES
;; ===========================================

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-MERCHANT-NOT-FOUND (err u404))
(define-constant ERR-PRODUCT-NOT-FOUND (err u405))
(define-constant ERR-ORDER-NOT-FOUND (err u406))
(define-constant ERR-INSUFFICIENT-FUNDS (err u407))
(define-constant ERR-INVALID-AMOUNT (err u408))
(define-constant ERR-ORDER-ALREADY-COMPLETED (err u409))
(define-constant ERR-ORDER-ALREADY-CANCELLED (err u410))
(define-constant ERR-MERCHANT-ALREADY-EXISTS (err u411))
(define-constant ERR-INVALID-QUANTITY (err u412))
(define-constant ERR-INSUFFICIENT-INVENTORY (err u413))
(define-constant ERR-INVALID-RATING (err u414))
(define-constant ERR-CANNOT-RATE-SELF (err u415))

;; Platform constants
(define-constant PLATFORM-FEE-PERCENT u2) ;; 2% platform fee
(define-constant MIN-REPUTATION-SCORE u0)
(define-constant MAX-REPUTATION-SCORE u1000)
(define-constant ESCROW-TIMEOUT u1440) ;; 24 hours in blocks (assuming 1min/block)

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Order status constants
(define-constant ORDER-STATUS-PENDING u1)
(define-constant ORDER-STATUS-CONFIRMED u2)
(define-constant ORDER-STATUS-SHIPPED u3)
(define-constant ORDER-STATUS-COMPLETED u4)
(define-constant ORDER-STATUS-CANCELLED u5)
(define-constant ORDER-STATUS-DISPUTED u6)

;; ===========================================
;; DATA VARIABLES
;; ===========================================

;; Global counters
(define-data-var merchant-id-nonce uint u0)
(define-data-var product-id-nonce uint u0)
(define-data-var order-id-nonce uint u0)
(define-data-var total-platform-fees uint u0)

;; ===========================================
;; DATA MAPS
;; ===========================================

;; Merchant registry
(define-map merchants
  { merchant-id: uint }
  {
    owner: principal,
    business-name: (string-ascii 100),
    description: (string-ascii 500),
    location: (string-ascii 200),
    reputation-score: uint,
    total-orders: uint,
    total-revenue: uint,
    is-active: bool,
    registration-block: uint
  }
)

;; Product catalog
(define-map products
  { product-id: uint }
  {
    merchant-id: uint,
    name: (string-ascii 100),
    description: (string-ascii 500),
    price-per-unit: uint,
    available-quantity: uint,
    category: (string-ascii 50),
    is-active: bool,
    creation-block: uint
  }
)

;; Order management
(define-map orders
  { order-id: uint }
  {
    buyer: principal,
    merchant-id: uint,
    product-id: uint,
    quantity: uint,
    total-amount: uint,
    platform-fee: uint,
    status: uint,
    creation-block: uint,
    completion-block: (optional uint),
    escrow-released: bool
  }
)

;; User balances for escrow
(define-map user-balances
  { user: principal }
  { balance: uint }
)

;; Merchant ratings
(define-map merchant-ratings
  { merchant-id: uint, rater: principal }
  { rating: uint, comment: (string-ascii 200), block-height: uint }
)

;; Principal to merchant ID mapping
(define-map principal-to-merchant
  { owner: principal }
  { merchant-id: uint }
)

;; ===========================================
;; PRIVATE FUNCTIONS
;; ===========================================

;; Calculate platform fee
(define-private (calculate-platform-fee (amount uint))
  (/ (* amount PLATFORM-FEE-PERCENT) u100)
)

;; Update merchant reputation
(define-private (update-merchant-reputation (merchant-id uint) (rating uint))
  (let (
    (merchant-data (unwrap! (map-get? merchants { merchant-id: merchant-id }) (err u404)))
    (current-score (get reputation-score merchant-data))
    (total-orders (get total-orders merchant-data))
    (new-score (if (is-eq total-orders u0)
                   rating
                   (/ (+ (* current-score total-orders) rating) (+ total-orders u1))))
  )
    (map-set merchants
      { merchant-id: merchant-id }
      (merge merchant-data { reputation-score: new-score })
    )
    (ok new-score)
  )
)

;; Release escrow funds
(define-private (release-escrow (order-id uint))
  (let (
    (order-data (unwrap! (map-get? orders { order-id: order-id }) ERR-ORDER-NOT-FOUND))
    (buyer (get buyer order-data))
    (merchant-id (get merchant-id order-data))
    (merchant-data (unwrap! (map-get? merchants { merchant-id: merchant-id }) ERR-MERCHANT-NOT-FOUND))
    (merchant-owner (get owner merchant-data))
    (total-amount (get total-amount order-data))
    (platform-fee (get platform-fee order-data))
    (merchant-amount (- total-amount platform-fee))
  )
    ;; Transfer funds to merchant
    (try! (as-contract (stx-transfer? merchant-amount tx-sender merchant-owner)))
    ;; Update platform fees
    (var-set total-platform-fees (+ (var-get total-platform-fees) platform-fee))
    ;; Mark escrow as released
    (map-set orders
      { order-id: order-id }
      (merge order-data { escrow-released: true })
    )
    (ok true)
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS
;; ===========================================

;; Register as a merchant
(define-public (register-merchant (business-name (string-ascii 100)) 
                                  (description (string-ascii 500)) 
                                  (location (string-ascii 200)))
  (let (
    (new-merchant-id (+ (var-get merchant-id-nonce) u1))
    (existing-merchant (map-get? principal-to-merchant { owner: tx-sender }))
  )
    (asserts! (is-none existing-merchant) ERR-MERCHANT-ALREADY-EXISTS)
    
    ;; Create merchant record
    (map-set merchants
      { merchant-id: new-merchant-id }
      {
        owner: tx-sender,
        business-name: business-name,
        description: description,
        location: location,
        reputation-score: u500, ;; Start with neutral reputation
        total-orders: u0,
        total-revenue: u0,
        is-active: true,
        registration-block: stacks-block-height
      }
    )
    
    ;; Map principal to merchant ID
    (map-set principal-to-merchant
      { owner: tx-sender }
      { merchant-id: new-merchant-id }
    )
    
    ;; Update nonce
    (var-set merchant-id-nonce new-merchant-id)
    (ok new-merchant-id)
  )
)

;; Add a product to catalog
(define-public (add-product (name (string-ascii 100))
                           (description (string-ascii 500))
                           (price-per-unit uint)
                           (available-quantity uint)
                           (category (string-ascii 50)))
  (let (
    (merchant-record (unwrap! (map-get? principal-to-merchant { owner: tx-sender }) ERR-NOT-AUTHORIZED))
    (merchant-id (get merchant-id merchant-record))
    (new-product-id (+ (var-get product-id-nonce) u1))
  )
    (asserts! (> price-per-unit u0) ERR-INVALID-AMOUNT)
    (asserts! (> available-quantity u0) ERR-INVALID-QUANTITY)
    
    ;; Create product record
    (map-set products
      { product-id: new-product-id }
      {
        merchant-id: merchant-id,
        name: name,
        description: description,
        price-per-unit: price-per-unit,
        available-quantity: available-quantity,
        category: category,
        is-active: true,
        creation-block: stacks-block-height
      }
    )
    
    ;; Update nonce
    (var-set product-id-nonce new-product-id)
    (ok new-product-id)
  )
)

;; Create an order
(define-public (create-order (merchant-id uint) (product-id uint) (quantity uint))
  (let (
    (product-data (unwrap! (map-get? products { product-id: product-id }) ERR-PRODUCT-NOT-FOUND))
    (merchant-data (unwrap! (map-get? merchants { merchant-id: merchant-id }) ERR-MERCHANT-NOT-FOUND))
    (price-per-unit (get price-per-unit product-data))
    (available-quantity (get available-quantity product-data))
    (total-amount (* price-per-unit quantity))
    (platform-fee (calculate-platform-fee total-amount))
    (new-order-id (+ (var-get order-id-nonce) u1))
  )
    (asserts! (> quantity u0) ERR-INVALID-QUANTITY)
    (asserts! (>= available-quantity quantity) ERR-INSUFFICIENT-INVENTORY)
    (asserts! (get is-active product-data) ERR-PRODUCT-NOT-FOUND)
    (asserts! (get is-active merchant-data) ERR-MERCHANT-NOT-FOUND)
    (asserts! (not (is-eq tx-sender (get owner merchant-data))) ERR-NOT-AUTHORIZED)
    
    ;; Transfer funds to escrow (contract)
    (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))
    
    ;; Update product inventory
    (map-set products
      { product-id: product-id }
      (merge product-data { available-quantity: (- available-quantity quantity) })
    )
    
    ;; Create order record
    (map-set orders
      { order-id: new-order-id }
      {
        buyer: tx-sender,
        merchant-id: merchant-id,
        product-id: product-id,
        quantity: quantity,
        total-amount: total-amount,
        platform-fee: platform-fee,
        status: ORDER-STATUS-PENDING,
        creation-block: stacks-block-height,
        completion-block: none,
        escrow-released: false
      }
    )
    
    ;; Update nonce
    (var-set order-id-nonce new-order-id)
    (ok new-order-id)
  )
)

;; Confirm order (merchant only)
(define-public (confirm-order (order-id uint))
  (let (
    (order-data (unwrap! (map-get? orders { order-id: order-id }) ERR-ORDER-NOT-FOUND))
    (merchant-id (get merchant-id order-data))
    (merchant-data (unwrap! (map-get? merchants { merchant-id: merchant-id }) ERR-MERCHANT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner merchant-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order-data) ORDER-STATUS-PENDING) ERR-ORDER-ALREADY-COMPLETED)
    
    ;; Update order status
    (map-set orders
      { order-id: order-id }
      (merge order-data { status: ORDER-STATUS-CONFIRMED })
    )
    (ok true)
  )
)

;; Complete order (buyer confirms receipt)
(define-public (complete-order (order-id uint))
  (let (
    (order-data (unwrap! (map-get? orders { order-id: order-id }) ERR-ORDER-NOT-FOUND))
    (merchant-id (get merchant-id order-data))
    (merchant-data (unwrap! (map-get? merchants { merchant-id: merchant-id }) ERR-MERCHANT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get buyer order-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order-data) ORDER-STATUS-CONFIRMED) ERR-ORDER-ALREADY-COMPLETED)
    
    ;; Update order status
    (map-set orders
      { order-id: order-id }
      (merge order-data { 
        status: ORDER-STATUS-COMPLETED,
        completion-block: (some stacks-block-height)
      })
    )
    
    ;; Release escrow funds
    (try! (release-escrow order-id))
    
    ;; Update merchant statistics
    (map-set merchants
      { merchant-id: merchant-id }
      (merge merchant-data {
        total-orders: (+ (get total-orders merchant-data) u1),
        total-revenue: (+ (get total-revenue merchant-data) (get total-amount order-data))
      })
    )
    
    (ok true)
  )
)

;; Rate a merchant after completing an order
(define-public (rate-merchant (merchant-id uint) (rating uint) (comment (string-ascii 200)))
  (let (
    (merchant-data (unwrap! (map-get? merchants { merchant-id: merchant-id }) ERR-MERCHANT-NOT-FOUND))
  )
    (asserts! (and (>= rating u1) (<= rating u10)) ERR-INVALID-RATING)
    (asserts! (not (is-eq tx-sender (get owner merchant-data))) ERR-CANNOT-RATE-SELF)
    
    ;; Store rating
    (map-set merchant-ratings
      { merchant-id: merchant-id, rater: tx-sender }
      {
        rating: (* rating u100), ;; Scale to 0-1000 for better precision
        comment: comment,
        block-height: stacks-block-height
      }
    )
    
    ;; Update merchant reputation
    (update-merchant-reputation merchant-id (* rating u100))
  )
)

;; Cancel order (buyer only, before confirmation)
(define-public (cancel-order (order-id uint))
  (let (
    (order-data (unwrap! (map-get? orders { order-id: order-id }) ERR-ORDER-NOT-FOUND))
    (product-data (unwrap! (map-get? products { product-id: (get product-id order-data) }) ERR-PRODUCT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get buyer order-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status order-data) ORDER-STATUS-PENDING) ERR-ORDER-ALREADY-COMPLETED)
    
    ;; Refund buyer
    (try! (as-contract (stx-transfer? (get total-amount order-data) tx-sender (get buyer order-data))))
    
    ;; Restore product inventory
    (map-set products
      { product-id: (get product-id order-data) }
      (merge product-data { 
        available-quantity: (+ (get available-quantity product-data) (get quantity order-data)) 
      })
    )
    
    ;; Update order status
    (map-set orders
      { order-id: order-id }
      (merge order-data { status: ORDER-STATUS-CANCELLED })
    )
    (ok true)
  )
)

;; ===========================================
;; READ-ONLY FUNCTIONS
;; ===========================================

;; Get merchant details
(define-read-only (get-merchant (merchant-id uint))
  (map-get? merchants { merchant-id: merchant-id })
)

;; Get product details
(define-read-only (get-product (product-id uint))
  (map-get? products { product-id: product-id })
)

;; Get order details
(define-read-only (get-order (order-id uint))
  (map-get? orders { order-id: order-id })
)

;; Get merchant ID by principal
(define-read-only (get-merchant-id (owner principal))
  (map-get? principal-to-merchant { owner: owner })
)

;; Get merchant rating
(define-read-only (get-merchant-rating (merchant-id uint) (rater principal))
  (map-get? merchant-ratings { merchant-id: merchant-id, rater: rater })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-merchants: (var-get merchant-id-nonce),
    total-products: (var-get product-id-nonce),
    total-orders: (var-get order-id-nonce),
    total-platform-fees: (var-get total-platform-fees)
  }
)

