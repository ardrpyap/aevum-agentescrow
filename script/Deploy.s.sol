// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {AgentEscrow} from "../src/AgentEscrow.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {ITUSD8} from "../src/interfaces/ITUSD8.sol";

/// @title Deploy — AgentEscrow Pay to Aevum Testnet (chain 44005)
/// @notice PHASE 2 ONLY. Prepared in phase 1 but not executed yet: deployment
///         waits for Kawan's testnet wallet + Discord faucet claim.
///
///         Usage (phase 2, from the repo root):
///           export DEPLOYER_PRIVATE_KEY=0x...   # testnet-only wallet, from
///                                               # your shell / keystore —
///                                               # NEVER commit this value.
///           forge script script/Deploy.s.sol:Deploy \
///             --rpc-url aevum_testnet --broadcast --legacy
///
///         Preferred over a raw key: an encrypted Foundry keystore
///         (`cast wallet import aevum-deployer --interactive`) with
///         `--account aevum-deployer` instead of the env key.
///
///         Optional env:
///           TUSD8_ADDRESS  — defaults to the real tUSD8 on Aevum Testnet.
///           ARBITER_ADDRESS — defaults to the deployer.
contract Deploy is Script {
    uint256 internal constant AEVUM_TESTNET_CHAIN_ID = 44005;
    address internal constant TUSD8_DEFAULT = 0x456569838f1d43009A91ebA4263147Afd7233483;

    function run() external {
        require(
            block.chainid == AEVUM_TESTNET_CHAIN_ID,
            "Deploy: wrong chain - Aevum Testnet (44005) only"
        );

        address tusd8 = vm.envOr("TUSD8_ADDRESS", TUSD8_DEFAULT);
        require(tusd8.code.length > 0, "Deploy: tUSD8 address has no code on this chain");

        uint256 deployerKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);
        address arbiter = vm.envOr("ARBITER_ADDRESS", deployer);

        vm.startBroadcast(deployerKey);

        PayeeRegistry registry = new PayeeRegistry();
        AgentEscrow escrow = new AgentEscrow(ITUSD8(tusd8), arbiter);

        vm.stopBroadcast();

        console.log("Chain ID:        ", block.chainid);
        console.log("Deployer:        ", deployer);
        console.log("tUSD8:           ", tusd8);
        console.log("PayeeRegistry:   ", address(registry));
        console.log("AgentEscrow:     ", address(escrow));
        console.log("Arbiter:         ", arbiter);
        console.log("");
        console.log("Record these addresses + this commit + the deployment tx");
        console.log("hashes in the README: the Aevum explorer cannot verify");
        console.log("contracts yet, so addresses/commit/tx hashes are the proof.");
    }
}
