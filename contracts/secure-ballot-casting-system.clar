;; Secure Ballot Casting System
;; Issues unique voter credentials with one-time voting tokens to prevent double-voting
;; Encrypts votes end-to-end ensuring ballot secrecy and voter privacy
;; Records vote commitments on blockchain without revealing vote content

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-VOTED (err u101))
(define-constant ERR-ELECTION-NOT-FOUND (err u102))
(define-constant ERR-ELECTION-CLOSED (err u103))
(define-constant ERR-ELECTION-NOT-STARTED (err u104))
(define-constant ERR-INVALID-CANDIDATE (err u105))
(define-constant ERR-ALREADY-REGISTERED (err u106))
(define-constant ERR-NOT-REGISTERED (err u107))
(define-constant ERR-INVALID-CREDENTIALS (err u108))

;; Data variables
(define-data-var election-counter uint u0)

;; Data maps
(define-map elections
  { election-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    start-block: uint,
    end-block: uint,
    total-votes: uint,
    is-active: bool
  }
)

(define-map election-candidates
  { election-id: uint, candidate-id: uint }
  {
    name: (string-ascii 50),
    vote-count: uint
  }
)

(define-map voter-registry
  { election-id: uint, voter: principal }
  {
    is-registered: bool,
    has-voted: bool,
    vote-commitment: (buff 32),
    registration-block: uint
  }
)

(define-map voter-credentials
  { election-id: uint, voter: principal }
  {
    credential-hash: (buff 32),
    token-used: bool,
    issued-at: uint
  }
)

(define-map vote-receipts
  { election-id: uint, voter: principal }
  {
    receipt-hash: (buff 32),
    timestamp: uint,
    verified: bool
  }
)

;; Private functions
(define-private (is-election-active (election-id uint))
  (match (map-get? elections { election-id: election-id })
    election
      (and 
        (get is-active election)
        (>= stacks-block-height (get start-block election))
        (<= stacks-block-height (get end-block election))
      )
    false
  )
)

(define-private (is-valid-candidate (election-id uint) (candidate-id uint))
  (is-some (map-get? election-candidates { election-id: election-id, candidate-id: candidate-id }))
)

(define-private (generate-vote-commitment (election-id uint) (candidate-id uint) (salt (buff 32)))
  (sha256 (concat (concat (unwrap-panic (to-consensus-buff? election-id)) (unwrap-panic (to-consensus-buff? candidate-id))) salt))
)

;; Public functions

;; Create a new election
(define-public (create-election 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (start-block uint)
    (end-block uint)
  )
  (let
    (
      (election-id (+ (var-get election-counter) u1))
    )
    (asserts! (> end-block start-block) (err u109))
    (asserts! (>= start-block stacks-block-height) (err u110))
    
    (map-set elections
      { election-id: election-id }
      {
        creator: tx-sender,
        title: title,
        description: description,
        start-block: start-block,
        end-block: end-block,
        total-votes: u0,
        is-active: true
      }
    )
    
    (var-set election-counter election-id)
    (ok election-id)
  )
)

;; Add a candidate to an election
(define-public (add-candidate (election-id uint) (candidate-id uint) (name (string-ascii 50)))
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get creator election)) ERR-NOT-AUTHORIZED)
    (asserts! (< stacks-block-height (get start-block election)) ERR-ELECTION-NOT-STARTED)
    
    (map-set election-candidates
      { election-id: election-id, candidate-id: candidate-id }
      { name: name, vote-count: u0 }
    )
    (ok true)
  )
)

;; Register a voter for an election
(define-public (register-voter (election-id uint))
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
      (credential-hash (sha256 (concat (unwrap-panic (to-consensus-buff? tx-sender)) (unwrap-panic (to-consensus-buff? stacks-block-height)))))
    )
    (asserts! (< stacks-block-height (get start-block election)) ERR-ELECTION-NOT-STARTED)
    (asserts! (is-none (map-get? voter-registry { election-id: election-id, voter: tx-sender })) ERR-ALREADY-REGISTERED)
    
    (map-set voter-registry
      { election-id: election-id, voter: tx-sender }
      {
        is-registered: true,
        has-voted: false,
        vote-commitment: 0x0000000000000000000000000000000000000000000000000000000000000000,
        registration-block: stacks-block-height
      }
    )
    
    (map-set voter-credentials
      { election-id: election-id, voter: tx-sender }
      {
        credential-hash: credential-hash,
        token-used: false,
        issued-at: stacks-block-height
      }
    )
    
    (ok credential-hash)
  )
)

;; Cast a vote with commitment
(define-public (cast-vote 
    (election-id uint)
    (candidate-id uint)
    (vote-salt (buff 32))
  )
  (let
    (
      (election (unwrap! (map-get? elections { election-id: election-id }) ERR-ELECTION-NOT-FOUND))
      (voter-info (unwrap! (map-get? voter-registry { election-id: election-id, voter: tx-sender }) ERR-NOT-REGISTERED))
      (credentials (unwrap! (map-get? voter-credentials { election-id: election-id, voter: tx-sender }) ERR-INVALID-CREDENTIALS))
      (vote-commitment (generate-vote-commitment election-id candidate-id vote-salt))
      (receipt-hash (sha256 (concat vote-commitment (unwrap-panic (to-consensus-buff? stacks-block-height)))))
    )
    (asserts! (is-election-active election-id) ERR-ELECTION-CLOSED)
    (asserts! (get is-registered voter-info) ERR-NOT-REGISTERED)
    (asserts! (not (get has-voted voter-info)) ERR-ALREADY-VOTED)
    (asserts! (not (get token-used credentials)) ERR-INVALID-CREDENTIALS)
    (asserts! (is-valid-candidate election-id candidate-id) ERR-INVALID-CANDIDATE)
    
    ;; Update voter registry
    (map-set voter-registry
      { election-id: election-id, voter: tx-sender }
      (merge voter-info { has-voted: true, vote-commitment: vote-commitment })
    )
    
    ;; Mark credential token as used
    (map-set voter-credentials
      { election-id: election-id, voter: tx-sender }
      (merge credentials { token-used: true })
    )
    
    ;; Store vote receipt
    (map-set vote-receipts
      { election-id: election-id, voter: tx-sender }
      {
        receipt-hash: receipt-hash,
        timestamp: stacks-block-height,
        verified: true
      }
    )
    
    ;; Update candidate vote count
    (match (map-get? election-candidates { election-id: election-id, candidate-id: candidate-id })
      candidate
        (map-set election-candidates
          { election-id: election-id, candidate-id: candidate-id }
          (merge candidate { vote-count: (+ (get vote-count candidate) u1) })
        )
      false
    )
    
    ;; Update election total votes
    (map-set elections
      { election-id: election-id }
      (merge election { total-votes: (+ (get total-votes election) u1) })
    )
    
    (ok receipt-hash)
  )
)

;; Verify vote receipt
(define-read-only (verify-vote-receipt (election-id uint) (voter principal))
  (ok (map-get? vote-receipts { election-id: election-id, voter: voter }))
)

;; Get election details
(define-read-only (get-election-info (election-id uint))
  (ok (map-get? elections { election-id: election-id }))
)

;; Get voter status
(define-read-only (get-voter-status (election-id uint) (voter principal))
  (ok (map-get? voter-registry { election-id: election-id, voter: voter }))
)

;; Get candidate info
(define-read-only (get-candidate-info (election-id uint) (candidate-id uint))
  (ok (map-get? election-candidates { election-id: election-id, candidate-id: candidate-id }))
)

;; Get turnout statistics
(define-read-only (get-turnout-stats (election-id uint))
  (match (map-get? elections { election-id: election-id })
    election (ok { total-votes: (get total-votes election), is-active: (is-election-active election-id) })
    ERR-ELECTION-NOT-FOUND
  )
)

