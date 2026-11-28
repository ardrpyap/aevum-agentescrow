// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title PayeeRegistry
/// @notice A minimal name → address registry that lives in our own contract,
///         because QDay's ERC-8004 registry is still in internal testing and
///         is not open for this challenge (per the official starter-kit docs).
///
///         Its job is Confirmation of Payee: before a payer funds an escrow,
///         the UI / agent script resolves a human-readable name here and shows
///         the exact destination address, so the payer confirms *who* they are
///         paying — not just a raw address they pasted.
///
/// @dev Names are lowercase ASCII: letters a-z, digits 0-9, and `-`, `_`, `.`
///      (3–32 chars). A name is stored under keccak256(bytes(name)); the plain
///      string is kept alongside so UIs can display the name for an address.
///      One name per address, one address per name. Registration is
///      first-come-first-served and can be released by its owner.
contract PayeeRegistry {
    struct Entry {
        address owner; // address the name resolves to (zero = unregistered)
        string name; // the plain-text name (for display)
        string metadataURI; // optional profile / agent-card URI
        uint64 registeredAt;
    }

    /// @notice nameHash (keccak256 of the name string) → entry
    mapping(bytes32 => Entry) private _entries;
    /// @notice address → nameHash it owns (zero = none)
    mapping(address => bytes32) private _nameHashOf;

    event NameRegistered(bytes32 indexed nameHash, address indexed owner, string name, string metadataURI);
    event NameReleased(bytes32 indexed nameHash, address indexed owner, string name);
    event MetadataUpdated(bytes32 indexed nameHash, address indexed owner, string metadataURI);

    error NameTooShort();
    error NameTooLong();
    error InvalidNameCharacter();
    error NameAlreadyTaken();
    error AddressAlreadyHasName();
    error NameNotRegistered();
    error NotNameOwner();

    uint256 public constant MIN_NAME_LENGTH = 3;
    uint256 public constant MAX_NAME_LENGTH = 32;

    // ------------------------------------------------------------------
    // Registration
    // ------------------------------------------------------------------

    /// @notice Claim `name` for the caller. Reverts if the name is taken or
    ///         the caller already owns a (different) name.
    function registerName(string calldata name, string calldata metadataURI) external {
        bytes32 nameHash = _validateAndHash(name);
        if (_entries[nameHash].owner != address(0)) revert NameAlreadyTaken();
        if (_nameHashOf[msg.sender] != bytes32(0)) revert AddressAlreadyHasName();

        _entries[nameHash] = Entry({
            owner: msg.sender,
            name: name,
            metadataURI: metadataURI,
            registeredAt: uint64(block.timestamp)
        });
        _nameHashOf[msg.sender] = nameHash;

        emit NameRegistered(nameHash, msg.sender, name, metadataURI);
    }

    /// @notice Give up the caller's name, freeing it for someone else.
    function releaseName() external {
        bytes32 nameHash = _nameHashOf[msg.sender];
        if (nameHash == bytes32(0)) revert NameNotRegistered();
        string memory name = _entries[nameHash].name;
        delete _entries[nameHash];
        delete _nameHashOf[msg.sender];
        emit NameReleased(nameHash, msg.sender, name);
    }

    /// @notice Update the metadata URI (profile / agent card) of the caller's name.
    function setMetadataURI(string calldata metadataURI) external {
        bytes32 nameHash = _nameHashOf[msg.sender];
        if (nameHash == bytes32(0)) revert NameNotRegistered();
        _entries[nameHash].metadataURI = metadataURI;
        emit MetadataUpdated(nameHash, msg.sender, metadataURI);
    }

    // ------------------------------------------------------------------
    // Resolution — the Confirmation of Payee surface
    // ------------------------------------------------------------------

    /// @notice Resolve a name to its address. Returns address(0) if unregistered.
    function resolve(string calldata name) external view returns (address) {
        return _entries[keccak256(bytes(name))].owner;
    }

    /// @notice Full entry for a name (owner, name, metadataURI, registeredAt).
    function entryOf(string calldata name) external view returns (Entry memory) {
        return _entries[keccak256(bytes(name))];
    }

    /// @notice The name owned by an address ("" if none).
    function nameOf(address account) external view returns (string memory) {
        bytes32 nameHash = _nameHashOf[account];
        if (nameHash == bytes32(0)) return "";
        return _entries[nameHash].name;
    }

    /// @notice Confirmation-of-Payee check used by payers before signing:
    ///         returns the address a name resolves to and whether it is
    ///         registered at all, so the UI can show
    ///         "You are paying <name> at <address>" before any signature.
    function confirmationOfPayee(string calldata name)
        external
        view
        returns (address payee, bool registered)
    {
        payee = _entries[keccak256(bytes(name))].owner;
        registered = payee != address(0);
    }

    // ------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------

    function _validateAndHash(string calldata name) internal pure returns (bytes32) {
        bytes memory b = bytes(name);
        if (b.length < MIN_NAME_LENGTH) revert NameTooShort();
        if (b.length > MAX_NAME_LENGTH) revert NameTooLong();
        for (uint256 i = 0; i < b.length; i++) {
            bytes1 c = b[i];
            bool ok = (c >= 0x61 && c <= 0x7a) // a-z
                || (c >= 0x30 && c <= 0x39) // 0-9
                || c == 0x2d // -
                || c == 0x5f // _
                || c == 0x2e; // .
            if (!ok) revert InvalidNameCharacter();
        }
        return keccak256(b);
    }
}
