// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

contract MockERC721 {
    string public name;
    mapping(uint256 => address) public ownerOf;

    constructor(string memory name_) {
        name = name_;
    }

    function mint(address to, uint256 token) external {
        ownerOf[token] = to;
    }

    function tokenURI(uint256 token) external view returns (string memory) {
        require(ownerOf[token] != address(0), "nonexistent");
        return string.concat("https://example.com/", vm_toString(token));
    }

    function vm_toString(uint256 x) internal pure returns (string memory s) {
        if (x == 0) return "0";
        while (x > 0) {
            s = string.concat(string(abi.encodePacked(bytes1(uint8(48 + (x % 10))))), s);
            x /= 10;
        }
    }
}

/// @dev Claims to own every token: `ownerOf()` returns itself.
///      As an EIP-7702 delegate, the delegated account claims to own everything.
contract SelfOwner {
    fallback() external {
        assembly {
            mstore(0, address())
            return(0, 32)
        }
    }
}

/// @dev `ownerOf()` consumes all gas.
contract GasBurner {
    fallback() external {
        assembly {
            invalid()
        }
    }
}

/// @dev Accepts any call and returns nothing (eg. a wallet with a permissive fallback).
contract Silent {
    fallback() external {}
}

/// @dev `ownerOf()` returns a value that isn't an address.
contract Junk {
    fallback() external {
        assembly {
            mstore(0, not(0))
            return(0, 32)
        }
    }
}

/// @dev UniversalResolver whose `reverse()` knows one address.
contract MockUniversalResolver {
    address public immutable account;
    string public primary;

    constructor(address account_, string memory primary_) {
        account = account_;
        primary = primary_;
    }

    function reverse(bytes calldata lookupAddress, uint256 coinType)
        external
        view
        returns (string memory, address, address)
    {
        require(coinType == 60, "coinType");
        if (keccak256(lookupAddress) == keccak256(abi.encodePacked(account))) return (primary, address(1), address(2));
        if (lookupAddress.length == 20 && bytes20(lookupAddress) == bytes20(address(0xbad))) revert("mismatch");
        return ("", address(0), address(2));
    }
}
