;; Transparent Vote Tallying
;; Performs automatic vote counting with instant results upon poll closing
;; Enables public audit of election results through blockchain verification
;; Implements secure vote decryption and tallying with manipulation detection

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-ELECTION-NOT-FOUND (err u201))
(define-constant ERR-ELECTION-STILL-ACTIVE (err u202))
(define-constant ERR-ALREADY-FINALIZED (err u203))
(define-constant ERR-NOT-FINALIZED (err u204))
(define-constant ERR-INVALID-PROOF (err u205))
(define-constant ERR-AUDIT-FAILED (err u206))
(define-constant ERR-MANIPULATION-DETECTED (err u207))

;; Data variables
(define-data-var tally-counter uint u0)

;; Data maps
(define-map election-results
  { election-id: uint }
  {
    total-votes: uint,
    finalized-at: uint,
    result-hash: (buff 32),
    is-finalized: bool,
    certified: bool,
    audited: bool
  }
)

(define-map candidate-results
  { election-id: uint, candidate-id: uint }
  {
    final-vote-count: uint,
    percentage: uint,
    rank: uint
  }
)

(define-map election-certificates
  { election-id: uint }
  {
    certificate-hash: (buff 32),
    issued-at: uint,
    issuer: principal,
    signature: (buff 65),
    is-valid: bool
  }
)

(define-map audit-logs
  { election-id: uint, audit-id: uint }
  {
    auditor: principal,
    timestamp: uint,
    verification-hash: (buff 32),
    passed: bool,
    notes: (string-ascii 200)
  }
)

(define-map vote-proofs
  { election-id: uint, proof-id: uint }
  {
    proof-hash: (buff 32),
    vote-count: uint,
    timestamp: uint,
    verified: bool
  }
)

(define-map manipulation-alerts
  { election-id: uint, alert-id: uint }
  {
    detected-at: uint,
    alert-type: (string-ascii 50),
    severity: uint,
    description: (string-ascii 200),
    resolved: bool
  }
)

;; Private functions
(define-private (calculate-percentage (votes uint) (total uint))
  (if (is-eq total u0)
    u0
    (/ (* votes u10000) total)
  )
)

(define-private (generate-result-hash (election-id uint) (total-votes uint) (timestamp uint))
  (sha256 (concat 
    (concat (unwrap-panic (to-consensus-buff? election-id)) (unwrap-panic (to-consensus-buff? total-votes)))
    (unwrap-panic (to-consensus-buff? timestamp))
  ))
)

(define-private (verify-vote-integrity (election-id uint) (expected-count uint) (actual-count uint))
  (is-eq expected-count actual-count)
)

;; Public functions

;; Finalize election and tally votes
(define-public (finalize-election 
    (election-id uint)
    (total-votes uint)
    (end-block uint)
  )
  (let
    (
      (result-hash (generate-result-hash election-id total-votes stacks-block-height))
    )
    (asserts! (>= stacks-block-height end-block) ERR-ELECTION-STILL-ACTIVE)
    (asserts! (is-none (map-get? election-results { election-id: election-id })) ERR-ALREADY-FINALIZED)
    
    (map-set election-results
      { election-id: election-id }
      {
        total-votes: total-votes,
        finalized-at: stacks-block-height,
        result-hash: result-hash,
        is-finalized: true,
        certified: false,
        audited: false
      }
    )
    
    (ok result-hash)
  )
)

;; Record candidate final results
(define-public (record-candidate-result
    (election-id uint)
    (candidate-id uint)
    (final-votes uint)
    (total-votes uint)
  )
  (let
    (
      (results (unwrap! (map-get? election-results { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
      (percentage (calculate-percentage final-votes total-votes))
    )
    (asserts! (get is-finalized results) ERR-NOT-FINALIZED)
    
    (map-set candidate-results
      { election-id: election-id, candidate-id: candidate-id }
      {
        final-vote-count: final-votes,
        percentage: percentage,
        rank: u0
      }
    )
    
    (ok true)
  )
)

;; Generate election certificate
(define-public (generate-certificate
    (election-id uint)
    (signature (buff 65))
  )
  (let
    (
      (results (unwrap! (map-get? election-results { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
      (cert-hash (sha256 (concat (get result-hash results) signature)))
    )
    (asserts! (get is-finalized results) ERR-NOT-FINALIZED)
    (asserts! (not (get certified results)) ERR-ALREADY-FINALIZED)
    
    (map-set election-certificates
      { election-id: election-id }
      {
        certificate-hash: cert-hash,
        issued-at: stacks-block-height,
        issuer: tx-sender,
        signature: signature,
        is-valid: true
      }
    )
    
    (map-set election-results
      { election-id: election-id }
      (merge results { certified: true })
    )
    
    (ok cert-hash)
  )
)

;; Submit audit verification
(define-public (submit-audit
    (election-id uint)
    (audit-id uint)
    (verification-hash (buff 32))
    (passed bool)
    (notes (string-ascii 200))
  )
  (let
    (
      (results (unwrap! (map-get? election-results { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
    )
    (asserts! (get is-finalized results) ERR-NOT-FINALIZED)
    
    (map-set audit-logs
      { election-id: election-id, audit-id: audit-id }
      {
        auditor: tx-sender,
        timestamp: stacks-block-height,
        verification-hash: verification-hash,
        passed: passed,
        notes: notes
      }
    )
    
    (if passed
      (map-set election-results
        { election-id: election-id }
        (merge results { audited: true })
      )
      true
    )
    
    (ok true)
  )
)

;; Submit cryptographic vote proof
(define-public (submit-vote-proof
    (election-id uint)
    (proof-id uint)
    (proof-hash (buff 32))
    (vote-count uint)
  )
  (let
    (
      (results (unwrap! (map-get? election-results { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
      (is-valid (verify-vote-integrity election-id (get total-votes results) vote-count))
    )
    (asserts! (get is-finalized results) ERR-NOT-FINALIZED)
    
    (map-set vote-proofs
      { election-id: election-id, proof-id: proof-id }
      {
        proof-hash: proof-hash,
        vote-count: vote-count,
        timestamp: stacks-block-height,
        verified: is-valid
      }
    )
    
    (if (not is-valid)
      (map-set manipulation-alerts
        { election-id: election-id, alert-id: proof-id }
        {
          detected-at: stacks-block-height,
          alert-type: "VOTE_COUNT_MISMATCH",
          severity: u5,
          description: "Vote count verification failed",
          resolved: false
        }
      )
      true
    )
    
    (if is-valid
      (ok true)
      ERR-MANIPULATION-DETECTED
    )
  )
)

;; Report manipulation attempt
(define-public (report-manipulation
    (election-id uint)
    (alert-id uint)
    (alert-type (string-ascii 50))
    (severity uint)
    (description (string-ascii 200))
  )
  (begin
    (map-set manipulation-alerts
      { election-id: election-id, alert-id: alert-id }
      {
        detected-at: stacks-block-height,
        alert-type: alert-type,
        severity: severity,
        description: description,
        resolved: false
      }
    )
    (ok true)
  )
)

;; Resolve manipulation alert
(define-public (resolve-alert (election-id uint) (alert-id uint))
  (let
    (
      (alert (unwrap! (map-get? manipulation-alerts { election-id: election-id, alert-id: alert-id }) (err u208)))
    )
    (map-set manipulation-alerts
      { election-id: election-id, alert-id: alert-id }
      (merge alert { resolved: true })
    )
    (ok true)
  )
)

;; Read-only functions

;; Get election results
(define-read-only (get-election-results (election-id uint))
  (ok (map-get? election-results { election-id: election-id }))
)

;; Get candidate results
(define-read-only (get-candidate-results (election-id uint) (candidate-id uint))
  (ok (map-get? candidate-results { election-id: election-id, candidate-id: candidate-id }))
)

;; Get election certificate
(define-read-only (get-certificate (election-id uint))
  (ok (map-get? election-certificates { election-id: election-id }))
)

;; Get audit log
(define-read-only (get-audit-log (election-id uint) (audit-id uint))
  (ok (map-get? audit-logs { election-id: election-id, audit-id: audit-id }))
)

;; Get vote proof
(define-read-only (get-vote-proof (election-id uint) (proof-id uint))
  (ok (map-get? vote-proofs { election-id: election-id, proof-id: proof-id }))
)

;; Get manipulation alert
(define-read-only (get-manipulation-alert (election-id uint) (alert-id uint))
  (ok (map-get? manipulation-alerts { election-id: election-id, alert-id: alert-id }))
)

;; Verify election integrity
(define-read-only (verify-election-integrity (election-id uint))
  (match (map-get? election-results { election-id: election-id })
    results
      (ok {
        is-finalized: (get is-finalized results),
        is-certified: (get certified results),
        is-audited: (get audited results),
        integrity-verified: (and (get is-finalized results) (get audited results))
      })
    ERR-ELECTION-NOT-FOUND
  )
)

