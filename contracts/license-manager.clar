;; License Manager Smart Contract
;; Manages IP license agreements, licensee registration, compliance tracking, and renewals

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-LICENSE-NOT-FOUND (err u101))
(define-constant ERR-LICENSEE-NOT-FOUND (err u102))
(define-constant ERR-LICENSE-EXPIRED (err u103))
(define-constant ERR-LICENSE-INACTIVE (err u104))
(define-constant ERR-INVALID-AMOUNT (err u105))
(define-constant ERR-ALREADY-EXISTS (err u106))
(define-constant ERR-INVALID-STATUS (err u107))

;; License status codes
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-EXPIRED u2)
(define-constant STATUS-TERMINATED u3)
(define-constant STATUS-SUSPENDED u4)

;; License types
(define-constant TYPE-EXCLUSIVE u1)
(define-constant TYPE-NON-EXCLUSIVE u2)
(define-constant TYPE-PERPETUAL u3)
(define-constant TYPE-TERM-LIMITED u4)

;; Data Variables
(define-data-var license-nonce uint u0)
(define-data-var licensee-nonce uint u0)
(define-data-var payment-nonce uint u0)

;; Data Maps
(define-map licenses
  { license-id: uint }
  {
    licensor: principal,
    ip-name: (string-ascii 100),
    license-type: uint,
    royalty-rate: uint,
    start-block: uint,
    end-block: uint,
    status: uint,
    total-payments: uint,
    created-at: uint
  }
)

(define-map licensees
  { licensee-id: uint }
  {
    licensee-address: principal,
    license-id: uint,
    compliance-status: bool,
    last-compliance-check: uint,
    violations-count: uint,
    active: bool,
    joined-at: uint
  }
)

(define-map payments
  { payment-id: uint }
  {
    license-id: uint,
    licensee-id: uint,
    amount: uint,
    payment-block: uint,
    period-start: uint,
    period-end: uint
  }
)

(define-map license-ownership
  { licensor: principal, ip-name: (string-ascii 100) }
  { license-id: uint }
)

(define-map licensee-by-address
  { address: principal, license-id: uint }
  { licensee-id: uint }
)

;; Private Functions
(define-private (is-license-owner (license-id uint) (caller principal))
  (match (map-get? licenses { license-id: license-id })
    license (is-eq (get licensor license) caller)
    false
  )
)

(define-private (is-license-valid (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    license (and
      (is-eq (get status license) STATUS-ACTIVE)
      (or
        (is-eq (get end-block license) u0)
        (< stacks-block-height (get end-block license))
      )
    )
    false
  )
)

;; Public Functions

;; Create a new IP license
(define-public (create-license
    (ip-name (string-ascii 100))
    (license-type uint)
    (royalty-rate uint)
    (duration-blocks uint)
  )
  (let
    (
      (new-license-id (+ (var-get license-nonce) u1))
      (end-block (if (> duration-blocks u0)
                    (+ stacks-block-height duration-blocks)
                    u0))
    )
    (asserts! (> royalty-rate u0) ERR-INVALID-AMOUNT)
    (asserts! (<= license-type TYPE-TERM-LIMITED) ERR-INVALID-STATUS)
    
    (map-set licenses
      { license-id: new-license-id }
      {
        licensor: tx-sender,
        ip-name: ip-name,
        license-type: license-type,
        royalty-rate: royalty-rate,
        start-block: stacks-block-height,
        end-block: end-block,
        status: STATUS-ACTIVE,
        total-payments: u0,
        created-at: stacks-block-height
      }
    )
    
    (map-set license-ownership
      { licensor: tx-sender, ip-name: ip-name }
      { license-id: new-license-id }
    )
    
    (var-set license-nonce new-license-id)
    (ok new-license-id)
  )
)

;; Register a new licensee for a license
(define-public (register-licensee (license-id uint) (licensee-address principal))
  (let
    (
      (new-licensee-id (+ (var-get licensee-nonce) u1))
    )
    (asserts! (is-license-owner license-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-license-valid license-id) ERR-LICENSE-INACTIVE)
    
    (asserts! (is-none (map-get? licensee-by-address 
      { address: licensee-address, license-id: license-id }))
      ERR-ALREADY-EXISTS)
    
    (map-set licensees
      { licensee-id: new-licensee-id }
      {
        licensee-address: licensee-address,
        license-id: license-id,
        compliance-status: true,
        last-compliance-check: stacks-block-height,
        violations-count: u0,
        active: true,
        joined-at: stacks-block-height
      }
    )
    
    (map-set licensee-by-address
      { address: licensee-address, license-id: license-id }
      { licensee-id: new-licensee-id }
    )
    
    (var-set licensee-nonce new-licensee-id)
    (ok new-licensee-id)
  )
)

;; Update compliance status for a licensee
(define-public (update-compliance-status
    (licensee-id uint)
    (is-compliant bool)
  )
  (let
    (
      (licensee (unwrap! (map-get? licensees { licensee-id: licensee-id })
                         ERR-LICENSEE-NOT-FOUND))
      (license-id (get license-id licensee))
    )
    (asserts! (is-license-owner license-id tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-set licensees
      { licensee-id: licensee-id }
      (merge licensee {
        compliance-status: is-compliant,
        last-compliance-check: stacks-block-height,
        violations-count: (if is-compliant
                            (get violations-count licensee)
                            (+ (get violations-count licensee) u1))
      })
    )
    (ok true)
  )
)

;; Record a royalty payment
(define-public (record-payment
    (license-id uint)
    (licensee-id uint)
    (amount uint)
    (period-start uint)
    (period-end uint)
  )
  (let
    (
      (new-payment-id (+ (var-get payment-nonce) u1))
      (license (unwrap! (map-get? licenses { license-id: license-id })
                       ERR-LICENSE-NOT-FOUND))
      (licensee (unwrap! (map-get? licensees { licensee-id: licensee-id })
                        ERR-LICENSEE-NOT-FOUND))
    )
    (asserts! (is-eq (get license-id licensee) license-id) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (is-license-valid license-id) ERR-LICENSE-INACTIVE)
    
    (map-set payments
      { payment-id: new-payment-id }
      {
        license-id: license-id,
        licensee-id: licensee-id,
        amount: amount,
        payment-block: stacks-block-height,
        period-start: period-start,
        period-end: period-end
      }
    )
    
    (map-set licenses
      { license-id: license-id }
      (merge license {
        total-payments: (+ (get total-payments license) amount)
      })
    )
    
    (var-set payment-nonce new-payment-id)
    (ok new-payment-id)
  )
)

;; Renew a license
(define-public (renew-license (license-id uint) (additional-blocks uint))
  (let
    (
      (license (unwrap! (map-get? licenses { license-id: license-id })
                       ERR-LICENSE-NOT-FOUND))
      (current-end (get end-block license))
    )
    (asserts! (is-license-owner license-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> additional-blocks u0) ERR-INVALID-AMOUNT)
    
    (map-set licenses
      { license-id: license-id }
      (merge license {
        end-block: (if (is-eq current-end u0)
                     (+ stacks-block-height additional-blocks)
                     (+ current-end additional-blocks)),
        status: STATUS-ACTIVE
      })
    )
    (ok true)
  )
)

;; Terminate a license
(define-public (terminate-license (license-id uint))
  (let
    (
      (license (unwrap! (map-get? licenses { license-id: license-id })
                       ERR-LICENSE-NOT-FOUND))
    )
    (asserts! (is-license-owner license-id tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-set licenses
      { license-id: license-id }
      (merge license { status: STATUS-TERMINATED })
    )
    (ok true)
  )
)

;; Transfer license to new owner
(define-public (transfer-license (license-id uint) (new-owner principal))
  (let
    (
      (license (unwrap! (map-get? licenses { license-id: license-id })
                       ERR-LICENSE-NOT-FOUND))
    )
    (asserts! (is-license-owner license-id tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-set licenses
      { license-id: license-id }
      (merge license { licensor: new-owner })
    )
    
    (map-set license-ownership
      { licensor: new-owner, ip-name: (get ip-name license) }
      { license-id: license-id }
    )
    (ok true)
  )
)

;; Deactivate a licensee
(define-public (deactivate-licensee (licensee-id uint))
  (let
    (
      (licensee (unwrap! (map-get? licensees { licensee-id: licensee-id })
                        ERR-LICENSEE-NOT-FOUND))
      (license-id (get license-id licensee))
    )
    (asserts! (is-license-owner license-id tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-set licensees
      { licensee-id: licensee-id }
      (merge licensee { active: false })
    )
    (ok true)
  )
)

;; Read-Only Functions

;; Get license details
(define-read-only (get-license-details (license-id uint))
  (ok (map-get? licenses { license-id: license-id }))
)

;; Get licensee information
(define-read-only (get-licensee-info (licensee-id uint))
  (ok (map-get? licensees { licensee-id: licensee-id }))
)

;; Get payment details
(define-read-only (get-payment-details (payment-id uint))
  (ok (map-get? payments { payment-id: payment-id }))
)

;; Check if license is active
(define-read-only (is-license-active (license-id uint))
  (ok (is-license-valid license-id))
)

;; Check compliance status
(define-read-only (check-compliance (licensee-id uint))
  (match (map-get? licensees { licensee-id: licensee-id })
    licensee (ok (get compliance-status licensee))
    ERR-LICENSEE-NOT-FOUND
  )
)

;; Get licensee by address and license
(define-read-only (get-licensee-by-address (address principal) (license-id uint))
  (ok (map-get? licensee-by-address { address: address, license-id: license-id }))
)

;; Get license by IP name and owner
(define-read-only (get-license-by-ip (licensor principal) (ip-name (string-ascii 100)))
  (ok (map-get? license-ownership { licensor: licensor, ip-name: ip-name }))
)

;; Get current counters
(define-read-only (get-license-count)
  (ok (var-get license-nonce))
)

(define-read-only (get-licensee-count)
  (ok (var-get licensee-nonce))
)

(define-read-only (get-payment-count)
  (ok (var-get payment-nonce))
)

;; title: license-manager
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

