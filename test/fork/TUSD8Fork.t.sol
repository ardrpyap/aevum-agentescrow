// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {AgentEscrow} from "../../src/AgentEscrow.sol";
import {PayeeRegistry} from "../../src/PayeeRegistry.sol";
import {ITUSD8} from "../../src/interfaces/ITUSD8.sol";

interface ITUSD8Full is ITUSD8 {
    function name() external view returns (string memory);
    function symbol() external view returns (string memory);
    function version() external view returns (string memory);
    function DOMAIN_SEPARATOR() external view returns (bytes32);
}

/// @title TUSD8Fork — integration tests against the REAL tUSD8 on Aevum Testnet
/// @notice Run with:  forge test --match-contract TUSD8Fork --fork-url aevum_testnet -vv
///         These tests fork chain 44005 and deploy AgentEscrow Pay against the
///         production testnet token (0x4565...3483), so the EIP-712 domain,
///         permit and EIP-3009 semantics exercised here are the token's own —
///         not the local mock's. Balances are arranged with the `deal`
///         cheatcode, which only rewrites fork-local state; nothing is
///         broadcast and no real testnet funds move.
contract TUSD8ForkTest is Test {
    ITUSD8Full internal token = ITUSD8Full(0x456569838f1d43009A91ebA4263147Afd7233483);

    uint256 internal payerKey = 0xA11CE;
    uint256 internal payeeKey = 0xB0B;
    address internal payer;
    address internal payee;
    address internal relayer = address(0xBEEF);

    PayeeRegistry internal registry;
    AgentEscrow internal escrow;

    uint256 internal constant AMOUNT = 25 * 1e6; // 25 tUSD8

    function setUp() public {
        vm.createSelectFork("aevum_testnet");
        payer = vm.addr(payerKey);
        payee = vm.addr(payeeKey);
        registry = new PayeeRegistry();
        escrow = new AgentEscrow(ITUSD8(address(token)), address(this));
    }

    // ------------------------------------------------------------------
    // The real token's identity + EIP-712 domain
    // ------------------------------------------------------------------

    function testFork_TokenIdentity() public view {
        assertEq(token.name(), "tUSD8");
        assertEq(token.symbol(), "tUSD8");
        assertEq(token.decimals(), 6);
        assertEq(token.version(), "2");
    }

    function testFork_DomainSeparatorMatchesComputed() public view {
        bytes32 typeHash = keccak256(
            "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
        );
        bytes32 expected = keccak256(
            abi.encode(
                typeHash,
                keccak256(bytes("tUSD8")),
                keccak256(bytes("2")),
                uint256(44005),
                address(token)
            )
        );
        assertEq(token.DOMAIN_SEPARATOR(), expected);
    }

    // ------------------------------------------------------------------
    // Registry against the fork
    // ------------------------------------------------------------------

    function testFork_RegisterAndResolve() public {
        vm.prank(payee);
        registry.registerName("fork-worker", "ipfs://agent-card/fork-worker");
        (address resolved, bool registered) = registry.confirmationOfPayee("fork-worker");
        assertTrue(registered);
        assertEq(resolved, payee);
    }

    // ------------------------------------------------------------------
    // Full flows with fork-dealt balances
    // ------------------------------------------------------------------

    function testFork_DealAndTransferFromFlow() public {
        deal(address(token), payer, AMOUNT);
        assertEq(token.balanceOf(payer), AMOUNT);

        vm.startPrank(payer);
        token.approve(address(escrow), AMOUNT);
        uint256 jobId = escrow.createJob(
            payee, AMOUNT, uint64(block.timestamp + 1 days), 3600, keccak256("fork spec")
        );
        vm.stopPrank();
        assertEq(token.balanceOf(address(escrow)), AMOUNT);

        bytes32 deliverable = keccak256("fork deliverable");
        vm.prank(payee);
        escrow.submitDeliverable(jobId, deliverable, "ipfs://deliverable/fork");

        vm.prank(payer);
        escrow.confirmRelease(jobId);
        assertEq(token.balanceOf(payee), AMOUNT);
        assertEq(token.balanceOf(address(escrow)), 0);
    }

    function testFork_PermitFlowAgainstRealToken() public {
        deal(address(token), payer, AMOUNT);
        uint256 deadline = block.timestamp + 1 hours;
        uint256 nonce = token.nonces(payer);
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)"),
                payer,
                address(escrow),
                AMOUNT,
                nonce,
                deadline
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(payerKey, digest);

        vm.prank(relayer);
        uint256 jobId = escrow.createJobWithPermit(
            payer, payee, AMOUNT, uint64(block.timestamp + 1 days), 3600, keccak256("fork permit spec"), deadline, v, r, s
        );
        assertEq(token.balanceOf(address(escrow)), AMOUNT);
        assertEq(uint256(escrow.getJob(jobId).status), uint256(AgentEscrow.Status.Funded));
    }

    function _sign3009(bytes32 nonce, uint256 validBefore) internal view returns (uint8 v, bytes32 r, bytes32 s) {
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "TransferWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,bytes32 nonce)"
                ),
                payer,
                address(escrow),
                AMOUNT,
                uint256(0),
                validBefore,
                nonce
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (v, r, s) = vm.sign(payerKey, digest);
    }

    function testFork_Authorization3009FlowAgainstRealToken() public {
        deal(address(token), payer, AMOUNT);
        uint64 deliveryDeadline = uint64(block.timestamp + 1 days);
        uint32 window = 3600;
        bytes32 specHash = keccak256("fork 3009 spec");
        bytes32 nonce = keccak256(abi.encode(payer, payee, AMOUNT, deliveryDeadline, window, specHash));
        uint256 validBefore = block.timestamp + 30 minutes;
        (uint8 v, bytes32 r, bytes32 s) = _sign3009(nonce, validBefore);

        // The relayer submits; the payer never sends a transaction.
        vm.prank(relayer);
        escrow.createJobWithAuthorization(
            payer, payee, AMOUNT, deliveryDeadline, window, specHash, 0, validBefore, nonce, v, r, s
        );
        assertEq(token.balanceOf(payer), 0);
        assertEq(token.balanceOf(address(escrow)), AMOUNT);
        assertTrue(token.authorizationState(payer, nonce));
    }

    function testFork_ZeroBalanceJobReverts() public {
        // A payer with no tUSD8 cannot fund a job: the real token's
        // transferFrom must fail and the whole creation revert.
        vm.prank(payer);
        vm.expectRevert();
        escrow.createJob(payee, AMOUNT, uint64(block.timestamp + 1 days), 3600, keccak256("no funds"));
    }
}
