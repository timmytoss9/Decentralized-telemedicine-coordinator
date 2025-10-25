;; title: consultation-booking-processor
;; version: 1.0.0
;; summary: Manages telemedicine consultations with provider directories, scheduling, insurance claims, and prescription coordination
;; description: A comprehensive smart contract for decentralized telemedicine coordination across healthcare providers

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-insufficient-payment (err u105))
(define-constant err-already-processed (err u106))
(define-constant err-not-available (err u107))
(define-constant err-invalid-credentials (err u108))

;; Provider status constants
(define-constant status-pending u0)
(define-constant status-active u1)
(define-constant status-inactive u2)
(define-constant status-suspended u3)

;; Appointment status constants
(define-constant appt-scheduled u0)
(define-constant appt-completed u1)
(define-constant appt-cancelled u2)
(define-constant appt-no-show u3)

;; Claim status constants
(define-constant claim-submitted u0)
(define-constant claim-approved u1)
(define-constant claim-denied u2)
(define-constant claim-paid u3)

;; Data Variables
(define-data-var provider-id-nonce uint u0)
(define-data-var appointment-id-nonce uint u0)
(define-data-var claim-id-nonce uint u0)
(define-data-var prescription-id-nonce uint u0)
(define-data-var total-providers uint u0)
(define-data-var total-appointments uint u0)
(define-data-var total-claims-processed uint u0)

;; Data Maps

;; Provider registry with comprehensive information
(define-map providers
  { provider-id: uint }
  {
    wallet: principal,
    name: (string-ascii 100),
    specialty: (string-ascii 50),
    license-number: (string-ascii 50),
    status: uint,
    rating: uint,
    total-consultations: uint,
    consultation-fee: uint,
    registered-at: uint
  }
)

;; Provider wallet to ID mapping
(define-map provider-wallet-to-id
  { wallet: principal }
  { provider-id: uint }
)

;; Appointment records
(define-map appointments
  { appointment-id: uint }
  {
    patient: principal,
    provider-id: uint,
    scheduled-time: uint,
    duration: uint,
    consultation-fee: uint,
    status: uint,
    insurance-claim-id: (optional uint),
    prescription-id: (optional uint),
    created-at: uint,
    completed-at: (optional uint)
  }
)

;; Insurance claims
(define-map insurance-claims
  { claim-id: uint }
  {
    appointment-id: uint,
    patient: principal,
    provider-id: uint,
    insurance-company: (string-ascii 100),
    policy-number: (string-ascii 50),
    claim-amount: uint,
    approved-amount: uint,
    status: uint,
    submitted-at: uint,
    processed-at: (optional uint)
  }
)

;; Prescriptions
(define-map prescriptions
  { prescription-id: uint }
  {
    appointment-id: uint,
    patient: principal,
    provider-id: uint,
    medication: (string-ascii 100),
    dosage: (string-ascii 50),
    duration: uint,
    refills-allowed: uint,
    refills-remaining: uint,
    issued-at: uint,
    valid-until: uint
  }
)

;; Provider availability schedule
(define-map provider-availability
  { provider-id: uint, time-slot: uint }
  { available: bool }
)

;; Patient appointment history
(define-map patient-appointments
  { patient: principal, index: uint }
  { appointment-id: uint }
)

;; Payment records
(define-map payments
  { appointment-id: uint }
  {
    patient-paid: uint,
    insurance-paid: uint,
    provider-received: uint,
    processed: bool
  }
)

;; Public Functions

;; Register a new healthcare provider
(define-public (register-provider (name (string-ascii 100)) (specialty (string-ascii 50)) (license-number (string-ascii 50)) (consultation-fee uint))
  (let
    (
      (new-provider-id (+ (var-get provider-id-nonce) u1))
      (caller tx-sender)
    )
    ;; Check if provider already registered
    (asserts! (is-none (map-get? provider-wallet-to-id { wallet: caller })) err-already-exists)
    
    ;; Create provider record
    (map-set providers
      { provider-id: new-provider-id }
      {
        wallet: caller,
        name: name,
        specialty: specialty,
        license-number: license-number,
        status: status-pending,
        rating: u50,
        total-consultations: u0,
        consultation-fee: consultation-fee,
        registered-at: stacks-block-height
      }
    )
    
    ;; Map wallet to provider ID
    (map-set provider-wallet-to-id
      { wallet: caller }
      { provider-id: new-provider-id }
    )
    
    ;; Update counters
    (var-set provider-id-nonce new-provider-id)
    (var-set total-providers (+ (var-get total-providers) u1))
    
    (ok new-provider-id)
  )
)

;; Activate provider (owner only)
(define-public (activate-provider (provider-id uint))
  (let
    (
      (provider-data (unwrap! (map-get? providers { provider-id: provider-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set providers
      { provider-id: provider-id }
      (merge provider-data { status: status-active })
    )
    
    (ok true)
  )
)

;; Book an appointment
(define-public (book-appointment (provider-id uint) (scheduled-time uint) (duration uint))
  (let
    (
      (new-appointment-id (+ (var-get appointment-id-nonce) u1))
      (provider-data (unwrap! (map-get? providers { provider-id: provider-id }) err-not-found))
      (consultation-fee (get consultation-fee provider-data))
      (caller tx-sender)
    )
    ;; Verify provider is active
    (asserts! (is-eq (get status provider-data) status-active) err-not-available)
    
    ;; Check availability
    (asserts! (default-to true (get available (map-get? provider-availability { provider-id: provider-id, time-slot: scheduled-time }))) err-not-available)
    
    ;; Create appointment
    (map-set appointments
      { appointment-id: new-appointment-id }
      {
        patient: caller,
        provider-id: provider-id,
        scheduled-time: scheduled-time,
        duration: duration,
        consultation-fee: consultation-fee,
        status: appt-scheduled,
        insurance-claim-id: none,
        prescription-id: none,
        created-at: stacks-block-height,
        completed-at: none
      }
    )
    
    ;; Mark time slot as unavailable
    (map-set provider-availability
      { provider-id: provider-id, time-slot: scheduled-time }
      { available: false }
    )
    
    ;; Initialize payment record
    (map-set payments
      { appointment-id: new-appointment-id }
      {
        patient-paid: u0,
        insurance-paid: u0,
        provider-received: u0,
        processed: false
      }
    )
    
    ;; Update counters
    (var-set appointment-id-nonce new-appointment-id)
    (var-set total-appointments (+ (var-get total-appointments) u1))
    
    (ok new-appointment-id)
  )
)

;; Complete appointment (provider only)
(define-public (complete-appointment (appointment-id uint))
  (let
    (
      (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
      (provider-id (get provider-id appointment-data))
      (provider-data (unwrap! (map-get? providers { provider-id: provider-id }) err-not-found))
    )
    ;; Verify caller is the provider
    (asserts! (is-eq tx-sender (get wallet provider-data)) err-unauthorized)
    
    ;; Verify appointment is scheduled
    (asserts! (is-eq (get status appointment-data) appt-scheduled) err-invalid-status)
    
    ;; Update appointment status
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data { 
        status: appt-completed,
        completed-at: (some stacks-block-height)
      })
    )
    
    ;; Update provider stats
    (map-set providers
      { provider-id: provider-id }
      (merge provider-data { 
        total-consultations: (+ (get total-consultations provider-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Submit insurance claim
(define-public (submit-insurance-claim (appointment-id uint) (insurance-company (string-ascii 100)) (policy-number (string-ascii 50)))
  (let
    (
      (new-claim-id (+ (var-get claim-id-nonce) u1))
      (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
      (caller tx-sender)
    )
    ;; Verify caller is the patient
    (asserts! (is-eq caller (get patient appointment-data)) err-unauthorized)
    
    ;; Verify appointment is completed
    (asserts! (is-eq (get status appointment-data) appt-completed) err-invalid-status)
    
    ;; Create insurance claim
    (map-set insurance-claims
      { claim-id: new-claim-id }
      {
        appointment-id: appointment-id,
        patient: caller,
        provider-id: (get provider-id appointment-data),
        insurance-company: insurance-company,
        policy-number: policy-number,
        claim-amount: (get consultation-fee appointment-data),
        approved-amount: u0,
        status: claim-submitted,
        submitted-at: stacks-block-height,
        processed-at: none
      }
    )
    
    ;; Link claim to appointment
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data { insurance-claim-id: (some new-claim-id) })
    )
    
    ;; Update counter
    (var-set claim-id-nonce new-claim-id)
    
    (ok new-claim-id)
  )
)

;; Process insurance claim (owner only - simulating insurance approval)
(define-public (process-insurance-claim (claim-id uint) (approved-amount uint) (approve bool))
  (let
    (
      (claim-data (unwrap! (map-get? insurance-claims { claim-id: claim-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status claim-data) claim-submitted) err-already-processed)
    
    (map-set insurance-claims
      { claim-id: claim-id }
      (merge claim-data {
        approved-amount: approved-amount,
        status: (if approve claim-approved claim-denied),
        processed-at: (some stacks-block-height)
      })
    )
    
    (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
    
    (ok true)
  )
)

;; Issue prescription (provider only)
(define-public (issue-prescription (appointment-id uint) (medication (string-ascii 100)) (dosage (string-ascii 50)) (duration uint) (refills uint))
  (let
    (
      (new-prescription-id (+ (var-get prescription-id-nonce) u1))
      (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
      (provider-id (get provider-id appointment-data))
      (provider-data (unwrap! (map-get? providers { provider-id: provider-id }) err-not-found))
    )
    ;; Verify caller is the provider
    (asserts! (is-eq tx-sender (get wallet provider-data)) err-unauthorized)
    
    ;; Verify appointment is completed
    (asserts! (is-eq (get status appointment-data) appt-completed) err-invalid-status)
    
    ;; Create prescription
    (map-set prescriptions
      { prescription-id: new-prescription-id }
      {
        appointment-id: appointment-id,
        patient: (get patient appointment-data),
        provider-id: provider-id,
        medication: medication,
        dosage: dosage,
        duration: duration,
        refills-allowed: refills,
        refills-remaining: refills,
        issued-at: stacks-block-height,
        valid-until: (+ stacks-block-height duration)
      }
    )
    
    ;; Link prescription to appointment
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data { prescription-id: (some new-prescription-id) })
    )
    
    ;; Update counter
    (var-set prescription-id-nonce new-prescription-id)
    
    (ok new-prescription-id)
  )
)

;; Cancel appointment
(define-public (cancel-appointment (appointment-id uint))
  (let
    (
      (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
    )
    ;; Verify caller is the patient
    (asserts! (is-eq tx-sender (get patient appointment-data)) err-unauthorized)
    
    ;; Verify appointment is scheduled
    (asserts! (is-eq (get status appointment-data) appt-scheduled) err-invalid-status)
    
    ;; Update appointment status
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data { status: appt-cancelled })
    )
    
    ;; Free up time slot
    (map-set provider-availability
      { provider-id: (get provider-id appointment-data), time-slot: (get scheduled-time appointment-data) }
      { available: true }
    )
    
    (ok true)
  )
)

;; Set provider availability
(define-public (set-availability (time-slot uint) (available bool))
  (let
    (
      (provider-mapping (unwrap! (map-get? provider-wallet-to-id { wallet: tx-sender }) err-not-found))
      (provider-id (get provider-id provider-mapping))
    )
    (map-set provider-availability
      { provider-id: provider-id, time-slot: time-slot }
      { available: available }
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get provider information
(define-read-only (get-provider (provider-id uint))
  (ok (map-get? providers { provider-id: provider-id }))
)

;; Get provider by wallet
(define-read-only (get-provider-by-wallet (wallet principal))
  (match (map-get? provider-wallet-to-id { wallet: wallet })
    provider-mapping (ok (map-get? providers { provider-id: (get provider-id provider-mapping) }))
    (ok none)
  )
)

;; Get appointment details
(define-read-only (get-appointment (appointment-id uint))
  (ok (map-get? appointments { appointment-id: appointment-id }))
)

;; Get insurance claim details
(define-read-only (get-claim (claim-id uint))
  (ok (map-get? insurance-claims { claim-id: claim-id }))
)

;; Get prescription details
(define-read-only (get-prescription (prescription-id uint))
  (ok (map-get? prescriptions { prescription-id: prescription-id }))
)

;; Check provider availability
(define-read-only (check-availability (provider-id uint) (time-slot uint))
  (ok (default-to true (get available (map-get? provider-availability { provider-id: provider-id, time-slot: time-slot }))))
)

;; Get payment information
(define-read-only (get-payment-info (appointment-id uint))
  (ok (map-get? payments { appointment-id: appointment-id }))
)

;; Get system statistics
(define-read-only (get-system-stats)
  (ok {
    total-providers: (var-get total-providers),
    total-appointments: (var-get total-appointments),
    total-claims-processed: (var-get total-claims-processed)
  })
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

