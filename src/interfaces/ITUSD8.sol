// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title ITUSD8
/// @notice The subset of the tUSD8 interface AgentEscrow Pay relies on:
///         plain ERC-20 plus the two signed-authorization standards the real
///         token supports — EIP-2612 `permit` and EIP-3009
///         `transferWithAuthorization` / `receiveWithAuthorization`.
/// @dev tUSD8 on Aevum Testnet: 0x456569838f1d43009A91ebA4263147Afd7233483
///      6 decimals, EIP-712 domain name "tUSD8", version "2".
///      Interface definitions follow the public EIP-20 / EIP-2612 / EIP-3009
///      specifications (CC0).
interface ITUSD8 {
    // --- ERC-20 ---
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function approve(address spender, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
    function allowance(address owner, address spender) external view returns (uint256);
    function decimals() external view returns (uint8);

    // --- EIP-2612 permit ---
    function permit(
        address owner,
        address spender,
        uint256 value,
        uint256 deadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external;

    function nonces(address owner) external view returns (uint256);

    // --- EIP-3009 signed transfers ---
    function transferWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external;

    function receiveWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external;

    function authorizationState(address authorizer, bytes32 nonce) external view returns (bool);
}
