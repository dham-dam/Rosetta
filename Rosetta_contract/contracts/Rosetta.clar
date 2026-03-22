;; title: Rosetta
;; version: 1.0.0
;; summary: Translation Rights and Multilingual Licensing
;; description: Manages source-work attribution, translator credits, and
;;              territory-specific distribution terms on the Stacks blockchain.

;; -------------------------------------------------------------
;; Constants
;; -------------------------------------------------------------

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED          (err u100))
(define-constant ERR-WORK-NOT-FOUND          (err u101))
(define-constant ERR-WORK-ALREADY-EXISTS     (err u102))
(define-constant ERR-LICENSE-NOT-FOUND       (err u103))
(define-constant ERR-LICENSE-ALREADY-EXISTS  (err u104))
(define-constant ERR-LICENSE-EXPIRED         (err u105))
(define-constant ERR-LICENSE-NOT-ACTIVE      (err u106))
(define-constant ERR-TERRITORY-NOT-FOUND     (err u107))
(define-constant ERR-TERRITORY-CONFLICT      (err u108))
(define-constant ERR-TRANSLATOR-NOT-FOUND    (err u109))
(define-constant ERR-INVALID-ROYALTY         (err u110))
(define-constant ERR-INVALID-LANGUAGE        (err u111))
(define-constant ERR-PAYMENT-FAILED          (err u112))
(define-constant ERR-WORK-SUSPENDED          (err u113))
(define-constant ERR-ALREADY-REGISTERED      (err u114))
(define-constant ERR-NOT-WORK-OWNER          (err u115))
(define-constant ERR-ZERO-AMOUNT             (err u116))
(define-constant ERR-DISPUTE-OPEN            (err u117))
(define-constant ERR-NO-DISPUTE              (err u118))

;; License status codes
(define-constant STATUS-PENDING   u0)
(define-constant STATUS-ACTIVE    u1)
(define-constant STATUS-EXPIRED   u2)
(define-constant STATUS-REVOKED   u3)
(define-constant STATUS-SUSPENDED u4)

;; Basis-point denominator: 10000 = 100%
(define-constant ROYALTY-DENOMINATOR u10000)

;; Maximum allowed royalty in basis points (100%)
(define-constant MAX-ROYALTY-BPS u10000)

;; Platform fee: 2.5% of every gross payment
(define-constant PLATFORM-FEE-BPS u250)

;; -------------------------------------------------------------
;; Data Variables
;; -------------------------------------------------------------

(define-data-var next-work-id       uint u1)
(define-data-var next-license-id    uint u1)
(define-data-var next-territory-id  uint u1)
(define-data-var next-translator-id uint u1)
(define-data-var platform-treasury  principal CONTRACT-OWNER)
(define-data-var total-works        uint u0)
(define-data-var total-licenses     uint u0)

;; -------------------------------------------------------------
;; Data Maps
;; -------------------------------------------------------------

;; Source works registered on-chain
(define-map works
  { work-id: uint }
  {
    title:              (string-ascii 200),
    original-language:  (string-ascii 10),
    author:             principal,
    rights-holder:      principal,
    registration-block: uint,
    is-active:          bool,
    metadata-uri:       (string-ascii 256),
    base-royalty-bps:   uint,         ;; default royalty rate in basis points
    total-translations: uint,
    total-revenue:      uint
  }
)

;; Count of registered works per rights-holder
(define-map rights-holder-work-count
  { rights-holder: principal }
  { count: uint }
)

;; Translator profiles
(define-map translators
  { translator-id: uint }
  {
    wallet:             principal,
    display-name:       (string-ascii 100),
    bio-uri:            (string-ascii 256),
    registration-block: uint,
    total-translations: uint,
    total-earned:       uint,
    is-verified:        bool
  }
)

;; Fast lookup: principal -> translator-id
(define-map translator-by-principal
  { wallet: principal }
  { translator-id: uint }
)

;; Territory definitions (ISO 3166-1 alpha-2 codes or custom region codes)
(define-map territories
  { territory-id: uint }
  {
    territory-code:     (string-ascii 10),
    territory-name:     (string-ascii 100),
    registered-by:      principal,
    registration-block: uint
  }
)

;; Fast lookup: territory-code -> territory-id
(define-map territory-by-code
  { territory-code: (string-ascii 10) }
  { territory-id: uint }
)

;; Translation licenses
;;
;; royalty-bps          - fraction of each gross payment entering the royalty pool
;; translator-share-bps - fraction of the royalty pool credited to the translator
;;
;; Example: royalty-bps=1000 (10%), translator-share-bps=3000 (30%)
;;   => translator earns 3% of gross, rights-holder earns 7% of gross
(define-map licenses
  { license-id: uint }
  {
    work-id:              uint,
    target-language:      (string-ascii 10),
    translator-id:        uint,
    licensee:             principal,    ;; publisher or distribution entity
    territory-id:         uint,
    status:               uint,
    granted-by:           principal,
    grant-block:          uint,
    expiry-block:         uint,         ;; 0 = perpetual
    license-fee:          uint,         ;; one-time upfront fee in micro-STX
    royalty-bps:          uint,
    translator-share-bps: uint,
    translation-uri:      (string-ascii 256),
    dispute-open:         bool,
    revenue-collected:    uint
  }
)

;; Uniqueness guard: one active license per work + language + territory
(define-map license-uniqueness
  { work-id: uint, target-language: (string-ascii 10), territory-id: uint }
  { license-id: uint }
)

;; Number of licenses granted per work
(define-map work-license-count
  { work-id: uint }
  { count: uint }
)

;; Immutable royalty payment records
(define-map royalty-payments
  { license-id: uint, payment-index: uint }
  {
    payer:               principal,
    amount-ustx:         uint,
    rights-holder-share: uint,
    translator-share:    uint,
    platform-share:      uint,
    block-height:        uint
  }
)

;; Running payment counter per license
(define-map license-payment-count
  { license-id: uint }
  { count: uint }
)

;; Accrued translator balances (pull-withdrawal pattern)
(define-map claimable-balance
  { recipient: principal }
  { amount-ustx: uint }
)

;; Dispute records
(define-map disputes
  { license-id: uint }
  {
    raised-by:    principal,
    reason:       (string-ascii 500),
    raised-block: uint,
    resolved:     bool,
    resolution:   (string-ascii 500)
  }
)

;; -------------------------------------------------------------
;; Private Helpers
;; -------------------------------------------------------------

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-work-rights-holder (work-id uint) (caller principal))
  (match (map-get? works { work-id: work-id })
    work (is-eq (get rights-holder work) caller)
    false
  )
)

(define-private (is-license-currently-active (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    lic (and
          (is-eq (get status lic) STATUS-ACTIVE)
          (or
            (is-eq (get expiry-block lic) u0)
            (< stacks-block-height (get expiry-block lic))
          )
        )
    false
  )
)

(define-private (accrue-balance (recipient principal) (amount uint))
  (let ((current (default-to { amount-ustx: u0 }
                   (map-get? claimable-balance { recipient: recipient }))))
    (map-set claimable-balance
      { recipient: recipient }
      { amount-ustx: (+ (get amount-ustx current) amount) }
    )
    true
  )
)

(define-private (compute-platform-fee (gross uint))
  (/ (* gross PLATFORM-FEE-BPS) ROYALTY-DENOMINATOR)
)

(define-private (compute-share (gross uint) (bps uint))
  (/ (* gross bps) ROYALTY-DENOMINATOR)
)

(define-private (increment-work-license-count (work-id uint))
  (let ((cur (default-to { count: u0 }
               (map-get? work-license-count { work-id: work-id }))))
    (map-set work-license-count { work-id: work-id }
      { count: (+ (get count cur) u1) })
  )
)

;; Returns the current index (for the new entry), then increments the counter
(define-private (next-payment-index (license-id uint))
  (let ((cur (default-to { count: u0 }
               (map-get? license-payment-count { license-id: license-id }))))
    (map-set license-payment-count { license-id: license-id }
      { count: (+ (get count cur) u1) })
    (get count cur)
  )
)

;; -------------------------------------------------------------
;; Translator Registration
;; -------------------------------------------------------------

;; Register the caller as a translator
(define-public (register-translator
    (display-name (string-ascii 100))
    (bio-uri      (string-ascii 256)))
  (let ((caller tx-sender))
    (asserts! (is-none (map-get? translator-by-principal { wallet: caller }))
              ERR-ALREADY-REGISTERED)
    (let ((tid (var-get next-translator-id)))
      (map-set translators
        { translator-id: tid }
        {
          wallet:             caller,
          display-name:       display-name,
          bio-uri:            bio-uri,
          registration-block: stacks-block-height,
          total-translations: u0,
          total-earned:       u0,
          is-verified:        false
        }
      )
      (map-set translator-by-principal
        { wallet: caller }
        { translator-id: tid }
      )
      (var-set next-translator-id (+ tid u1))
      (ok tid)
    )
  )
)

;; Contract owner can mark a translator as platform-verified
(define-public (verify-translator (translator-id uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (let ((t (unwrap! (map-get? translators { translator-id: translator-id })
                      ERR-TRANSLATOR-NOT-FOUND)))
      (map-set translators
        { translator-id: translator-id }
        (merge t { is-verified: true })
      )
      (ok true)
    )
  )
)

;; Translator updates their own display name and bio URI
(define-public (update-translator-profile
    (display-name (string-ascii 100))
    (bio-uri      (string-ascii 256)))
  (let ((tid-entry (unwrap! (map-get? translator-by-principal { wallet: tx-sender })
                            ERR-TRANSLATOR-NOT-FOUND))
        (tid (get translator-id tid-entry))
        (t   (unwrap! (map-get? translators { translator-id: tid })
                      ERR-TRANSLATOR-NOT-FOUND)))
    (map-set translators { translator-id: tid }
      (merge t { display-name: display-name, bio-uri: bio-uri })
    )
    (ok true)
  )
)

;; -------------------------------------------------------------
;; Territory Management
;; -------------------------------------------------------------

;; Register a new distribution territory (contract owner only)
(define-public (register-territory
    (territory-code (string-ascii 10))
    (territory-name (string-ascii 100)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? territory-by-code { territory-code: territory-code }))
              ERR-TERRITORY-CONFLICT)
    (let ((new-id (var-get next-territory-id)))
      (map-set territories
        { territory-id: new-id }
        {
          territory-code:     territory-code,
          territory-name:     territory-name,
          registered-by:      tx-sender,
          registration-block: stacks-block-height
        }
      )
      (map-set territory-by-code
        { territory-code: territory-code }
        { territory-id: new-id }
      )
      (var-set next-territory-id (+ new-id u1))
      (ok new-id)
    )
  )
)

;; -------------------------------------------------------------
;; Source Work Registration
;; -------------------------------------------------------------

;; Register a source work; caller becomes author and initial rights-holder
(define-public (register-work
    (title             (string-ascii 200))
    (original-language (string-ascii 10))
    (metadata-uri      (string-ascii 256))
    (base-royalty-bps  uint))
  (begin
    (asserts! (<= base-royalty-bps MAX-ROYALTY-BPS) ERR-INVALID-ROYALTY)
    (let ((wid    (var-get next-work-id))
          (caller tx-sender))
      (map-set works
        { work-id: wid }
        {
          title:              title,
          original-language:  original-language,
          author:             caller,
          rights-holder:      caller,
          registration-block: stacks-block-height,
          is-active:          true,
          metadata-uri:       metadata-uri,
          base-royalty-bps:   base-royalty-bps,
          total-translations: u0,
          total-revenue:      u0
        }
      )
      (let ((cur (default-to { count: u0 }
                   (map-get? rights-holder-work-count { rights-holder: caller }))))
        (map-set rights-holder-work-count
          { rights-holder: caller }
          { count: (+ (get count cur) u1) }
        )
      )
      (var-set next-work-id (+ wid u1))
      (var-set total-works  (+ (var-get total-works) u1))
      (ok wid)
    )
  )
)

;; Transfer rights ownership to a new principal (rights-holder only)
(define-public (transfer-rights
    (work-id    uint)
    (new-holder principal))
  (let ((work (unwrap! (map-get? works { work-id: work-id }) ERR-WORK-NOT-FOUND)))
    (asserts! (is-eq (get rights-holder work) tx-sender) ERR-NOT-WORK-OWNER)
    (asserts! (get is-active work) ERR-WORK-SUSPENDED)
    (map-set works { work-id: work-id }
      (merge work { rights-holder: new-holder })
    )
    (ok true)
  )
)

;; Update the off-chain metadata URI (rights-holder only)
(define-public (update-work-metadata
    (work-id      uint)
    (metadata-uri (string-ascii 256)))
  (let ((work (unwrap! (map-get? works { work-id: work-id }) ERR-WORK-NOT-FOUND)))
    (asserts! (is-eq (get rights-holder work) tx-sender) ERR-NOT-WORK-OWNER)
    (map-set works { work-id: work-id }
      (merge work { metadata-uri: metadata-uri })
    )
    (ok true)
  )
)

;; Suspend or reactivate a work (rights-holder only)
(define-public (set-work-active
    (work-id   uint)
    (is-active bool))
  (let ((work (unwrap! (map-get? works { work-id: work-id }) ERR-WORK-NOT-FOUND)))
    (asserts! (is-eq (get rights-holder work) tx-sender) ERR-NOT-WORK-OWNER)
    (map-set works { work-id: work-id }
      (merge work { is-active: is-active })
    )
    (ok true)
  )
)

;; Update the default royalty rate for future licenses (rights-holder only)
(define-public (update-base-royalty
    (work-id          uint)
    (base-royalty-bps uint))
  (begin
    (asserts! (<= base-royalty-bps MAX-ROYALTY-BPS) ERR-INVALID-ROYALTY)
    (let ((work (unwrap! (map-get? works { work-id: work-id }) ERR-WORK-NOT-FOUND)))
      (asserts! (is-eq (get rights-holder work) tx-sender) ERR-NOT-WORK-OWNER)
      (map-set works { work-id: work-id }
        (merge work { base-royalty-bps: base-royalty-bps })
      )
      (ok true)
    )
  )
)

;; -------------------------------------------------------------
;; Translation License Management
;; -------------------------------------------------------------

;; Grant a translation license for a specific language and territory.
;; Only the work's rights-holder may call this function.
;;
;; Parameters:
;;   work-id              - ID of the source work
;;   target-language      - BCP-47 / ISO 639-1 language code (e.g. "es", "zh-TW")
;;   translator-id        - registered translator credited for this translation
;;   licensee             - principal (publisher) receiving distribution rights
;;   territory-id         - ID of the licensed distribution territory
;;   expiry-block         - block height at which license expires (0 = perpetual)
;;   license-fee-ustx     - one-time upfront fee in micro-STX (0 = free)
;;   royalty-bps          - ongoing royalty rate in basis points
;;   translator-share-bps - translator's share of the royalty pool (basis points)
;;   translation-uri      - URI pointing to the translated artifact or manifest
(define-public (grant-license
    (work-id              uint)
    (target-language      (string-ascii 10))
    (translator-id        uint)
    (licensee             principal)
    (territory-id         uint)
    (expiry-block         uint)
    (license-fee-ustx     uint)
    (royalty-bps          uint)
    (translator-share-bps uint)
    (translation-uri      (string-ascii 256)))
  (begin
    (asserts! (<= royalty-bps MAX-ROYALTY-BPS)              ERR-INVALID-ROYALTY)
    (asserts! (<= translator-share-bps ROYALTY-DENOMINATOR) ERR-INVALID-ROYALTY)
    (let ((work (unwrap! (map-get? works { work-id: work-id }) ERR-WORK-NOT-FOUND)))
      (asserts! (is-eq (get rights-holder work) tx-sender)  ERR-NOT-WORK-OWNER)
      (asserts! (get is-active work)                         ERR-WORK-SUSPENDED)
      (asserts! (is-some (map-get? territories { territory-id: territory-id }))
                ERR-TERRITORY-NOT-FOUND)
      (asserts! (is-some (map-get? translators  { translator-id: translator-id }))
                ERR-TRANSLATOR-NOT-FOUND)
      ;; One exclusive license per work + language + territory
      (asserts! (is-none (map-get? license-uniqueness
                           { work-id:         work-id,
                             target-language: target-language,
                             territory-id:    territory-id }))
                ERR-LICENSE-ALREADY-EXISTS)
      (let ((lid (var-get next-license-id)))
        (map-set licenses
          { license-id: lid }
          {
            work-id:              work-id,
            target-language:      target-language,
            translator-id:        translator-id,
            licensee:             licensee,
            territory-id:         territory-id,
            status:               STATUS-ACTIVE,
            granted-by:           tx-sender,
            grant-block:          stacks-block-height,
            expiry-block:         expiry-block,
            license-fee:          license-fee-ustx,
            royalty-bps:          royalty-bps,
            translator-share-bps: translator-share-bps,
            translation-uri:      translation-uri,
            dispute-open:         false,
            revenue-collected:    u0
          }
        )
        (map-set license-uniqueness
          { work-id:         work-id,
            target-language: target-language,
            territory-id:    territory-id }
          { license-id: lid }
        )
        (increment-work-license-count work-id)
        ;; Increment translation counters
        (map-set works { work-id: work-id }
          (merge work
            { total-translations: (+ (get total-translations work) u1) })
        )
        (let ((trans (unwrap! (map-get? translators { translator-id: translator-id })
                              ERR-TRANSLATOR-NOT-FOUND)))
          (map-set translators { translator-id: translator-id }
            (merge trans
              { total-translations: (+ (get total-translations trans) u1) })
          )
        )
        (var-set next-license-id (+ lid u1))
        (var-set total-licenses  (+ (var-get total-licenses) u1))
        (ok lid)
      )
    )
  )
)

;; Pay the one-time license fee stipulated in a granted license.
;; Must be called by the licensee. Platform fee deducted at source.
(define-public (pay-license-fee (license-id uint))
  (let ((lic (unwrap! (map-get? licenses { license-id: license-id })
                      ERR-LICENSE-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get licensee lic)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status lic) STATUS-ACTIVE) ERR-LICENSE-NOT-ACTIVE)
    (asserts! (not (get dispute-open lic)) ERR-DISPUTE-OPEN)
    (let ((fee (get license-fee lic)))
      (asserts! (> fee u0) ERR-ZERO-AMOUNT)
      (let ((work         (unwrap! (map-get? works { work-id: (get work-id lic) })
                                   ERR-WORK-NOT-FOUND))
            (platform-cut (compute-platform-fee fee))
            (net-fee      (- fee platform-cut)))
        (try! (stx-transfer? net-fee tx-sender (get rights-holder work)))
        (try! (stx-transfer? platform-cut tx-sender (var-get platform-treasury)))
        (map-set works { work-id: (get work-id lic) }
          (merge work { total-revenue: (+ (get total-revenue work) fee) })
        )
        (map-set licenses { license-id: license-id }
          (merge lic { revenue-collected: (+ (get revenue-collected lic) fee) })
        )
        (ok net-fee)
      )
    )
  )
)

;; Submit an ongoing royalty payment for a licensed translation.
;;
;; Flow:
;;   1. Caller sends gross-amount micro-STX to the contract.
;;   2. Platform fee (2.5%) is forwarded to treasury.
;;   3. Royalty pool (royalty-bps % of gross) is split:
;;        a. Translator share -> accrued for later pull-withdrawal.
;;        b. Rights-holder share -> pushed immediately.
;;   4. Remainder (gross minus royalty pool minus platform fee) is
;;      returned to the caller (represents the publisher's net revenue).
(define-public (submit-royalty-payment
    (license-id   uint)
    (gross-amount uint))
  (begin
    (asserts! (> gross-amount u0) ERR-ZERO-AMOUNT)
    (let ((lic (unwrap! (map-get? licenses { license-id: license-id })
                        ERR-LICENSE-NOT-FOUND)))
      (asserts! (is-eq (get status lic) STATUS-ACTIVE)  ERR-LICENSE-NOT-ACTIVE)
      (asserts! (not (get dispute-open lic))             ERR-DISPUTE-OPEN)
      (asserts!
        (or
          (is-eq (get expiry-block lic) u0)
          (< stacks-block-height (get expiry-block lic))
        )
        ERR-LICENSE-EXPIRED
      )
      (let ((work  (unwrap! (map-get? works { work-id: (get work-id lic) })
                            ERR-WORK-NOT-FOUND))
            (trans (unwrap! (map-get? translators
                              { translator-id: (get translator-id lic) })
                            ERR-TRANSLATOR-NOT-FOUND))
            (royalty-pool   (compute-share gross-amount (get royalty-bps lic)))
            (platform-cut   (compute-platform-fee gross-amount))
            (translator-cut (compute-share royalty-pool (get translator-share-bps lic)))
            (rh-cut         (- royalty-pool translator-cut))
            (remainder      (- gross-amount (+ royalty-pool platform-cut))))
        ;; Pull full gross from caller into contract escrow
        (try! (stx-transfer? gross-amount tx-sender (as-contract tx-sender)))
        ;; Push platform fee to treasury
        (try! (as-contract
          (stx-transfer? platform-cut tx-sender (var-get platform-treasury))))
        ;; Push rights-holder share immediately
        (try! (as-contract
          (stx-transfer? rh-cut tx-sender (get rights-holder work))))
        ;; Accrue translator share for pull-withdrawal
        (accrue-balance (get wallet trans) translator-cut)
        ;; Return remainder to caller (their net revenue after royalties)
        (if (> remainder u0)
          (try! (as-contract (stx-transfer? remainder tx-sender tx-sender)))
          true
        )
        ;; Record immutable payment entry
        (let ((pay-idx (next-payment-index license-id)))
          (map-set royalty-payments
            { license-id: license-id, payment-index: pay-idx }
            {
              payer:               tx-sender,
              amount-ustx:         gross-amount,
              rights-holder-share: rh-cut,
              translator-share:    translator-cut,
              platform-share:      platform-cut,
              block-height:        stacks-block-height
            }
          )
        )
        ;; Update aggregate revenue tallies
        (map-set works { work-id: (get work-id lic) }
          (merge work
            { total-revenue: (+ (get total-revenue work) gross-amount) })
        )
        (map-set licenses { license-id: license-id }
          (merge lic
            { revenue-collected: (+ (get revenue-collected lic) gross-amount) })
        )
        (map-set translators { translator-id: (get translator-id lic) }
          (merge trans
            { total-earned: (+ (get total-earned trans) translator-cut) })
        )
        (ok {
          royalty-pool:   royalty-pool,
          rh-cut:         rh-cut,
          translator-cut: translator-cut,
          platform-cut:   platform-cut,
          remainder:      remainder
        })
      )
    )
  )
)

;; Translator withdraws their accrued royalty balance (pull pattern)
(define-public (claim-translator-balance)
  (let ((entry  (unwrap! (map-get? claimable-balance { recipient: tx-sender })
                         ERR-ZERO-AMOUNT))
        (amount (get amount-ustx entry)))
    (asserts! (> amount u0) ERR-ZERO-AMOUNT)
    (map-set claimable-balance { recipient: tx-sender } { amount-ustx: u0 })
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
    (ok amount)
  )
)

;; Revoke a license permanently (rights-holder only)
(define-public (revoke-license (license-id uint))
  (let ((lic (unwrap! (map-get? licenses { license-id: license-id })
                      ERR-LICENSE-NOT-FOUND)))
    (asserts! (is-work-rights-holder (get work-id lic) tx-sender)
              ERR-NOT-WORK-OWNER)
    (asserts! (not (is-eq (get status lic) STATUS-REVOKED))
              ERR-LICENSE-NOT-ACTIVE)
    (map-set licenses { license-id: license-id }
      (merge lic { status: STATUS-REVOKED })
    )
    (ok true)
  )
)

;; Suspend a license for compliance reasons (contract owner only)
(define-public (suspend-license (license-id uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (let ((lic (unwrap! (map-get? licenses { license-id: license-id })
                        ERR-LICENSE-NOT-FOUND)))
      (map-set licenses { license-id: license-id }
        (merge lic { status: STATUS-SUSPENDED })
      )
      (ok true)
    )
  )
)

;; Reactivate a suspended license (contract owner only)
(define-public (reactivate-license (license-id uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (let ((lic (unwrap! (map-get? licenses { license-id: license-id })
                        ERR-LICENSE-NOT-FOUND)))
      (asserts! (is-eq (get status lic) STATUS-SUSPENDED) ERR-LICENSE-NOT-ACTIVE)
      (map-set licenses { license-id: license-id }
        (merge lic { status: STATUS-ACTIVE })
      )
      (ok true)
    )
  )
)

;; Extend a license expiry (rights-holder only)
;; Pass new-expiry=0 to make the license perpetual
(define-public (renew-license
    (license-id uint)
    (new-expiry uint))
  (let ((lic (unwrap! (map-get? licenses { license-id: license-id })
                      ERR-LICENSE-NOT-FOUND)))
    (asserts! (is-work-rights-holder (get work-id lic) tx-sender)
              ERR-NOT-WORK-OWNER)
    (asserts! (is-eq (get status lic) STATUS-ACTIVE) ERR-LICENSE-NOT-ACTIVE)
    (asserts!
      (or (is-eq new-expiry u0) (> new-expiry stacks-block-height))
      ERR-LICENSE-EXPIRED
    )
    (map-set licenses { license-id: license-id }
      (merge lic { expiry-block: new-expiry })
    )
    (ok true)
  )
)

;; Update the translation artifact URI (rights-holder or the credited translator)
(define-public (update-translation-uri
    (license-id      uint)
    (translation-uri (string-ascii 256)))
  (let ((lic         (unwrap! (map-get? licenses { license-id: license-id })
                              ERR-LICENSE-NOT-FOUND))
        (trans-entry (map-get? translator-by-principal { wallet: tx-sender })))
    (asserts!
      (or
        (is-work-rights-holder (get work-id lic) tx-sender)
        (match trans-entry
          te (is-eq (get translator-id te) (get translator-id lic))
          false
        )
      )
      ERR-NOT-AUTHORIZED
    )
    (map-set licenses { license-id: license-id }
      (merge lic { translation-uri: translation-uri })
    )
    (ok true)
  )
)

;; -------------------------------------------------------------
;; Dispute Management
;; -------------------------------------------------------------

;; Raise a dispute on an active license.
;; Either the licensee or the rights-holder may initiate a dispute.
;; Royalty payments are blocked while a dispute is open.
(define-public (raise-dispute
    (license-id uint)
    (reason     (string-ascii 500)))
  (let ((lic  (unwrap! (map-get? licenses { license-id: license-id })
                       ERR-LICENSE-NOT-FOUND))
        (work (unwrap! (map-get? works { work-id: (get work-id lic) })
                       ERR-WORK-NOT-FOUND)))
    (asserts! (not (get dispute-open lic)) ERR-DISPUTE-OPEN)
    (asserts!
      (or
        (is-eq tx-sender (get licensee lic))
        (is-eq tx-sender (get rights-holder work))
      )
      ERR-NOT-AUTHORIZED
    )
    (map-set disputes
      { license-id: license-id }
      {
        raised-by:    tx-sender,
        reason:       reason,
        raised-block: stacks-block-height,
        resolved:     false,
        resolution:   ""
      }
    )
    (map-set licenses { license-id: license-id }
      (merge lic { dispute-open: true })
    )
    (ok true)
  )
)

;; Resolve a dispute (contract owner acts as arbitrator).
;; Set revoke=true to also revoke the license as part of the resolution.
(define-public (resolve-dispute
    (license-id uint)
    (resolution (string-ascii 500))
    (revoke     bool))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (let ((lic     (unwrap! (map-get? licenses { license-id: license-id })
                            ERR-LICENSE-NOT-FOUND))
          (dispute (unwrap! (map-get? disputes { license-id: license-id })
                            ERR-NO-DISPUTE)))
      (asserts! (get dispute-open lic) ERR-NO-DISPUTE)
      (map-set disputes { license-id: license-id }
        (merge dispute { resolved: true, resolution: resolution })
      )
      (map-set licenses { license-id: license-id }
        (merge lic {
          dispute-open: false,
          status: (if revoke STATUS-REVOKED STATUS-ACTIVE)
        })
      )
      (ok true)
    )
  )
)

;; -------------------------------------------------------------
;; Administrative
;; -------------------------------------------------------------

;; Update the platform treasury address (contract owner only)
(define-public (set-platform-treasury (new-treasury principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (var-set platform-treasury new-treasury)
    (ok true)
  )
)

;; -------------------------------------------------------------
;; Read-only Functions
;; -------------------------------------------------------------

(define-read-only (get-work (work-id uint))
  (map-get? works { work-id: work-id })
)

(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

(define-read-only (get-translator (translator-id uint))
  (map-get? translators { translator-id: translator-id })
)

(define-read-only (get-translator-by-principal (wallet principal))
  (match (map-get? translator-by-principal { wallet: wallet })
    te (map-get? translators { translator-id: (get translator-id te) })
    none
  )
)

(define-read-only (get-territory (territory-id uint))
  (map-get? territories { territory-id: territory-id })
)

(define-read-only (get-territory-by-code (territory-code (string-ascii 10)))
  (match (map-get? territory-by-code { territory-code: territory-code })
    tc (map-get? territories { territory-id: (get territory-id tc) })
    none
  )
)

;; Look up the license (if any) for a specific work + language + territory combination
(define-read-only (get-license-for-work-language-territory
    (work-id         uint)
    (target-language (string-ascii 10))
    (territory-id    uint))
  (match (map-get? license-uniqueness
           { work-id:         work-id,
             target-language: target-language,
             territory-id:    territory-id })
    lu (map-get? licenses { license-id: (get license-id lu) })
    none
  )
)

(define-read-only (get-claimable-balance (recipient principal))
  (default-to { amount-ustx: u0 }
    (map-get? claimable-balance { recipient: recipient }))
)

(define-read-only (get-dispute (license-id uint))
  (map-get? disputes { license-id: license-id })
)

(define-read-only (get-royalty-payment (license-id uint) (payment-index uint))
  (map-get? royalty-payments
    { license-id: license-id, payment-index: payment-index })
)

(define-read-only (get-license-payment-count (license-id uint))
  (default-to { count: u0 }
    (map-get? license-payment-count { license-id: license-id }))
)

(define-read-only (get-work-license-count (work-id uint))
  (default-to { count: u0 }
    (map-get? work-license-count { work-id: work-id }))
)

(define-read-only (get-rights-holder-work-count (rights-holder principal))
  (default-to { count: u0 }
    (map-get? rights-holder-work-count { rights-holder: rights-holder }))
)

;; Returns true if the license exists, is ACTIVE, and has not expired
(define-read-only (check-license-active (license-id uint))
  (is-license-currently-active license-id)
)

(define-read-only (get-platform-treasury)
  (var-get platform-treasury)
)

(define-read-only (get-total-works)
  (var-get total-works)
)

(define-read-only (get-total-licenses)
  (var-get total-licenses)
)

(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

;; Estimate how a gross payment would be split for a given license.
;; Useful for front-end previews before submitting a real payment.
(define-read-only (estimate-royalty-split
    (license-id   uint)
    (gross-amount uint))
  (match (map-get? licenses { license-id: license-id })
    lic
    (let ((royalty-pool   (compute-share gross-amount (get royalty-bps lic)))
          (platform-cut   (compute-platform-fee gross-amount))
          (translator-cut (compute-share royalty-pool (get translator-share-bps lic)))
          (rh-cut         (- royalty-pool translator-cut)))
      (some {
        gross:          gross-amount,
        royalty-pool:   royalty-pool,
        rights-holder:  rh-cut,
        translator:     translator-cut,
        platform:       platform-cut,
        remainder:      (- gross-amount (+ royalty-pool platform-cut))
      })
    )
    none
  )
)
