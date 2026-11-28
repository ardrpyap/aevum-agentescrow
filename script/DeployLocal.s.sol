// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {AgentEscrow} from "../src/AgentEscrow.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {ITUSD8} from "../src/interfaces/ITUSD8.sol";
import {MockTUSD8} from "../src/mocks/MockTUSD8.sol";

/// @title DeployLocal — LOCAL DEMO ONLY (anvil), never for Aevum Testnet.
/// @notice Deploys the MockTUSD8 (a test double — the real tUSD8 already
///         exists on Aevum and must never be redeployed) plus PayeeRegistry
///         and AgentEscrow, so the examples/ demo scenario can be rehearsed
///         end-to-end on a local anvil (chain-id 44005, Shanghai) before it
///         is run against the real testnet.
contract DeployLocal is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("DEPLOYER_PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);

        vm.startBroadcast(deployerKey);
        MockTUSD8 mock = new MockTUSD8();
        PayeeRegistry registry = new PayeeRegistry();
        AgentEscrow escrow = new AgentEscrow(ITUSD8(address(mock)), deployer);
        vm.stopBroadcast();

        console.log("MockTUSD8 (LOCAL ONLY):", address(mock));
        console.log("PayeeRegistry:         ", address(registry));
        console.log("AgentEscrow:           ", address(escrow));
        console.log("Deployer/Arbiter:      ", deployer);
    }
}
