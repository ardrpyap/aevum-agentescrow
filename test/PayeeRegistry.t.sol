// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";

contract PayeeRegistryTest is Test {
    PayeeRegistry internal registry;
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    function setUp() public {
        registry = new PayeeRegistry();
    }

    function test_RegisterAndResolve() public {
        vm.prank(alice);
        registry.registerName("alice-agent", "ipfs://alice-card");

        assertEq(registry.resolve("alice-agent"), alice);
        assertEq(registry.nameOf(alice), "alice-agent");

        PayeeRegistry.Entry memory e = registry.entryOf("alice-agent");
        assertEq(e.owner, alice);
        assertEq(e.name, "alice-agent");
        assertEq(e.metadataURI, "ipfs://alice-card");
        assertGt(e.registeredAt, 0);
    }

    function test_ConfirmationOfPayee() public {
        (address payee, bool registered) = registry.confirmationOfPayee("alice-agent");
        assertEq(payee, address(0));
        assertFalse(registered);

        vm.prank(alice);
        registry.registerName("alice-agent", "");

        (payee, registered) = registry.confirmationOfPayee("alice-agent");
        assertEq(payee, alice);
        assertTrue(registered);
    }

    function test_ResolveUnregisteredReturnsZero() public view {
        assertEq(registry.resolve("nobody-here"), address(0));
        assertEq(registry.nameOf(bob), "");
    }

    function test_DuplicateNameReverts() public {
        vm.prank(alice);
        registry.registerName("alice-agent", "");

        vm.prank(bob);
        vm.expectRevert(PayeeRegistry.NameAlreadyTaken.selector);
        registry.registerName("alice-agent", "");
    }

    function test_SecondNameForSameAddressReverts() public {
        vm.prank(alice);
        registry.registerName("alice-agent", "");

        vm.prank(alice);
        vm.expectRevert(PayeeRegistry.AddressAlreadyHasName.selector);
        registry.registerName("alice-two", "");
    }

    function test_InvalidNamesRevert() public {
        vm.expectRevert(PayeeRegistry.NameTooShort.selector);
        registry.registerName("ab", "");

        vm.expectRevert(PayeeRegistry.NameTooLong.selector);
        registry.registerName("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", ""); // 33 chars

        vm.expectRevert(PayeeRegistry.InvalidNameCharacter.selector);
        registry.registerName("Alice", ""); // uppercase not allowed

        vm.expectRevert(PayeeRegistry.InvalidNameCharacter.selector);
        registry.registerName("has space", "");

        vm.expectRevert(PayeeRegistry.InvalidNameCharacter.selector);
        registry.registerName("bang!", "");
    }

    function test_ReleaseNameFreesItForOthers() public {
        vm.prank(alice);
        registry.registerName("alice-agent", "");

        vm.prank(alice);
        registry.releaseName();

        assertEq(registry.resolve("alice-agent"), address(0));
        assertEq(registry.nameOf(alice), "");

        vm.prank(bob);
        registry.registerName("alice-agent", "");
        assertEq(registry.resolve("alice-agent"), bob);
    }

    function test_ReleaseWithoutNameReverts() public {
        vm.prank(alice);
        vm.expectRevert(PayeeRegistry.NameNotRegistered.selector);
        registry.releaseName();
    }

    function test_SetMetadataURI() public {
        vm.prank(alice);
        registry.registerName("alice-agent", "ipfs://old");

        vm.prank(alice);
        registry.setMetadataURI("ipfs://new");
        assertEq(registry.entryOf("alice-agent").metadataURI, "ipfs://new");
    }

    function test_SetMetadataURIWithoutNameReverts() public {
        vm.prank(alice);
        vm.expectRevert(PayeeRegistry.NameNotRegistered.selector);
        registry.setMetadataURI("ipfs://nope");
    }

    function test_RegisterEmitsEvent() public {
        vm.prank(alice);
        vm.expectEmit(true, true, false, true);
        emit PayeeRegistry.NameRegistered(keccak256(bytes("alice-agent")), alice, "alice-agent", "ipfs://card");
        registry.registerName("alice-agent", "ipfs://card");
    }
}
