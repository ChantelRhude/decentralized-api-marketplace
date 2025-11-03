;; API Registry Contract
;; Manages API registration, provider profiles, usage tracking, and billing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-price (err u104))
(define-constant err-insufficient-payment (err u105))
(define-constant err-api-inactive (err u106))
(define-constant err-rate-limit-exceeded (err u107))
(define-constant err-invalid-version (err u108))

;; Data Variables
(define-data-var api-counter uint u0)
(define-data-var subscription-counter uint u0)
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee

;; Data Maps
(define-map apis
  { api-id: uint }
  {
    provider: principal,
    name: (string-ascii 64),
    description: (string-utf8 256),
    endpoint-url: (string-ascii 128),
    price-per-call: uint,
    rate-limit: uint,
    active: bool,
    total-calls: uint,
    uptime-percentage: uint,
    created-at: uint,
    version: (string-ascii 16)
  }
)

(define-map api-versions
  { api-id: uint, version: (string-ascii 16) }
  {
    endpoint-url: (string-ascii 128),
    active: bool,
    released-at: uint
  }
)

(define-map provider-profiles
  { provider: principal }
  {
    company-name: (string-utf8 64),
    total-apis: uint,
    total-revenue: uint,
    reputation-score: uint,
    joined-at: uint
  }
)

(define-map subscriptions
  { subscription-id: uint }
  {
    consumer: principal,
    api-id: uint,
    api-key: (buff 32),
    calls-made: uint,
    total-paid: uint,
    active: bool,
    subscribed-at: uint,
    last-call-at: uint
  }
)

(define-map consumer-api-keys
  { consumer: principal, api-id: uint }
  { subscription-id: uint }
)

(define-map usage-stats
  { api-id: uint, period: uint }
  {
    total-calls: uint,
    unique-consumers: uint,
    revenue: uint,
    uptime-events: uint,
    downtime-events: uint
  }
)

(define-map sla-terms
  { api-id: uint }
  {
    guaranteed-uptime: uint,
    max-response-time: uint,
    support-level: (string-ascii 32),
    penalty-percentage: uint
  }
)

;; Read-only functions

(define-read-only (get-api (api-id uint))
  (map-get? apis { api-id: api-id })
)

(define-read-only (get-provider-profile (provider principal))
  (map-get? provider-profiles { provider: provider })
)

(define-read-only (get-subscription (subscription-id uint))
  (map-get? subscriptions { subscription-id: subscription-id })
)

(define-read-only (get-consumer-subscription (consumer principal) (api-id uint))
  (match (map-get? consumer-api-keys { consumer: consumer, api-id: api-id })
    entry (map-get? subscriptions { subscription-id: (get subscription-id entry) })
    none
  )
)

(define-read-only (get-usage-stats (api-id uint) (period uint))
  (map-get? usage-stats { api-id: api-id, period: period })
)

(define-read-only (get-sla-terms (api-id uint))
  (map-get? sla-terms { api-id: api-id })
)

(define-read-only (get-api-version (api-id uint) (version (string-ascii 16)))
  (map-get? api-versions { api-id: api-id, version: version })
)

(define-read-only (calculate-call-cost (api-id uint) (num-calls uint))
  (match (map-get? apis { api-id: api-id })
    api-data (ok (* (get price-per-call api-data) num-calls))
    err-not-found
  )
)

;; Public functions

(define-public (register-api 
    (name (string-ascii 64))
    (description (string-utf8 256))
    (endpoint-url (string-ascii 128))
    (price-per-call uint)
    (rate-limit uint)
    (version (string-ascii 16))
  )
  (let
    (
      (api-id (+ (var-get api-counter) u1))
      (provider tx-sender)
    )
    (asserts! (> price-per-call u0) err-invalid-price)
    
    ;; Create or update provider profile
    (match (map-get? provider-profiles { provider: provider })
      existing-profile
        (map-set provider-profiles
          { provider: provider }
          (merge existing-profile { total-apis: (+ (get total-apis existing-profile) u1) })
        )
      (map-set provider-profiles
        { provider: provider }
        {
          company-name: u"New Provider",
          total-apis: u1,
          total-revenue: u0,
          reputation-score: u100,
          joined-at: stacks-block-height
        }
      )
    )
    
    ;; Register API
    (map-set apis
      { api-id: api-id }
      {
        provider: provider,
        name: name,
        description: description,
        endpoint-url: endpoint-url,
        price-per-call: price-per-call,
        rate-limit: rate-limit,
        active: true,
        total-calls: u0,
        uptime-percentage: u100,
        created-at: stacks-block-height,
        version: version
      }
    )
    
    ;; Register initial version
    (map-set api-versions
      { api-id: api-id, version: version }
      {
        endpoint-url: endpoint-url,
        active: true,
        released-at: stacks-block-height
      }
    )
    
    (var-set api-counter api-id)
    (ok api-id)
  )
)

(define-public (subscribe-to-api (api-id uint))
  (let
    (
      (api-data (unwrap! (map-get? apis { api-id: api-id }) err-not-found))
      (subscription-id (+ (var-get subscription-counter) u1))
      (consumer tx-sender)
      (api-key (sha256 (concat (unwrap-panic (to-consensus-buff? consumer)) (unwrap-panic (to-consensus-buff? api-id)))))
    )
    (asserts! (get active api-data) err-api-inactive)
    (asserts! (is-none (map-get? consumer-api-keys { consumer: consumer, api-id: api-id })) err-already-exists)
    
    ;; Create subscription
    (map-set subscriptions
      { subscription-id: subscription-id }
      {
        consumer: consumer,
        api-id: api-id,
        api-key: api-key,
        calls-made: u0,
        total-paid: u0,
        active: true,
        subscribed-at: stacks-block-height,
        last-call-at: u0
      }
    )
    
    (map-set consumer-api-keys
      { consumer: consumer, api-id: api-id }
      { subscription-id: subscription-id }
    )
    
    (var-set subscription-counter subscription-id)
    (ok { subscription-id: subscription-id, api-key: api-key })
  )
)

(define-public (record-api-call (api-id uint) (num-calls uint))
  (let
    (
      (api-data (unwrap! (map-get? apis { api-id: api-id }) err-not-found))
      (consumer tx-sender)
      (subscription-key (unwrap! (map-get? consumer-api-keys { consumer: consumer, api-id: api-id }) err-unauthorized))
      (subscription-data (unwrap! (map-get? subscriptions { subscription-id: (get subscription-id subscription-key) }) err-not-found))
      (cost (* (get price-per-call api-data) num-calls))
      (platform-fee (/ (* cost (var-get platform-fee-percentage)) u100))
      (provider-payment (- cost platform-fee))
      (current-period (/ stacks-block-height u144)) ;; Daily periods
    )
    (asserts! (get active api-data) err-api-inactive)
    (asserts! (get active subscription-data) err-unauthorized)
    (asserts! (<= num-calls (get rate-limit api-data)) err-rate-limit-exceeded)
    
    ;; Process payment
    (try! (stx-transfer? cost consumer (get provider api-data)))
    
    ;; Update subscription
    (map-set subscriptions
      { subscription-id: (get subscription-id subscription-key) }
      (merge subscription-data {
        calls-made: (+ (get calls-made subscription-data) num-calls),
        total-paid: (+ (get total-paid subscription-data) cost),
        last-call-at: stacks-block-height
      })
    )
    
    ;; Update API stats
    (map-set apis
      { api-id: api-id }
      (merge api-data { total-calls: (+ (get total-calls api-data) num-calls) })
    )
    
    ;; Update usage stats for period
    (match (map-get? usage-stats { api-id: api-id, period: current-period })
      existing-stats
        (map-set usage-stats
          { api-id: api-id, period: current-period }
          (merge existing-stats {
            total-calls: (+ (get total-calls existing-stats) num-calls),
            revenue: (+ (get revenue existing-stats) provider-payment)
          })
        )
      (map-set usage-stats
        { api-id: api-id, period: current-period }
        {
          total-calls: num-calls,
          unique-consumers: u1,
          revenue: provider-payment,
          uptime-events: u0,
          downtime-events: u0
        }
      )
    )
    
    ;; Update provider revenue
    (match (map-get? provider-profiles { provider: (get provider api-data) })
      profile
        (map-set provider-profiles
          { provider: (get provider api-data) }
          (merge profile { total-revenue: (+ (get total-revenue profile) provider-payment) })
        )
      true
    )
    
    (ok { calls-recorded: num-calls, cost: cost })
  )
)

(define-public (set-sla-terms 
    (api-id uint)
    (guaranteed-uptime uint)
    (max-response-time uint)
    (support-level (string-ascii 32))
    (penalty-percentage uint)
  )
  (let
    (
      (api-data (unwrap! (map-get? apis { api-id: api-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get provider api-data)) err-unauthorized)
    
    (map-set sla-terms
      { api-id: api-id }
      {
        guaranteed-uptime: guaranteed-uptime,
        max-response-time: max-response-time,
        support-level: support-level,
        penalty-percentage: penalty-percentage
      }
    )
    (ok true)
  )
)

(define-public (release-new-version 
    (api-id uint)
    (version (string-ascii 16))
    (endpoint-url (string-ascii 128))
  )
  (let
    (
      (api-data (unwrap! (map-get? apis { api-id: api-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get provider api-data)) err-unauthorized)
    (asserts! (is-none (map-get? api-versions { api-id: api-id, version: version })) err-already-exists)
    
    (map-set api-versions
      { api-id: api-id, version: version }
      {
        endpoint-url: endpoint-url,
        active: true,
        released-at: stacks-block-height
      }
    )
    
    (map-set apis
      { api-id: api-id }
      (merge api-data { version: version, endpoint-url: endpoint-url })
    )
    
    (ok true)
  )
)

(define-public (update-api-status (api-id uint) (active bool))
  (let
    (
      (api-data (unwrap! (map-get? apis { api-id: api-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get provider api-data)) err-unauthorized)
    
    (map-set apis
      { api-id: api-id }
      (merge api-data { active: active })
    )
    (ok true)
  )
)

(define-public (update-pricing (api-id uint) (new-price uint))
  (let
    (
      (api-data (unwrap! (map-get? apis { api-id: api-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get provider api-data)) err-unauthorized)
    (asserts! (> new-price u0) err-invalid-price)
    
    (map-set apis
      { api-id: api-id }
      (merge api-data { price-per-call: new-price })
    )
    (ok true)
  )
)

(define-public (cancel-subscription (api-id uint))
  (let
    (
      (consumer tx-sender)
      (subscription-key (unwrap! (map-get? consumer-api-keys { consumer: consumer, api-id: api-id }) err-not-found))
      (subscription-data (unwrap! (map-get? subscriptions { subscription-id: (get subscription-id subscription-key) }) err-not-found))
    )
    (map-set subscriptions
      { subscription-id: (get subscription-id subscription-key) }
      (merge subscription-data { active: false })
    )
    (ok true)
  )
)

(define-public (update-provider-profile (company-name (string-utf8 64)))
  (let
    (
      (provider tx-sender)
      (existing-profile (unwrap! (map-get? provider-profiles { provider: provider }) err-not-found))
    )
    (map-set provider-profiles
      { provider: provider }
      (merge existing-profile { company-name: company-name })
    )
    (ok true)
  )
)

;; title: api-registry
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

