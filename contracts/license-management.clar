;; License Management Smart Contract
;; Manages IP licensing, transfers, and royalty payments with automated enforcement

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-invalid-input (err u204))
(define-constant err-license-expired (err u205))
(define-constant err-license-revoked (err u206))
(define-constant err-insufficient-payment (err u207))

;; Data Variables
(define-data-var license-id-nonce uint u0)
(define-data-var royalty-pool uint u0)
(define-data-var total-licenses uint u0)

;; Data Maps
(define-map licenses
    { license-id: uint }
    {
        ip-id: uint,
        licensor: principal,
        licensee: principal,
        license-type: (string-ascii 20),
        created-at: uint,
        start-date: uint,
        end-date: (optional uint),
        royalty-rate: uint,
        upfront-fee: uint,
        territory: (string-ascii 100),
        usage-rights: (string-ascii 200),
        status: (string-ascii 20),
        renewable: bool,
        exclusive: bool,
        sublicense-allowed: bool
    }
)

(define-map license-payments
    { license-id: uint, payment-id: uint }
    {
        payer: principal,
        amount: uint,
        payment-type: (string-ascii 20),
        timestamp: uint,
        period-start: (optional uint),
        period-end: (optional uint),
        notes: (string-ascii 100)
    }
)

(define-map license-payment-count
    { license-id: uint }
    { count: uint }
)

(define-map royalty-accounts
    { ip-id: uint }
    {
        total-earned: uint,
        total-paid: uint,
        pending-amount: uint,
        last-payment: uint
    }
)

(define-map authorized-agents
    { agent: principal }
    { authorized: bool, registered-at: uint }
)

(define-map ip-licenses
    { ip-id: uint, license-index: uint }
    { license-id: uint }
)

(define-map ip-license-count
    { ip-id: uint }
    { count: uint }
)

(define-map licensee-licenses
    { licensee: principal, license-index: uint }
    { license-id: uint }
)

(define-map licensee-license-count
    { licensee: principal }
    { count: uint }
)

(define-map usage-reports
    { license-id: uint, report-id: uint }
    {
        reported-by: principal,
        usage-amount: uint,
        revenue-generated: uint,
        report-period: (string-ascii 20),
        timestamp: uint,
        verified: bool
    }
)

(define-map usage-report-count
    { license-id: uint }
    { count: uint }
)

;; Authorization Functions
(define-public (authorize-agent (agent principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set authorized-agents
            { agent: agent }
            { authorized: true, registered-at: stacks-block-height }
        )
        (ok true)
    )
)

(define-public (revoke-agent (agent principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set authorized-agents
            { agent: agent }
            { authorized: false, registered-at: stacks-block-height }
        )
        (ok true)
    )
)

;; License Creation
(define-public (create-license
    (ip-id uint)
    (licensee principal)
    (license-type (string-ascii 20))
    (start-date uint)
    (end-date (optional uint))
    (royalty-rate uint)
    (upfront-fee uint)
    (territory (string-ascii 100))
    (usage-rights (string-ascii 200))
    (renewable bool)
    (exclusive bool)
    (sublicense-allowed bool)
)
    (let
        (
            (new-license-id (+ (var-get license-id-nonce) u1))
            (licensor tx-sender)
            (ip-license-count-val (default-to u0 (get count (map-get? ip-license-count { ip-id: ip-id }))))
            (licensee-count (default-to u0 (get count (map-get? licensee-license-count { licensee: licensee }))))
        )
        (asserts! (> start-date stacks-block-height) err-invalid-input)
        (asserts! (<= royalty-rate u10000) err-invalid-input) ;; Max 100% (10000 basis points)
        (asserts! (> (len territory) u0) err-invalid-input)
        (asserts! (> (len usage-rights) u0) err-invalid-input)
        
        ;; Create license
        (map-set licenses
            { license-id: new-license-id }
            {
                ip-id: ip-id,
                licensor: licensor,
                licensee: licensee,
                license-type: license-type,
                created-at: stacks-block-height,
                start-date: start-date,
                end-date: end-date,
                royalty-rate: royalty-rate,
                upfront-fee: upfront-fee,
                territory: territory,
                usage-rights: usage-rights,
                status: "pending",
                renewable: renewable,
                exclusive: exclusive,
                sublicense-allowed: sublicense-allowed
            }
        )
        
        ;; Update IP license tracking
        (map-set ip-licenses
            { ip-id: ip-id, license-index: ip-license-count-val }
            { license-id: new-license-id }
        )
        
        (map-set ip-license-count
            { ip-id: ip-id }
            { count: (+ ip-license-count-val u1) }
        )
        
        ;; Update licensee tracking
        (map-set licensee-licenses
            { licensee: licensee, license-index: licensee-count }
            { license-id: new-license-id }
        )
        
        (map-set licensee-license-count
            { licensee: licensee }
            { count: (+ licensee-count u1) }
        )
        
        ;; Initialize payment count and usage report count
        (map-set license-payment-count
            { license-id: new-license-id }
            { count: u0 }
        )
        
        (map-set usage-report-count
            { license-id: new-license-id }
            { count: u0 }
        )
        
        ;; Initialize royalty account if needed
        (if (is-none (map-get? royalty-accounts { ip-id: ip-id }))
            (map-set royalty-accounts
                { ip-id: ip-id }
                {
                    total-earned: u0,
                    total-paid: u0,
                    pending-amount: u0,
                    last-payment: u0
                }
            )
            true
        )
        
        ;; Update global counters
        (var-set license-id-nonce new-license-id)
        (var-set total-licenses (+ (var-get total-licenses) u1))
        
        (ok new-license-id)
    )
)

;; License Activation (after payment)
(define-public (activate-license (license-id uint))
    (let
        (
            (license-info (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get licensee license-info)) err-unauthorized)
        (asserts! (is-eq (get status license-info) "pending") err-invalid-input)
        
        ;; Payment validation would happen here (simplified)
        ;; In a full implementation, this would check STX transfer
        
        (map-set licenses
            { license-id: license-id }
            (merge license-info { status: "active" })
        )
        
        (ok true)
    )
)

;; Payment Processing
(define-public (make-payment
    (license-id uint)
    (amount uint)
    (payment-type (string-ascii 20))
    (period-start (optional uint))
    (period-end (optional uint))
    (notes (string-ascii 100))
)
    (let
        (
            (license-info (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
            (payment-count (default-to u0 (get count (map-get? license-payment-count { license-id: license-id }))))
            (ip-id (get ip-id license-info))
            (royalty-account (default-to 
                { total-earned: u0, total-paid: u0, pending-amount: u0, last-payment: u0 }
                (map-get? royalty-accounts { ip-id: ip-id })
            ))
        )
        (asserts! (is-eq tx-sender (get licensee license-info)) err-unauthorized)
        (asserts! (> amount u0) err-invalid-input)
        
        ;; Record payment
        (map-set license-payments
            { license-id: license-id, payment-id: payment-count }
            {
                payer: tx-sender,
                amount: amount,
                payment-type: payment-type,
                timestamp: stacks-block-height,
                period-start: period-start,
                period-end: period-end,
                notes: notes
            }
        )
        
        ;; Update payment count
        (map-set license-payment-count
            { license-id: license-id }
            { count: (+ payment-count u1) }
        )
        
        ;; Update royalty account
        (map-set royalty-accounts
            { ip-id: ip-id }
            {
                total-earned: (+ (get total-earned royalty-account) amount),
                total-paid: (get total-paid royalty-account),
                pending-amount: (+ (get pending-amount royalty-account) amount),
                last-payment: stacks-block-height
            }
        )
        
        ;; Update global royalty pool
        (var-set royalty-pool (+ (var-get royalty-pool) amount))
        
        (ok true)
    )
)

;; Royalty Distribution
(define-public (distribute-royalties (ip-id uint) (amount uint))
    (let
        (
            (royalty-account (unwrap! (map-get? royalty-accounts { ip-id: ip-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner)
                     (is-authorized-agent tx-sender)) err-unauthorized)
        (asserts! (<= amount (get pending-amount royalty-account)) err-insufficient-payment)
        
        ;; Update royalty account
        (map-set royalty-accounts
            { ip-id: ip-id }
            {
                total-earned: (get total-earned royalty-account),
                total-paid: (+ (get total-paid royalty-account) amount),
                pending-amount: (- (get pending-amount royalty-account) amount),
                last-payment: (get last-payment royalty-account)
            }
        )
        
        ;; Update global royalty pool
        (var-set royalty-pool (- (var-get royalty-pool) amount))
        
        ;; In a full implementation, STX transfer would happen here
        
        (ok true)
    )
)

;; License Management
(define-public (revoke-license (license-id uint))
    (let
        (
            (license-info (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get licensor license-info)) err-unauthorized)
        (asserts! (not (is-eq (get status license-info) "revoked")) err-license-revoked)
        
        (map-set licenses
            { license-id: license-id }
            (merge license-info { status: "revoked" })
        )
        
        (ok true)
    )
)

(define-public (renew-license (license-id uint) (new-end-date uint))
    (let
        (
            (license-info (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get licensor license-info)) err-unauthorized)
        (asserts! (get renewable license-info) err-unauthorized)
        (asserts! (is-eq (get status license-info) "active") err-invalid-input)
        (asserts! (> new-end-date stacks-block-height) err-invalid-input)
        
        (map-set licenses
            { license-id: license-id }
            (merge license-info { end-date: (some new-end-date) })
        )
        
        (ok true)
    )
)

;; Usage Reporting
(define-public (submit-usage-report
    (license-id uint)
    (usage-amount uint)
    (revenue-generated uint)
    (report-period (string-ascii 20))
)
    (let
        (
            (license-info (unwrap! (map-get? licenses { license-id: license-id }) err-not-found))
            (report-count (default-to u0 (get count (map-get? usage-report-count { license-id: license-id }))))
        )
        (asserts! (is-eq tx-sender (get licensee license-info)) err-unauthorized)
        (asserts! (is-eq (get status license-info) "active") err-invalid-input)
        
        (map-set usage-reports
            { license-id: license-id, report-id: report-count }
            {
                reported-by: tx-sender,
                usage-amount: usage-amount,
                revenue-generated: revenue-generated,
                report-period: report-period,
                timestamp: stacks-block-height,
                verified: false
            }
        )
        
        (map-set usage-report-count
            { license-id: license-id }
            { count: (+ report-count u1) }
        )
        
        (ok true)
    )
)

(define-public (verify-usage-report (license-id uint) (report-id uint))
    (let
        (
            (report-info (unwrap! (map-get? usage-reports { license-id: license-id, report-id: report-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner)
                     (is-authorized-agent tx-sender)) err-unauthorized)
        
        (map-set usage-reports
            { license-id: license-id, report-id: report-id }
            (merge report-info { verified: true })
        )
        
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-license-info (license-id uint))
    (map-get? licenses { license-id: license-id })
)

(define-read-only (get-payment-info (license-id uint) (payment-id uint))
    (map-get? license-payments { license-id: license-id, payment-id: payment-id })
)

(define-read-only (get-payment-count (license-id uint))
    (default-to u0 (get count (map-get? license-payment-count { license-id: license-id })))
)

(define-read-only (get-royalty-account (ip-id uint))
    (map-get? royalty-accounts { ip-id: ip-id })
)

(define-read-only (is-authorized-agent (agent principal))
    (default-to false (get authorized (map-get? authorized-agents { agent: agent })))
)

(define-read-only (get-ip-licenses (ip-id uint) (license-index uint))
    (map-get? ip-licenses { ip-id: ip-id, license-index: license-index })
)

(define-read-only (get-ip-license-count (ip-id uint))
    (default-to u0 (get count (map-get? ip-license-count { ip-id: ip-id })))
)

(define-read-only (get-licensee-licenses (licensee principal) (license-index uint))
    (map-get? licensee-licenses { licensee: licensee, license-index: license-index })
)

(define-read-only (get-licensee-license-count (licensee principal))
    (default-to u0 (get count (map-get? licensee-license-count { licensee: licensee })))
)

(define-read-only (get-usage-report (license-id uint) (report-id uint))
    (map-get? usage-reports { license-id: license-id, report-id: report-id })
)

(define-read-only (get-usage-report-count (license-id uint))
    (default-to u0 (get count (map-get? usage-report-count { license-id: license-id })))
)

(define-read-only (get-total-licenses)
    (var-get total-licenses)
)

(define-read-only (get-royalty-pool)
    (var-get royalty-pool)
)

(define-read-only (get-current-license-id)
    (var-get license-id-nonce)
)

;; License validation
(define-read-only (is-license-active (license-id uint))
    (match (map-get? licenses { license-id: license-id })
        license-info (and (is-eq (get status license-info) "active")
                         (>= stacks-block-height (get start-date license-info))
                         (match (get end-date license-info)
                             end-date (<= stacks-block-height end-date)
                             true))
        false
    )
)

(define-read-only (is-license-expired (license-id uint))
    (match (map-get? licenses { license-id: license-id })
        license-info (match (get end-date license-info)
            end-date (> stacks-block-height end-date)
            false)
        false
    )
)

(define-read-only (get-contract-owner)
    contract-owner
)

;; title: license-management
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

