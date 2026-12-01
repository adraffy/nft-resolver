// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Minimal single-owner access control (EIP-173).
abstract contract Ownable {
    /// @dev EIP-173 interface selector: `0x7f5828d0`
    bytes4 internal constant EIP173_INTERFACE_ID = 0x7f5828d0;

    /// @notice Ownership of the contract changed.
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

    /// @notice The caller is not the owner.
    error Unauthorized();

    /// @notice The current owner.
    address public owner;

    constructor(address initialOwner) {
        _transferOwnership(initialOwner);
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @notice Transfer ownership to `newOwner`.
    ///         Use `address(0)` to renounce.
    function transferOwnership(address newOwner) external onlyOwner {
        _transferOwnership(newOwner);
    }

    function _transferOwnership(address newOwner) internal {
        emit OwnershipTransferred(owner, newOwner);
        owner = newOwner;
    }
}
