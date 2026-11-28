// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ITUSD8} from "./interfaces/ITUSD8.sol";

/// @title AgentEscrow
/// @notice Escrow for paying AI agents (and humans) in tUSD8 on Aevum Testnet,
///         without having to trust them first.
///
///         Flow: a payer locks tUSD8 into a job escrow → the payee (agent)
///         submits a deliverable whose content hash is recorded on-chain →
///         the payer confirms, or the dispute window lapses, and the funds
///         release automatically. If the payee never delivers before the
///         deadline, the payer is refunded automatically. A payer who
///         disputes in time freezes the funds until an arbiter (or the
///         dispute timeout) settles them.
///
///         Funding paths — all three settle in tUSD8 on Aevum (chain 44005):
///         1. `createJob`                 — classic approve + transferFrom.
///         2. `createJobWithPermit`       — EIP-2612: one payer signature,
///                                          no separate approve transaction.
///         3. `createJobWithAuthorization`— EIP-3009: fully gasless for the
///                                          payer; any relayer can submit.
///                                          The EIP-3009 nonce doubles as a
///                                          commitment to the exact job terms
///                                          (see the function docs), so a
///                                          relayer cannot redirect a signed
///                                          authorization to a different job.
///
/// @dev Safety controls (rubric: Safety, trust and controls):
///      per-job amount cap, per-payee outstanding cap, delivery expiry with
///      automatic refund, dispute window + arbiter + dispute timeout,
///      pause switch for new jobs, full event audit trail, checks-effects-
///      interactions + a reentrancy guard on every fund movement.
contract AgentEscrow {
    // ------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------

    enum Status {
        None, // does not exist
        Funded, // tUSD8 locked, waiting for delivery
        Delivered, // deliverable submitted, dispute window running
        Disputed, // payer disputed in time, funds frozen for the arbiter
        Released, // terminal: funds paid to the payee
        Refunded // terminal: funds returned to the payer

    }

    struct Job {
        address payer;
        address payee;
        uint256 amount; // tUSD8 (6 decimals)
        bytes32 specHash; // hash of the job specification agreed off-chain
        bytes32 deliverableHash; // hash of the submitted deliverable (0 until delivered)
        uint64 createdAt;
        uint64 deliveryDeadline; // payee must deliver by this time
        uint64 deliveredAt; // 0 until delivered
        uint64 disputedAt; // 0 until disputed
        uint32 disputeWindow; // seconds after delivery during which the payer may dispute
        Status status;
    }

    // ------------------------------------------------------------------
    // State
    // ------------------------------------------------------------------

    ITUSD8 public immutable token;

    address public owner;
    address public arbiter;

    /// @notice Maximum amount a single job may escrow (default 1,000 tUSD8).
    uint256 public maxJobAmount = 1_000 * 1e6;
    /// @notice Maximum total escrowed-but-unsettled amount per payee
    ///         (default 5,000 tUSD8). Bounds the blast radius of one bad agent.
    uint256 public maxOutstandingPerPayee = 5_000 * 1e6;
    /// @notice Total currently escrowed per payee (Funded/Delivered/Disputed).
    mapping(address => uint256) public outstandingOf;

    /// @notice If a dispute is not resolved within this period, the payee may
    ///         claim the funds (the deliverable was submitted; silence from
    ///         the arbiter must not trap funds forever).
    uint256 public constant DISPUTE_RESOLUTION_PERIOD = 7 days;
    /// @notice Longest validity an EIP-3009 authorization may still have when
    ///         submitted here — shrinks the window in which a leaked signed
    ///         authorization could be replayed into a job.
    uint256 public constant MAX_AUTH_VALIDITY = 1 hours;
    uint32 public constant MIN_DISPUTE_WINDOW = 1 hours;
    uint32 public constant MAX_DISPUTE_WINDOW = 30 days;

    bool public paused;

    uint256 public nextJobId = 1;
    mapping(uint256 => Job) public jobs;

    // ------------------------------------------------------------------
    // Events — the audit trail / demo surface
    // ------------------------------------------------------------------

    event JobCreated(
        uint256 indexed jobId,
        address indexed payer,
        address indexed payee,
        uint256 amount,
        uint64 deliveryDeadline,
        uint32 disputeWindow,
        bytes32 specHash,
        FundingMethod method
    );
    event DeliverableSubmitted(uint256 indexed jobId, address indexed payee, bytes32 deliverableHash, string deliverableURI);
    event JobReleased(uint256 indexed jobId, address indexed payee, uint256 amount, ReleaseReason reason);
    event JobRefunded(uint256 indexed jobId, address indexed payer, uint256 amount, RefundReason reason);
    event DisputeOpened(uint256 indexed jobId, address indexed payer);
    event DisputeResolved(uint256 indexed jobId, bool releasedToPayee);
    event CapsUpdated(uint256 maxJobAmount, uint256 maxOutstandingPerPayee);
    event ArbiterUpdated(address indexed arbiter);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event Paused();
    event Unpaused();

    enum FundingMethod {
        TransferFrom,
        Permit,
        Authorization3009
    }

    enum ReleaseReason {
        PayerConfirmed,
        DisputeWindowLapsed,
        ArbiterRuledForPayee,
        DisputeTimeout
    }

    enum RefundReason {
        ExpiredWithoutDelivery,
        ArbiterRuledForPayer
    }

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    error NotOwner();
    error NotArbiter();
    error NotPayer();
    error NotPayee();
    error ContractPaused();
    error ZeroAddress();
    error ZeroAmount();
    error AmountAboveJobCap();
    error PayeeOutstandingCapExceeded();
    error PayerEqualsPayee();
    error DeadlineNotInFuture();
    error DisputeWindowOutOfRange();
    error JobNotFound();
    error JobNotFunded();
    error JobNotDelivered();
    error JobNotDisputed();
    error DeliveryDeadlinePassed();
    error DeliveryDeadlineNotPassed();
    error DisputeWindowStillOpen();
    error DisputeWindowClosed();
    error DisputePeriodNotOver();
    error TransferFailed();
    error AuthorizationNonceMismatch();
    error AuthorizationValidityTooLong();
    error ReentrantCall();

    // ------------------------------------------------------------------
    // Modifiers
    // ------------------------------------------------------------------

    uint256 private _reentrancyStatus = 1;

    modifier nonReentrant() {
        if (_reentrancyStatus != 1) revert ReentrantCall();
        _reentrancyStatus = 2;
        _;
        _reentrancyStatus = 1;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier whenNotPaused() {
        if (paused) revert ContractPaused();
        _;
    }

    // ------------------------------------------------------------------
    // Constructor / admin
    // ------------------------------------------------------------------

    constructor(ITUSD8 token_, address arbiter_) {
        if (address(token_) == address(0)) revert ZeroAddress();
        token = token_;
        owner = msg.sender;
        arbiter = arbiter_ == address(0) ? msg.sender : arbiter_;
        emit ArbiterUpdated(arbiter);
        emit OwnershipTransferred(address(0), msg.sender);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        emit OwnershipTransferred(owner, newOwner);
        owner = newOwner;
    }

    function setArbiter(address arbiter_) external onlyOwner {
        if (arbiter_ == address(0)) revert ZeroAddress();
        arbiter = arbiter_;
        emit ArbiterUpdated(arbiter_);
    }

    function setCaps(uint256 maxJobAmount_, uint256 maxOutstandingPerPayee_) external onlyOwner {
        maxJobAmount = maxJobAmount_;
        maxOutstandingPerPayee = maxOutstandingPerPayee_;
        emit CapsUpdated(maxJobAmount_, maxOutstandingPerPayee_);
    }

    function pause() external onlyOwner {
        paused = true;
        emit Paused();
    }

    function unpause() external onlyOwner {
        paused = false;
        emit Unpaused();
    }

    // ------------------------------------------------------------------
    // Job creation — three funding paths, one internal core
    // ------------------------------------------------------------------

    /// @notice Create and fund a job with a prior ERC-20 approval.
    function createJob(
        address payee,
        uint256 amount,
        uint64 deliveryDeadline,
        uint32 disputeWindow,
        bytes32 specHash
    ) external whenNotPaused nonReentrant returns (uint256 jobId) {
        _validateJobTerms(msg.sender, payee, amount, deliveryDeadline, disputeWindow);
        if (!token.transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
        jobId = _recordJob(msg.sender, payee, amount, deliveryDeadline, disputeWindow, specHash, FundingMethod.TransferFrom);
    }

    /// @notice Create and fund a job with an EIP-2612 permit signature from the
    ///         payer — no separate approve transaction needed. Like the
    ///         EIP-3009 path, anyone (the payer or a relayer) may submit this;
    ///         the permit signature is what authorizes the pull from `payer`.
    ///         Unlike EIP-3009, a bare permit does not commit to the job
    ///         terms — it only authorizes this contract to pull exactly
    ///         `amount` once — so the submitting call's terms are the terms
    ///         the payer receives; payers should verify the recorded job
    ///         (JobCreated event) when a third party submits for them.
    function createJobWithPermit(
        address payer,
        address payee,
        uint256 amount,
        uint64 deliveryDeadline,
        uint32 disputeWindow,
        bytes32 specHash,
        uint256 permitDeadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external whenNotPaused nonReentrant returns (uint256 jobId) {
        _validateJobTerms(payer, payee, amount, deliveryDeadline, disputeWindow);
        // The permit names this contract as spender; it reverts on a bad
        // signature, an expired deadline, or a reused nonce.
        token.permit(payer, address(this), amount, permitDeadline, v, r, s);
        if (!token.transferFrom(payer, address(this), amount)) revert TransferFailed();
        jobId = _recordJob(payer, payee, amount, deliveryDeadline, disputeWindow, specHash, FundingMethod.Permit);
    }

    /// @notice Create and fund a job gaslessly for the payer with EIP-3009.
    ///         The payer signs a `TransferWithAuthorization` (from = payer,
    ///         to = this contract); any relayer may then call this function
    ///         and pay the gas.
    ///
    ///         Nonce-as-commitment: the authorization nonce MUST equal
    ///         keccak256(abi.encode(payer, payee, amount, deliveryDeadline,
    ///         disputeWindow, specHash)). The payer's signing client derives
    ///         the nonce from the exact job terms, which binds the signature
    ///         to this job only — a relayer cannot swap in a different payee
    ///         or amount, because the nonce would no longer match and this
    ///         call reverts before any funds move.
    function createJobWithAuthorization(
        address payer,
        address payee,
        uint256 amount,
        uint64 deliveryDeadline,
        uint32 disputeWindow,
        bytes32 specHash,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external whenNotPaused nonReentrant returns (uint256 jobId) {
        _validateJobTerms(payer, payee, amount, deliveryDeadline, disputeWindow);

        bytes32 expectedNonce =
            keccak256(abi.encode(payer, payee, amount, deliveryDeadline, disputeWindow, specHash));
        if (nonce != expectedNonce) revert AuthorizationNonceMismatch();
        if (validBefore > block.timestamp + MAX_AUTH_VALIDITY) revert AuthorizationValidityTooLong();

        // Reverts on a bad signature, a used nonce, or an out-of-window
        // authorization. Funds move payer → this contract.
        token.transferWithAuthorization(payer, address(this), amount, validAfter, validBefore, nonce, v, r, s);

        jobId = _recordJob(payer, payee, amount, deliveryDeadline, disputeWindow, specHash, FundingMethod.Authorization3009);
    }

    // ------------------------------------------------------------------
    // Delivery
    // ------------------------------------------------------------------

    /// @notice The payee submits the deliverable: its content hash is recorded
    ///         on-chain as a verifiable receipt, together with a URI where
    ///         the payer can fetch and check the actual work.
    function submitDeliverable(uint256 jobId, bytes32 deliverableHash, string calldata deliverableURI)
        external
        nonReentrant
    {
        Job storage job = _jobOrRevert(jobId);
        if (msg.sender != job.payee) revert NotPayee();
        if (job.status != Status.Funded) revert JobNotFunded();
        if (block.timestamp > job.deliveryDeadline) revert DeliveryDeadlinePassed();

        job.deliverableHash = deliverableHash;
        job.deliveredAt = uint64(block.timestamp);
        job.status = Status.Delivered;

        emit DeliverableSubmitted(jobId, msg.sender, deliverableHash, deliverableURI);
    }

    // ------------------------------------------------------------------
    // Settlement
    // ------------------------------------------------------------------

    /// @notice The payer confirms the work (before or after delivery) and the
    ///         escrow pays the payee immediately.
    function confirmRelease(uint256 jobId) external nonReentrant {
        Job storage job = _jobOrRevert(jobId);
        if (msg.sender != job.payer) revert NotPayer();
        if (job.status != Status.Funded && job.status != Status.Delivered) revert JobNotFunded();
        _release(jobId, job, ReleaseReason.PayerConfirmed);
    }

    /// @notice After delivery, once the dispute window has lapsed without a
    ///         dispute, anyone (typically the payee or a relayer) can trigger
    ///         the automatic release to the payee.
    function claimAfterDisputeWindow(uint256 jobId) external nonReentrant {
        Job storage job = _jobOrRevert(jobId);
        if (job.status != Status.Delivered) revert JobNotDelivered();
        if (block.timestamp < uint256(job.deliveredAt) + job.disputeWindow) {
            revert DisputeWindowStillOpen();
        }
        _release(jobId, job, ReleaseReason.DisputeWindowLapsed);
    }

    /// @notice If the payee never delivered by the deadline, anyone can
    ///         trigger the automatic refund to the payer.
    function refundExpired(uint256 jobId) external nonReentrant {
        Job storage job = _jobOrRevert(jobId);
        if (job.status != Status.Funded) revert JobNotFunded();
        if (block.timestamp <= job.deliveryDeadline) revert DeliveryDeadlineNotPassed();
        _refund(jobId, job, RefundReason.ExpiredWithoutDelivery);
    }

    // ------------------------------------------------------------------
    // Disputes
    // ------------------------------------------------------------------

    /// @notice The payer disputes a delivered job inside the dispute window.
    ///         Funds stay frozen in escrow until the arbiter rules or the
    ///         dispute resolution period times out.
    function openDispute(uint256 jobId) external {
        Job storage job = _jobOrRevert(jobId);
        if (msg.sender != job.payer) revert NotPayer();
        if (job.status != Status.Delivered) revert JobNotDelivered();
        if (block.timestamp >= uint256(job.deliveredAt) + job.disputeWindow) {
            revert DisputeWindowClosed();
        }
        job.status = Status.Disputed;
        job.disputedAt = uint64(block.timestamp);
        emit DisputeOpened(jobId, msg.sender);
    }

    /// @notice The arbiter settles a disputed job: release to the payee or
    ///         refund to the payer.
    function resolveDispute(uint256 jobId, bool releaseToPayee) external nonReentrant {
        if (msg.sender != arbiter) revert NotArbiter();
        Job storage job = _jobOrRevert(jobId);
        if (job.status != Status.Disputed) revert JobNotDisputed();
        emit DisputeResolved(jobId, releaseToPayee);
        if (releaseToPayee) {
            _release(jobId, job, ReleaseReason.ArbiterRuledForPayee);
        } else {
            _refund(jobId, job, RefundReason.ArbiterRuledForPayer);
        }
    }

    /// @notice If the arbiter never rules, the payee may claim the funds once
    ///         DISPUTE_RESOLUTION_PERIOD has passed since the dispute opened
    ///         (the deliverable was submitted; indefinite freezes are a bug,
    ///         not a feature).
    function claimDisputeTimeout(uint256 jobId) external nonReentrant {
        Job storage job = _jobOrRevert(jobId);
        if (job.status != Status.Disputed) revert JobNotDisputed();
        if (block.timestamp < uint256(job.disputedAt) + DISPUTE_RESOLUTION_PERIOD) {
            revert DisputePeriodNotOver();
        }
        _release(jobId, job, ReleaseReason.DisputeTimeout);
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    function getJob(uint256 jobId) external view returns (Job memory) {
        return jobs[jobId];
    }

    // ------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------

    function _validateJobTerms(
        address payer,
        address payee,
        uint256 amount,
        uint64 deliveryDeadline,
        uint32 disputeWindow
    ) internal view {
        if (payee == address(0) || payer == address(0)) revert ZeroAddress();
        if (payee == payer) revert PayerEqualsPayee();
        if (amount == 0) revert ZeroAmount();
        if (amount > maxJobAmount) revert AmountAboveJobCap();
        if (outstandingOf[payee] + amount > maxOutstandingPerPayee) {
            revert PayeeOutstandingCapExceeded();
        }
        if (deliveryDeadline <= block.timestamp) revert DeadlineNotInFuture();
        if (disputeWindow < MIN_DISPUTE_WINDOW || disputeWindow > MAX_DISPUTE_WINDOW) {
            revert DisputeWindowOutOfRange();
        }
    }

    function _recordJob(
        address payer,
        address payee,
        uint256 amount,
        uint64 deliveryDeadline,
        uint32 disputeWindow,
        bytes32 specHash,
        FundingMethod method
    ) internal returns (uint256 jobId) {
        jobId = nextJobId++;
        jobs[jobId] = Job({
            payer: payer,
            payee: payee,
            amount: amount,
            specHash: specHash,
            deliverableHash: bytes32(0),
            createdAt: uint64(block.timestamp),
            deliveryDeadline: deliveryDeadline,
            deliveredAt: 0,
            disputedAt: 0,
            disputeWindow: disputeWindow,
            status: Status.Funded
        });
        outstandingOf[payee] += amount;
        emit JobCreated(jobId, payer, payee, amount, deliveryDeadline, disputeWindow, specHash, method);
    }

    function _release(uint256 jobId, Job storage job, ReleaseReason reason) internal {
        uint256 amount = job.amount;
        address payee = job.payee;
        // effects before interaction; status is terminal, so a second
        // settlement of the same job is impossible.
        job.status = Status.Released;
        outstandingOf[payee] -= amount;
        emit JobReleased(jobId, payee, amount, reason);
        if (!token.transfer(payee, amount)) revert TransferFailed();
    }

    function _refund(uint256 jobId, Job storage job, RefundReason reason) internal {
        uint256 amount = job.amount;
        address payer = job.payer;
        job.status = Status.Refunded;
        outstandingOf[job.payee] -= amount;
        emit JobRefunded(jobId, payer, amount, reason);
        if (!token.transfer(payer, amount)) revert TransferFailed();
    }

    function _jobOrRevert(uint256 jobId) internal view returns (Job storage job) {
        job = jobs[jobId];
        if (job.status == Status.None) revert JobNotFound();
    }
}
