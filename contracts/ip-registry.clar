;; IP Registry Smart Contract
;; A comprehensive smart contract to register copyrights, patents, and trademarks as NFTs

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-not-owner (err u105))
(define-constant err-invalid-category (err u106))

;; Data Variables
(define-data-var ip-id-nonce uint u0)
(define-data-var total-registrations uint u0)

;; NFT Definition
(define-non-fungible-token intellectual-property uint)

;; Data Maps
(define-map ip-registry
    { ip-id: uint }
    {
        title: (string-ascii 100),
        description: (string-ascii 500),
        category: (string-ascii 20),
        creator: principal,
        owner: principal,
        created-at: uint,
        registered-at: uint,
        expiry-date: (optional uint),
        status: (string-ascii 20),
        priority-date: (optional uint),
        jurisdiction: (string-ascii 50),
        document-hash: (string-ascii 64),
        metadata-uri: (optional (string-ascii 200)),
        verified: bool
    }
)

(define-map ip-transfers
    { ip-id: uint, transfer-id: uint }
    {
        from: principal,
        to: principal,
        timestamp: uint,
        price: uint,
        notes: (string-ascii 200)
    }
)

(define-map ip-transfer-count
    { ip-id: uint }
    { count: uint }
)

(define-map creator-ips
    { creator: principal, ip-index: uint }
    { ip-id: uint }
)

(define-map creator-ip-count
    { creator: principal }
    { count: uint }
)

(define-map authorized-verifiers
    { verifier: principal }
    { authorized: bool, registered-at: uint }
)

(define-map ip-categories-stats
    { category: (string-ascii 20) }
    { count: uint }
)

;; Authorization Functions
(define-public (authorize-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set authorized-verifiers
            { verifier: verifier }
            { authorized: true, registered-at: stacks-block-height }
        )
        (ok true)
    )
)

(define-public (revoke-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set authorized-verifiers
            { verifier: verifier }
            { authorized: false, registered-at: stacks-block-height }
        )
        (ok true)
    )
)

;; IP Registration
(define-public (register-ip
    (title (string-ascii 100))
    (description (string-ascii 500))
    (category (string-ascii 20))
    (expiry-date (optional uint))
    (priority-date (optional uint))
    (jurisdiction (string-ascii 50))
    (document-hash (string-ascii 64))
    (metadata-uri (optional (string-ascii 200)))
)
    (let
        (
            (new-ip-id (+ (var-get ip-id-nonce) u1))
            (creator tx-sender)
            (creator-count (default-to u0 (get count (map-get? creator-ip-count { creator: creator }))))
            (category-count (default-to u0 (get count (map-get? ip-categories-stats { category: category }))))
        )
        (asserts! (> (len title) u0) err-invalid-input)
        (asserts! (> (len description) u0) err-invalid-input)
        (asserts! (> (len document-hash) u0) err-invalid-input)
        (asserts! (is-valid-category category) err-invalid-category)
        
        ;; Mint NFT to creator
        (try! (nft-mint? intellectual-property new-ip-id creator))
        
        ;; Register IP information
        (map-set ip-registry
            { ip-id: new-ip-id }
            {
                title: title,
                description: description,
                category: category,
                creator: creator,
                owner: creator,
                created-at: stacks-block-height,
                registered-at: stacks-block-height,
                expiry-date: expiry-date,
                status: "active",
                priority-date: priority-date,
                jurisdiction: jurisdiction,
                document-hash: document-hash,
                metadata-uri: metadata-uri,
                verified: false
            }
        )
        
        ;; Update creator tracking
        (map-set creator-ips
            { creator: creator, ip-index: creator-count }
            { ip-id: new-ip-id }
        )
        
        (map-set creator-ip-count
            { creator: creator }
            { count: (+ creator-count u1) }
        )
        
        ;; Update category statistics
        (map-set ip-categories-stats
            { category: category }
            { count: (+ category-count u1) }
        )
        
        ;; Initialize transfer count
        (map-set ip-transfer-count
            { ip-id: new-ip-id }
            { count: u0 }
        )
        
        ;; Update global counters
        (var-set ip-id-nonce new-ip-id)
        (var-set total-registrations (+ (var-get total-registrations) u1))
        
        (ok new-ip-id)
    )
)

;; IP Transfer
(define-public (transfer-ip
    (ip-id uint)
    (new-owner principal)
    (transfer-price uint)
    (notes (string-ascii 200))
)
    (let
        (
            (ip-info (unwrap! (map-get? ip-registry { ip-id: ip-id }) err-not-found))
            (current-owner (unwrap! (nft-get-owner? intellectual-property ip-id) err-not-found))
            (transfer-count (default-to u0 (get count (map-get? ip-transfer-count { ip-id: ip-id }))))
        )
        (asserts! (is-eq tx-sender current-owner) err-not-owner)
        (asserts! (is-eq (get status ip-info) "active") err-invalid-input)
        (asserts! (not (is-eq tx-sender new-owner)) err-invalid-input)
        
        ;; Transfer NFT
        (try! (nft-transfer? intellectual-property ip-id tx-sender new-owner))
        
        ;; Record transfer history
        (map-set ip-transfers
            { ip-id: ip-id, transfer-id: transfer-count }
            {
                from: tx-sender,
                to: new-owner,
                timestamp: stacks-block-height,
                price: transfer-price,
                notes: notes
            }
        )
        
        ;; Update IP owner
        (map-set ip-registry
            { ip-id: ip-id }
            (merge ip-info { owner: new-owner })
        )
        
        ;; Update transfer count
        (map-set ip-transfer-count
            { ip-id: ip-id }
            { count: (+ transfer-count u1) }
        )
        
        (ok true)
    )
)

;; IP Status Management
(define-public (update-ip-status
    (ip-id uint)
    (new-status (string-ascii 20))
)
    (let
        (
            (ip-info (unwrap! (map-get? ip-registry { ip-id: ip-id }) err-not-found))
            (current-owner (unwrap! (nft-get-owner? intellectual-property ip-id) err-not-found))
        )
        (asserts! (is-eq tx-sender current-owner) err-not-owner)
        
        (map-set ip-registry
            { ip-id: ip-id }
            (merge ip-info { status: new-status })
        )
        
        (ok true)
    )
)

;; IP Verification
(define-public (verify-ip (ip-id uint))
    (let
        (
            (ip-info (unwrap! (map-get? ip-registry { ip-id: ip-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner)
                     (is-authorized-verifier tx-sender)) err-unauthorized)
        
        (map-set ip-registry
            { ip-id: ip-id }
            (merge ip-info { verified: true })
        )
        
        (ok true)
    )
)

(define-public (revoke-verification (ip-id uint))
    (let
        (
            (ip-info (unwrap! (map-get? ip-registry { ip-id: ip-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner)
                     (is-authorized-verifier tx-sender)) err-unauthorized)
        
        (map-set ip-registry
            { ip-id: ip-id }
            (merge ip-info { verified: false })
        )
        
        (ok true)
    )
)

;; Metadata Updates
(define-public (update-metadata-uri
    (ip-id uint)
    (new-uri (string-ascii 200))
)
    (let
        (
            (ip-info (unwrap! (map-get? ip-registry { ip-id: ip-id }) err-not-found))
            (current-owner (unwrap! (nft-get-owner? intellectual-property ip-id) err-not-found))
        )
        (asserts! (is-eq tx-sender current-owner) err-not-owner)
        
        (map-set ip-registry
            { ip-id: ip-id }
            (merge ip-info { metadata-uri: (some new-uri) })
        )
        
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-ip-info (ip-id uint))
    (map-get? ip-registry { ip-id: ip-id })
)

(define-read-only (get-ip-owner (ip-id uint))
    (nft-get-owner? intellectual-property ip-id)
)

(define-read-only (get-transfer-history (ip-id uint) (transfer-id uint))
    (map-get? ip-transfers { ip-id: ip-id, transfer-id: transfer-id })
)

(define-read-only (get-transfer-count (ip-id uint))
    (default-to u0 (get count (map-get? ip-transfer-count { ip-id: ip-id })))
)

(define-read-only (is-authorized-verifier (verifier principal))
    (default-to false (get authorized (map-get? authorized-verifiers { verifier: verifier })))
)

(define-read-only (get-verifier-info (verifier principal))
    (map-get? authorized-verifiers { verifier: verifier })
)

(define-read-only (get-creator-ips (creator principal) (ip-index uint))
    (map-get? creator-ips { creator: creator, ip-index: ip-index })
)

(define-read-only (get-creator-ip-count (creator principal))
    (default-to u0 (get count (map-get? creator-ip-count { creator: creator })))
)

(define-read-only (get-category-stats (category (string-ascii 20)))
    (default-to u0 (get count (map-get? ip-categories-stats { category: category })))
)

(define-read-only (get-total-registrations)
    (var-get total-registrations)
)

(define-read-only (get-current-ip-id)
    (var-get ip-id-nonce)
)

(define-read-only (get-contract-owner)
    contract-owner
)

;; Validation Functions
(define-read-only (is-valid-category (category (string-ascii 20)))
    (or (is-eq category "copyright")
        (is-eq category "patent")
        (is-eq category "trademark")
        (is-eq category "trade-secret"))
)

(define-read-only (is-ip-active (ip-id uint))
    (match (map-get? ip-registry { ip-id: ip-id })
        ip-info (is-eq (get status ip-info) "active")
        false
    )
)

(define-read-only (is-ip-verified (ip-id uint))
    (match (map-get? ip-registry { ip-id: ip-id })
        ip-info (get verified ip-info)
        false
    )
)

(define-read-only (is-ip-expired (ip-id uint))
    (match (map-get? ip-registry { ip-id: ip-id })
        ip-info (match (get expiry-date ip-info)
            expiry (>= stacks-block-height expiry)
            false)
        false
    )
)

(define-read-only (get-ip-age (ip-id uint))
    (match (map-get? ip-registry { ip-id: ip-id })
        ip-info (some (- stacks-block-height (get registered-at ip-info)))
        none
    )
)

;; title: ip-registry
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

