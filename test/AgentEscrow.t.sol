// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {AgentEscrow} from "../src/AgentEscrow.sol";
import {ITUSD8} from "../src/interfaces/ITUSD8.sol";
import {MockTUSD8} from "../src/mocks/MockTUSD8.sol";

contract AgentEscrowTest is Test {
    MockTUSD8 internal token;
    AgentEscrow internal escrow;

    address internal payer;
    uint256 internal payerKey;
    address internal payer2;
    uint256 internal payer2Key;
    address internal payee = makeAddr("payee");
    address internal payee2 = makeAddr("payee2");
    address internal relayer = makeAddr("relayer");
    address internal arbiter = makeAddr("arbiter");
    address internal stranger = makeAddr("stranger");

    uint256 internal constant AMOUNT = 250 * 1e6; // 250 tUSD8
    uint32 internal constant WINDOW = 2 days;
    bytes32 internal constant SPEC = keccak256("write a market report");
    bytes32 internal constant DELIVERABLE = keccak256("the report contents");

    function setUp() public {
        vm.warp(1_700_000_000);
        (payer, payerKey) = makeAddrAndKey("payer");
        (payer2, payer2Key) = makeAddrAndKey("payer2");

        token = new MockTUSD8();
        escrow = new AgentEscrow(ITUSD8(address(token)), arbiter);

        token.mint(payer, 10_000 * 1e6);
        token.mint(payer2, 10_000 * 1e6);

        vm.prank(payer);
        token.approve(address(escrow), type(uint256).max);
        // payer2 deliberately has NO approval — used for the permit tests.
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    function _deadline() internal view returns (uint64) {
        return uint64(block.timestamp + 3 days);
    }

    function _createJob(uint256 amount) internal returns (uint256 jobId) {
        vm.prank(payer);
        jobId = escrow.createJob(payee, amount, _deadline(), WINDOW, SPEC);
    }

    function _signPermit(address owner_, uint256 key, uint256 value, uint256 deadline)
        internal
        view
        returns (uint8 v, bytes32 r, bytes32 s)
    {
        bytes32 structHash = keccak256(
            abi.encode(token.PERMIT_TYPEHASH(), owner_, address(escrow), value, token.nonces(owner_), deadline)
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (v, r, s) = vm.sign(key, digest);
    }

    function _commitmentNonce(address payer_, uint256 amount, uint64 deadline)
        internal
        view
        returns (bytes32)
    {
        return keccak256(abi.encode(payer_, payee, amount, deadline, WINDOW, SPEC));
    }

    function _signAuthorization(
        uint256 key,
        address from,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce
    ) internal view returns (uint8 v, bytes32 r, bytes32 s) {
        bytes32 structHash = keccak256(
            abi.encode(
                token.TRANSFER_WITH_AUTHORIZATION_TYPEHASH(),
                from,
                address(escrow),
                value,
                validAfter,
                validBefore,
                nonce
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (v, r, s) = vm.sign(key, digest);
    }

    function _createJobWithAuthorization(uint256 amount)
        internal
        returns (uint256 jobId, bytes32 nonce, uint256 validBefore)
    {
        uint64 deadline = _deadline();
        nonce = _commitmentNonce(payer, amount, deadline);
        validBefore = block.timestamp + 30 minutes;
        (uint8 v, bytes32 r, bytes32 s) =
            _signAuthorization(payerKey, payer, amount, 0, validBefore, nonce);
        vm.prank(relayer);
        jobId = escrow.createJobWithAuthorization(
            payer, payee, amount, deadline, WINDOW, SPEC, 0, validBefore, nonce, v, r, s
        );
    }

    // ------------------------------------------------------------------
    // Creation — transferFrom path
    // ------------------------------------------------------------------

    function test_CreateJob_TransferFrom() public {
        uint256 payerBefore = token.balanceOf(payer);
        uint256 jobId = _createJob(AMOUNT);

        assertEq(jobId, 1);
        assertEq(token.balanceOf(payer), payerBefore - AMOUNT);
        assertEq(token.balanceOf(address(escrow)), AMOUNT);
        assertEq(escrow.outstandingOf(payee), AMOUNT);

        AgentEscrow.Job memory job = escrow.getJob(jobId);
        assertEq(job.payer, payer);
        assertEq(job.payee, payee);
        assertEq(job.amount, AMOUNT);
        assertEq(job.specHash, SPEC);
        assertEq(uint8(job.status), uint8(AgentEscrow.Status.Funded));
        assertEq(job.deliveryDeadline, _deadline());
        assertEq(job.disputeWindow, WINDOW);
    }

    function test_CreateJob_EmitsEvent() public {
        vm.expectEmit(true, true, true, true);
        emit AgentEscrow.JobCreated(
            1, payer, payee, AMOUNT, _deadline(), WINDOW, SPEC, AgentEscrow.FundingMethod.TransferFrom
        );
        _createJob(AMOUNT);
    }

    // ------------------------------------------------------------------
    // Creation — permit path
    // ------------------------------------------------------------------

    function test_CreateJobWithPermit_NoPriorApproval() public {
        uint256 permitDeadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _signPermit(payer2, payer2Key, AMOUNT, permitDeadline);

        vm.prank(relayer);
        uint256 jobId = escrow.createJobWithPermit(
            payer2, payee, AMOUNT, _deadline(), WINDOW, SPEC, permitDeadline, v, r, s
        );

        AgentEscrow.Job memory job = escrow.getJob(jobId);
        assertEq(job.payer, payer2);
        assertEq(token.balanceOf(address(escrow)), AMOUNT);
        assertEq(token.balanceOf(payer2), 10_000 * 1e6 - AMOUNT);
    }

    function test_CreateJobWithPermit_BadSignatureReverts() public {
        uint256 permitDeadline = block.timestamp + 1 hours;
        // Signed by payer's key but claims payer2 as owner.
        (uint8 v, bytes32 r, bytes32 s) = _signPermit(payer2, payerKey, AMOUNT, permitDeadline);

        vm.prank(payer2);
        vm.expectRevert();
        escrow.createJobWithPermit(payer2, payee, AMOUNT, _deadline(), WINDOW, SPEC, permitDeadline, v, r, s);
    }

    function test_CreateJobWithPermit_ExpiredReverts() public {
        uint256 permitDeadline = block.timestamp - 1;
        (uint8 v, bytes32 r, bytes32 s) = _signPermit(payer2, payer2Key, AMOUNT, permitDeadline);

        vm.prank(payer2);
        vm.expectRevert();
        escrow.createJobWithPermit(payer2, payee, AMOUNT, _deadline(), WINDOW, SPEC, permitDeadline, v, r, s);
    }

    // ------------------------------------------------------------------
    // Creation — EIP-3009 gasless path
    // ------------------------------------------------------------------

    function test_CreateJobWithAuthorization_RelayerSubmits() public {
        uint256 payerBefore = token.balanceOf(payer);
        (uint256 jobId,,) = _createJobWithAuthorization(AMOUNT);

        AgentEscrow.Job memory job = escrow.getJob(jobId);
        assertEq(job.payer, payer); // payer never sent a transaction
        assertEq(token.balanceOf(payer), payerBefore - AMOUNT);
        assertEq(token.balanceOf(address(escrow)), AMOUNT);
        assertEq(token.balanceOf(relayer), 0); // relayer gained nothing
    }

    function test_CreateJobWithAuthorization_NonceMismatchReverts() public {
        uint64 deadline = _deadline();
        uint256 validBefore = block.timestamp + 30 minutes;
        bytes32 randomNonce = keccak256("random nonce not bound to job terms");
        (uint8 v, bytes32 r, bytes32 s) =
            _signAuthorization(payerKey, payer, AMOUNT, 0, validBefore, randomNonce);

        vm.prank(relayer);
        vm.expectRevert(AgentEscrow.AuthorizationNonceMismatch.selector);
        escrow.createJobWithAuthorization(
            payer, payee, AMOUNT, deadline, WINDOW, SPEC, 0, validBefore, randomNonce, v, r, s
        );
    }

    function test_CreateJobWithAuthorization_CannotRedirectPayee() public {
        // Payer signs for payee; a malicious relayer tries to swap in payee2.
        uint64 deadline = _deadline();
        uint256 validBefore = block.timestamp + 30 minutes;
        bytes32 nonce = _commitmentNonce(payer, AMOUNT, deadline);
        (uint8 v, bytes32 r, bytes32 s) =
            _signAuthorization(payerKey, payer, AMOUNT, 0, validBefore, nonce);

        vm.prank(relayer);
        vm.expectRevert(AgentEscrow.AuthorizationNonceMismatch.selector);
        escrow.createJobWithAuthorization(
            payer, payee2, AMOUNT, deadline, WINDOW, SPEC, 0, validBefore, nonce, v, r, s
        );
    }

    function test_CreateJobWithAuthorization_ReplayReverts() public {
        (uint256 jobId, bytes32 nonce, uint256 validBefore) = _createJobWithAuthorization(AMOUNT);
        assertEq(jobId, 1);

        // Re-signing is impossible without the key; replaying the same
        // signature must fail at the token because the nonce is used.
        (uint8 v, bytes32 r, bytes32 s) =
            _signAuthorization(payerKey, payer, AMOUNT, 0, validBefore, nonce);
        vm.prank(relayer);
        vm.expectRevert();
        escrow.createJobWithAuthorization(
            payer, payee, AMOUNT, _deadline(), WINDOW, SPEC, 0, validBefore, nonce, v, r, s
        );
    }

    function test_CreateJobWithAuthorization_ValidityTooLongReverts() public {
        uint64 deadline = _deadline();
        uint256 validBefore = block.timestamp + 2 hours; // > MAX_AUTH_VALIDITY
        bytes32 nonce = _commitmentNonce(payer, AMOUNT, deadline);
        (uint8 v, bytes32 r, bytes32 s) =
            _signAuthorization(payerKey, payer, AMOUNT, 0, validBefore, nonce);

        vm.prank(relayer);
        vm.expectRevert(AgentEscrow.AuthorizationValidityTooLong.selector);
        escrow.createJobWithAuthorization(
            payer, payee, AMOUNT, deadline, WINDOW, SPEC, 0, validBefore, nonce, v, r, s
        );
    }

    function test_CreateJobWithAuthorization_ExpiredReverts() public {
        uint64 deadline = _deadline();
        uint256 validBefore = block.timestamp + 30 minutes;
        bytes32 nonce = _commitmentNonce(payer, AMOUNT, deadline);
        (uint8 v, bytes32 r, bytes32 s) =
            _signAuthorization(payerKey, payer, AMOUNT, 0, validBefore, nonce);

        vm.warp(validBefore + 1);
        vm.prank(relayer);
        vm.expectRevert();
        escrow.createJobWithAuthorization(
            payer, payee, AMOUNT, deadline, WINDOW, SPEC, 0, validBefore, nonce, v, r, s
        );
    }

    // ------------------------------------------------------------------
    // Creation — validation & caps
    // ------------------------------------------------------------------

    function test_CreateJob_ZeroAmountReverts() public {
        vm.prank(payer);
        vm.expectRevert(AgentEscrow.ZeroAmount.selector);
        escrow.createJob(payee, 0, _deadline(), WINDOW, SPEC);
    }

    function test_CreateJob_ZeroPayeeReverts() public {
        vm.prank(payer);
        vm.expectRevert(AgentEscrow.ZeroAddress.selector);
        escrow.createJob(address(0), AMOUNT, _deadline(), WINDOW, SPEC);
    }

    function test_CreateJob_PayerEqualsPayeeReverts() public {
        vm.prank(payer);
        vm.expectRevert(AgentEscrow.PayerEqualsPayee.selector);
        escrow.createJob(payer, AMOUNT, _deadline(), WINDOW, SPEC);
    }

    function test_CreateJob_PastDeadlineReverts() public {
        vm.prank(payer);
        vm.expectRevert(AgentEscrow.DeadlineNotInFuture.selector);
        escrow.createJob(payee, AMOUNT, uint64(block.timestamp - 1), WINDOW, SPEC);
    }

    function test_CreateJob_DisputeWindowOutOfRangeReverts() public {
        vm.prank(payer);
        vm.expectRevert(AgentEscrow.DisputeWindowOutOfRange.selector);
        escrow.createJob(payee, AMOUNT, _deadline(), 30 minutes, SPEC);

        vm.prank(payer);
        vm.expectRevert(AgentEscrow.DisputeWindowOutOfRange.selector);
        escrow.createJob(payee, AMOUNT, _deadline(), 31 days, SPEC);
    }

    function test_CreateJob_AboveJobCapReverts() public {
        escrow.setCaps(100 * 1e6, 5_000 * 1e6); // owner = this contract
        vm.prank(payer);
        vm.expectRevert(AgentEscrow.AmountAboveJobCap.selector);
        escrow.createJob(payee, 101 * 1e6, _deadline(), WINDOW, SPEC);
    }

    function test_CreateJob_PayeeOutstandingCap() public {
        escrow.setCaps(1_000 * 1e6, 150 * 1e6);
        _createJob(100 * 1e6);

        vm.prank(payer);
        vm.expectRevert(AgentEscrow.PayeeOutstandingCapExceeded.selector);
        escrow.createJob(payee, 100 * 1e6, _deadline(), WINDOW, SPEC);

        // Settling the first job frees capacity again.
        vm.prank(payer);
        escrow.confirmRelease(1);
        _createJob(100 * 1e6);
        assertEq(escrow.outstandingOf(payee), 100 * 1e6);
    }

    function test_SetCaps_NotOwnerReverts() public {
        vm.prank(stranger);
        vm.expectRevert(AgentEscrow.NotOwner.selector);
        escrow.setCaps(1, 1);
    }

    // ------------------------------------------------------------------
    // Delivery
    // ------------------------------------------------------------------

    function test_SubmitDeliverable() public {
        uint256 jobId = _createJob(AMOUNT);

        vm.prank(payee);
        vm.expectEmit(true, true, false, true);
        emit AgentEscrow.DeliverableSubmitted(jobId, payee, DELIVERABLE, "ipfs://report");
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report");

        AgentEscrow.Job memory job = escrow.getJob(jobId);
        assertEq(uint8(job.status), uint8(AgentEscrow.Status.Delivered));
        assertEq(job.deliverableHash, DELIVERABLE);
        assertEq(job.deliveredAt, uint64(block.timestamp));
    }

    function test_SubmitDeliverable_NotPayeeReverts() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.prank(stranger);
        vm.expectRevert(AgentEscrow.NotPayee.selector);
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report");
    }

    function test_SubmitDeliverable_AfterDeadlineReverts() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.warp(block.timestamp + 3 days + 1);
        vm.prank(payee);
        vm.expectRevert(AgentEscrow.DeliveryDeadlinePassed.selector);
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report");
    }

    function test_SubmitDeliverable_TwiceReverts() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.prank(payee);
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report");

        vm.prank(payee);
        vm.expectRevert(AgentEscrow.JobNotFunded.selector);
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report-v2");
    }

    // ------------------------------------------------------------------
    // Settlement — release paths
    // ------------------------------------------------------------------

    function test_ConfirmRelease_AfterDelivery() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.prank(payee);
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report");

        uint256 payeeBefore = token.balanceOf(payee);
        vm.prank(payer);
        escrow.confirmRelease(jobId);

        assertEq(token.balanceOf(payee), payeeBefore + AMOUNT);
        assertEq(token.balanceOf(address(escrow)), 0);
        assertEq(escrow.outstandingOf(payee), 0);
        assertEq(uint8(escrow.getJob(jobId).status), uint8(AgentEscrow.Status.Released));
    }

    function test_ConfirmRelease_BeforeDelivery() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.prank(payer);
        escrow.confirmRelease(jobId);
        assertEq(token.balanceOf(payee), AMOUNT);
    }

    function test_ConfirmRelease_NotPayerReverts() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.prank(stranger);
        vm.expectRevert(AgentEscrow.NotPayer.selector);
        escrow.confirmRelease(jobId);
    }

    function test_DoubleReleaseImpossible() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.prank(payer);
        escrow.confirmRelease(jobId);

        vm.prank(payer);
        vm.expectRevert();
        escrow.confirmRelease(jobId);

        vm.expectRevert();
        escrow.claimAfterDisputeWindow(jobId);

        vm.expectRevert();
        escrow.refundExpired(jobId);
    }

    function test_ClaimAfterDisputeWindow() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.prank(payee);
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report");

        vm.expectRevert(AgentEscrow.DisputeWindowStillOpen.selector);
        escrow.claimAfterDisputeWindow(jobId);

        vm.warp(block.timestamp + WINDOW + 1);
        vm.prank(relayer); // anyone may trigger; funds go to the payee
        escrow.claimAfterDisputeWindow(jobId);

        assertEq(token.balanceOf(payee), AMOUNT);
        assertEq(uint8(escrow.getJob(jobId).status), uint8(AgentEscrow.Status.Released));
    }

    // ------------------------------------------------------------------
    // Settlement — refund on expiry
    // ------------------------------------------------------------------

    function test_RefundExpired() public {
        uint256 jobId = _createJob(AMOUNT);
        uint256 payerBefore = token.balanceOf(payer);

        vm.expectRevert(AgentEscrow.DeliveryDeadlineNotPassed.selector);
        escrow.refundExpired(jobId);

        vm.warp(block.timestamp + 3 days + 1);
        vm.prank(relayer);
        escrow.refundExpired(jobId);

        assertEq(token.balanceOf(payer), payerBefore + AMOUNT);
        assertEq(escrow.outstandingOf(payee), 0);
        assertEq(uint8(escrow.getJob(jobId).status), uint8(AgentEscrow.Status.Refunded));
    }

    function test_RefundExpired_AfterDeliveryReverts() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.prank(payee);
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report");

        vm.warp(block.timestamp + 3 days + 1);
        vm.expectRevert(AgentEscrow.JobNotFunded.selector);
        escrow.refundExpired(jobId);
    }

    // ------------------------------------------------------------------
    // Disputes
    // ------------------------------------------------------------------

    function _deliveredJob() internal returns (uint256 jobId) {
        jobId = _createJob(AMOUNT);
        vm.prank(payee);
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report");
    }

    function test_Dispute_ArbiterReleasesToPayee() public {
        uint256 jobId = _deliveredJob();

        vm.prank(payer);
        escrow.openDispute(jobId);
        assertEq(uint8(escrow.getJob(jobId).status), uint8(AgentEscrow.Status.Disputed));

        // Frozen: the automatic release path is closed while disputed.
        vm.warp(block.timestamp + WINDOW + 1);
        vm.expectRevert(AgentEscrow.JobNotDelivered.selector);
        escrow.claimAfterDisputeWindow(jobId);

        vm.prank(arbiter);
        escrow.resolveDispute(jobId, true);
        assertEq(token.balanceOf(payee), AMOUNT);
        assertEq(uint8(escrow.getJob(jobId).status), uint8(AgentEscrow.Status.Released));
    }

    function test_Dispute_ArbiterRefundsPayer() public {
        uint256 jobId = _deliveredJob();
        uint256 payerBefore = token.balanceOf(payer);

        vm.prank(payer);
        escrow.openDispute(jobId);

        vm.prank(arbiter);
        escrow.resolveDispute(jobId, false);
        assertEq(token.balanceOf(payer), payerBefore + AMOUNT);
        assertEq(uint8(escrow.getJob(jobId).status), uint8(AgentEscrow.Status.Refunded));
    }

    function test_Dispute_NotArbiterReverts() public {
        uint256 jobId = _deliveredJob();
        vm.prank(payer);
        escrow.openDispute(jobId);

        vm.prank(stranger);
        vm.expectRevert(AgentEscrow.NotArbiter.selector);
        escrow.resolveDispute(jobId, true);
    }

    function test_Dispute_AfterWindowReverts() public {
        uint256 jobId = _deliveredJob();
        vm.warp(block.timestamp + WINDOW + 1);
        vm.prank(payer);
        vm.expectRevert(AgentEscrow.DisputeWindowClosed.selector);
        escrow.openDispute(jobId);
    }

    function test_Dispute_BeforeDeliveryReverts() public {
        uint256 jobId = _createJob(AMOUNT);
        vm.prank(payer);
        vm.expectRevert(AgentEscrow.JobNotDelivered.selector);
        escrow.openDispute(jobId);
    }

    function test_DisputeTimeout_ReleasesToPayee() public {
        uint256 jobId = _deliveredJob();
        vm.prank(payer);
        escrow.openDispute(jobId);

        vm.expectRevert(AgentEscrow.DisputePeriodNotOver.selector);
        escrow.claimDisputeTimeout(jobId);

        vm.warp(block.timestamp + escrow.DISPUTE_RESOLUTION_PERIOD() + 1);
        vm.prank(relayer);
        escrow.claimDisputeTimeout(jobId);
        assertEq(token.balanceOf(payee), AMOUNT);
    }

    // ------------------------------------------------------------------
    // Pause & misc
    // ------------------------------------------------------------------

    function test_Pause_BlocksCreationNotSettlement() public {
        uint256 jobId = _createJob(AMOUNT);
        escrow.pause();

        vm.prank(payer);
        vm.expectRevert(AgentEscrow.ContractPaused.selector);
        escrow.createJob(payee, AMOUNT, _deadline(), WINDOW, SPEC);

        // Existing jobs still settle while paused.
        vm.prank(payer);
        escrow.confirmRelease(jobId);
        assertEq(token.balanceOf(payee), AMOUNT);

        escrow.unpause();
        _createJob(AMOUNT);
    }

    function test_UnknownJobReverts() public {
        vm.expectRevert(AgentEscrow.JobNotFound.selector);
        escrow.confirmRelease(999);
    }

    function test_FullLifecycle_GaslessCreateDeliverClaim() public {
        // End-to-end: gasless funding by relayer → delivery → window lapse → claim.
        (uint256 jobId,,) = _createJobWithAuthorization(AMOUNT);

        vm.prank(payee);
        escrow.submitDeliverable(jobId, DELIVERABLE, "ipfs://report");

        vm.warp(block.timestamp + WINDOW + 1);
        vm.prank(relayer);
        escrow.claimAfterDisputeWindow(jobId);

        assertEq(token.balanceOf(payee), AMOUNT);
        assertEq(token.balanceOf(address(escrow)), 0);
        assertEq(escrow.outstandingOf(payee), 0);
    }
}
