// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {
    ENSV2,
    IRegistry,
    LibResolution,
    LibIntrospection,
    NameCoder,
    IERC165,
    IERC7996,
    IExtendedResolver,
    IMulticallable,
    IAddrResolver,
    IAddressResolver,
    ITextResolver,
    IContentHashResolver,
    INameResolver,
    ResolverFeatures
} from "ens-std/ENS.sol";
import {Ownable} from "./Ownable.sol";

/// @dev The subset of ERC-721 used by this resolver.
interface IERC721Like {
    function ownerOf(uint256 tokenId) external view returns (address);
    function name() external view returns (string memory);
    function tokenURI(uint256 tokenId) external view returns (string memory);
}

/// @dev CryptoPunks predate ERC-721.
interface ICryptoPunks {
    function punkIndexToAddress(uint256 index) external view returns (address);
}

/// @dev On-chain CryptoPunks images.
interface ICryptoPunksData {
    function punkImageSvg(uint16 index) external view returns (string memory);
}

/// @title NFTResolver
/// @author raffy.eth
/// @notice ENSIP-10 wildcard resolver that resolves names to NFT collections and their holders.
///
///         The parent of the name is ignored, so this resolver can be used for any name.
///         The owner registers a collection under a label, eg. "chonks", then:
///
///         * `chonks.*`       → the collection
///         * `123.chonks.*`   → the holder of token #123
///         * `chonks123.*`    → the holder of token #123
///         * `chonks-123.*`   → the holder of token #123
///
///         An unregistered 2LD (eg. `nft.eth`) resolves to this contract.
///
///         Records:
///         * `addr()` / `addr(60)` → the collection, holder, or this contract (see above)
///         * `text("avatar")`      → ENSIP-12 avatar of the token
///         * `text("url")`         → `tokenURI()` of the token
///         * `text("description")` → `name()` of the collection
///         * `text("name")`        → verified primary name of the holder (or collection)
contract NFTResolver is Ownable, IERC165, IERC7996, IExtendedResolver {
    /// @notice `label` now resolves to `nft`.
    ///         `nft` is null if the label was unregistered.
    event NFTRegistered(address indexed nft, string label);

    /// @notice `label` cannot be registered: it must be 1-255 bytes and not end in a digit or hyphen.
    error InvalidLabel(string label);

    /// @notice `nft` is not a contract.
    error InvalidNFT(address nft);

    /// @notice The number of labels and NFTs differ.
    error LengthMismatch();

    /// @notice The resolver profile is not supported.
    /// @dev Matches ENSv2 `IPermissionedResolver.UnsupportedResolverProfile`.
    error UnsupportedResolverProfile(bytes4 selector);

    address internal constant CRYPTO_PUNKS = 0xb47e3cd837dDF8e4c57F05d70Ab865de6e193BBB;
    address internal constant CRYPTO_PUNKS_DATA = 0x16F5A35647D6F03D5D3da7b35409D65ba03aF3B2;
    string internal constant PUNK_SVG_PREFIX = "data:image/svg+xml;utf8,";

    /// @dev Maximum number of wrappers to look through when finding a holder.
    uint256 internal constant MAX_UNWRAP_DEPTH = 4;

    /// @dev Gas for each `ownerOf()` probe of a contract holder.
    uint256 internal constant UNWRAP_GAS_LIMIT = 100_000;

    /// @notice The ENSv2 root registry, used to find primary names.
    ///         Null disables `text("name")`.
    IRegistry public immutable ROOT;

    /// @notice The NFT registered for a labelhash.
    mapping(bytes32 labelHash => address nft) public nfts;

    /// @param root The ENSv2 root registry, or null for the default on this chain.
    constructor(IRegistry root) Ownable(msg.sender) {
        ROOT = address(root) == address(0) ? ENSV2() : root;
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(IExtendedResolver).interfaceId
            || interfaceId == type(IERC7996).interfaceId || interfaceId == EIP173_INTERFACE_ID;
    }

    /// @inheritdoc IERC7996
    function supportsFeature(bytes4 featureId) external pure returns (bool) {
        return featureId == ResolverFeatures.RESOLVE_MULTICALL;
    }

    ////////////////////////////////////////////////////////////////////////
    // Registry
    ////////////////////////////////////////////////////////////////////////

    /// @notice Register `nft` under `label`, or unregister with `address(0)`.
    function setNFT(string calldata label, address nft) external onlyOwner {
        _setNFT(label, nft);
    }

    /// @notice Register many NFTs at once.
    function setNFTs(string[] calldata labels, address[] calldata nfts_) external onlyOwner {
        if (labels.length != nfts_.length) revert LengthMismatch();
        for (uint256 i; i < labels.length; ++i) {
            _setNFT(labels[i], nfts_[i]);
        }
    }

    /// @notice Get the NFT registered under `label`.
    function nftOf(string calldata label) external view returns (address) {
        return nfts[keccak256(bytes(label))];
    }

    /// @notice Determine if `label` can be registered.
    ///         A label can't end in a digit or hyphen, or `<label><token>` would be ambiguous.
    function isValidLabel(string memory label) public pure returns (bool) {
        uint256 n = bytes(label).length;
        if (n == 0 || n > 255) return false;
        uint8 last = uint8(bytes(label)[n - 1]);
        return last != 0x2d && !_isDigit(last);
    }

    function _setNFT(string calldata label, address nft) internal {
        if (nft != address(0)) {
            if (!isValidLabel(label)) revert InvalidLabel(label);
            if (!_isContract(nft)) revert InvalidNFT(nft);
        }
        nfts[keccak256(bytes(label))] = nft;
        emit NFTRegistered(nft, label);
    }

    ////////////////////////////////////////////////////////////////////////
    // Resolution
    ////////////////////////////////////////////////////////////////////////

    /// @notice Parse a DNS-encoded name.
    ///
    ///         * `chonks.eth`     → `(labelhash("chonks"), false, 0, 2)`
    ///         * `123.chonks.eth` → `(labelhash("chonks"), true, 123, 3)`
    ///         * `chonks123.eth`  → `(labelhash("chonks"), true, 123, 2)`
    ///         * `chonks-123.eth` → `(labelhash("chonks"), true, 123, 2)`
    ///
    ///         Reverts `DNSDecodingFailed` if the name is malformed.
    ///
    /// @param name The DNS-encoded name.
    ///
    /// @return labelHash The labelhash of the collection label, or null if none.
    /// @return hasToken True if the name contains a token.
    /// @return token The token ID.
    /// @return labelCount The number of labels in the name.
    function parseName(bytes memory name)
        public
        pure
        returns (bytes32 labelHash, bool hasToken, uint256 token, uint256 labelCount)
    {
        uint256[] memory v = NameCoder.labelOffsets(name, 0); // validates
        labelCount = v.length;
        if (labelCount == 0) return (labelHash, hasToken, token, labelCount);
        uint256 start = v[0] + 1;
        uint256 end = start + uint8(name[v[0]]);
        (hasToken, token) = _parseNumber(name, start, end);
        if (hasToken) {
            // <token>.<label>.*
            if (labelCount == 1) return (labelHash, hasToken, token, labelCount);
            start = v[1] + 1;
            end = start + uint8(name[v[1]]);
        } else {
            // <label><token>.* or <label>-<token>.*
            uint256 cut = end;
            while (cut > start && _isDigit(uint8(name[cut - 1]))) --cut;
            (hasToken, token) = _parseNumber(name, cut, end);
            if (hasToken) {
                end = cut;
                if (end > start && name[end - 1] == "-") --end;
            }
        }
        assembly {
            labelHash := keccak256(add(add(name, 32), start), sub(end, start))
        }
    }

    /// @notice Find the holder of `token` in `nft`.
    ///         If the holder is an ERC-721 wrapper that also has `token`, the wrapper's holder is used instead.
    ///         EIP-7702 delegated accounts are treated as EOAs.
    ///
    /// @return target The contract that `holder` holds `token` in, either `nft` or a wrapper.
    /// @return holder The holder, or null if not found.
    function holderOf(address nft, uint256 token) public view returns (address target, address holder) {
        if (nft == address(0)) return (target, holder);
        target = nft;
        holder = _callAddress(
            nft,
            nft == CRYPTO_PUNKS ? ICryptoPunks.punkIndexToAddress.selector : IERC721Like.ownerOf.selector,
            token,
            gasleft()
        );
        for (uint256 i; i < MAX_UNWRAP_DEPTH && _isContract(holder); ++i) {
            address next = _callAddress(holder, IERC721Like.ownerOf.selector, token, UNWRAP_GAS_LIMIT);
            if (next == address(0) || next == holder) break;
            (target, holder) = (holder, next);
        }
    }

    /// @notice Get the ENSIP-12 avatar of `token` in `nft`, or empty if it has no holder.
    function avatarOf(address nft, uint256 token) public view returns (string memory) {
        (address target, address holder) = holderOf(nft, token);
        if (holder == address(0)) return "";
        if (target == CRYPTO_PUNKS) {
            // "data:image/svg+xml;utf8,<svg ... fill="#..."/>" is not a valid URI: "#" starts the fragment
            bytes memory svg = _decodeBytes(
                _staticcall(CRYPTO_PUNKS_DATA, abi.encodeCall(ICryptoPunksData.punkImageSvg, (uint16(token))))
            );
            uint256 skip = bytes(PUNK_SVG_PREFIX).length;
            if (svg.length < skip || keccak256(bytes(PUNK_SVG_PREFIX)) != _keccak(svg, 0, skip)) return "";
            return string.concat("data:image/svg+xml;base64,", _base64(svg, skip));
        }
        return string.concat("eip155:", _toDecimal(block.chainid), "/erc721:0x", _toHex(target), "/", _toDecimal(token));
    }

    /// @notice Get the verified primary name of `account`, or empty if none.
    function primaryNameOf(address account) public view returns (string memory name) {
        if (address(ROOT) == address(0) || account == address(0)) return "";
        bytes memory dns = abi.encodePacked(uint8(40), _toHex(account), "\x04addr\x07reverse\x00");
        (, address resolver, bytes32 node,) = LibResolution.findResolver(ROOT, dns, 0);
        name = _decodeString(_resolveWith(resolver, dns, abi.encodeCall(INameResolver.name, (node))));
        if (!_isEncodable(bytes(name))) return "";
        // forward verification
        dns = NameCoder.encode(name);
        (, resolver, node,) = LibResolution.findResolver(ROOT, dns, 0);
        bytes memory v = _resolveWith(resolver, dns, abi.encodeCall(IAddrResolver.addr, (node)));
        if (v.length < 32 || uint256(bytes32(v)) != uint160(account)) return "";
    }

    /// @inheritdoc IExtendedResolver
    function resolve(bytes calldata name, bytes calldata data) external view returns (bytes memory) {
        bytes4 selector = bytes4(data);
        if (selector == IMulticallable.multicall.selector) {
            bytes[] memory calls = abi.decode(data[4:], (bytes[]));
            for (uint256 i; i < calls.length; ++i) {
                (bool ok, bytes memory v) =
                    address(this).staticcall(abi.encodeCall(IExtendedResolver.resolve, (name, calls[i])));
                calls[i] = ok ? abi.decode(v, (bytes)) : v; // failures are revert data
            }
            return abi.encode(calls);
        }
        (bytes32 labelHash, bool hasToken, uint256 token, uint256 labelCount) = parseName(name);
        address nft = nfts[labelHash];
        if (selector == IAddrResolver.addr.selector) {
            return abi.encode(_resolveAddress(nft, hasToken, token, labelCount));
        } else if (selector == IAddressResolver.addr.selector) {
            (, uint256 coinType) = abi.decode(data[4:], (bytes32, uint256));
            address a = coinType == 60 ? _resolveAddress(nft, hasToken, token, labelCount) : address(0);
            return abi.encode(a == address(0) ? new bytes(0) : abi.encodePacked(a));
        } else if (selector == ITextResolver.text.selector) {
            (, string memory key) = abi.decode(data[4:], (bytes32, string));
            return abi.encode(_resolveText(nft, hasToken, token, keccak256(bytes(key))));
        } else if (selector == IContentHashResolver.contenthash.selector) {
            return abi.encode(new bytes(0));
        }
        revert UnsupportedResolverProfile(selector);
    }

    function _resolveAddress(address nft, bool hasToken, uint256 token, uint256 labelCount)
        internal
        view
        returns (address)
    {
        if (hasToken) {
            (, address holder) = holderOf(nft, token);
            return holder;
        } else if (nft != address(0)) {
            return nft;
        } else if (labelCount == 2) {
            return address(this);
        } else {
            return address(0);
        }
    }

    function _resolveText(address nft, bool hasToken, uint256 token, bytes32 keyHash)
        internal
        view
        returns (string memory)
    {
        if (nft == address(0)) return "";
        if (keyHash == keccak256("avatar")) {
            if (hasToken) return avatarOf(nft, token);
        } else if (keyHash == keccak256("url")) {
            if (hasToken) return _decodeString(_staticcall(nft, abi.encodeCall(IERC721Like.tokenURI, (token))));
        } else if (keyHash == keccak256("description")) {
            return _decodeString(_staticcall(nft, abi.encodeCall(IERC721Like.name, ())));
        } else if (keyHash == keccak256("name")) {
            if (hasToken) {
                (, address holder) = holderOf(nft, token);
                return primaryNameOf(holder);
            }
            return primaryNameOf(nft);
        }
        return "";
    }

    ////////////////////////////////////////////////////////////////////////
    // Utils
    ////////////////////////////////////////////////////////////////////////

    /// @dev True if `a` has code and is not an EIP-7702 delegated account.
    function _isContract(address a) internal view returns (bool ret) {
        assembly ("memory-safe") {
            let n := extcodesize(a)
            ret := iszero(iszero(n))
            if eq(n, 23) {
                extcodecopy(a, 0, 0, 3)
                ret := iszero(eq(shr(232, mload(0)), 0xef0100))
            }
        }
    }

    /// @dev Call `target.selector(arg)` and decode an address, or null if the call failed or returned junk.
    function _callAddress(address target, bytes4 selector, uint256 arg, uint256 gasLimit)
        internal
        view
        returns (address ret)
    {
        assembly ("memory-safe") {
            mstore(0, selector)
            mstore(4, arg)
            let ok := staticcall(gasLimit, target, 0, 36, 0, 32)
            let v := mload(0)
            if and(and(ok, gt(returndatasize(), 31)), iszero(shr(160, v))) { ret := v }
        }
    }

    /// @dev Staticcall `target` and return its output, or empty if the call failed.
    function _staticcall(address target, bytes memory data) internal view returns (bytes memory v) {
        bool ok;
        (ok, v) = target.staticcall(data);
        if (!ok) v = "";
    }

    /// @dev Call a resolver with ENSIP-10 semantics and return the raw result, or empty if it failed.
    function _resolveWith(address resolver, bytes memory name, bytes memory data) internal view returns (bytes memory) {
        if (resolver == address(0)) return "";
        if (LibIntrospection.supportsInterface(resolver, type(IExtendedResolver).interfaceId)) {
            return _decodeBytes(_staticcall(resolver, abi.encodeCall(IExtendedResolver.resolve, (name, data))));
        }
        return _staticcall(resolver, data);
    }

    /// @dev Decode ABI-encoded `bytes`, or empty if malformed.
    function _decodeBytes(bytes memory v) internal pure returns (bytes memory ret) {
        if (v.length < 64) return ret;
        uint256 off;
        assembly {
            off := mload(add(v, 32))
        }
        if (off > v.length - 32) return ret;
        uint256 len;
        assembly {
            len := mload(add(add(v, 32), off))
        }
        if (len > v.length - 32 - off) return ret;
        ret = new bytes(len);
        assembly {
            mcopy(add(ret, 32), add(add(v, 64), off), len)
        }
    }

    /// @dev Decode ABI-encoded `string`, or empty if malformed.
    function _decodeString(bytes memory v) internal pure returns (string memory) {
        return string(_decodeBytes(v));
    }

    /// @dev Parse `name[start:end]` as a base-10 integer.
    ///      Fails if empty, not all digits, or overflows.
    function _parseNumber(bytes memory name, uint256 start, uint256 end) internal pure returns (bool, uint256 n) {
        if (start == end) return (false, 0);
        for (uint256 i = start; i < end; ++i) {
            uint8 ch = uint8(name[i]);
            if (!_isDigit(ch)) return (false, 0);
            uint256 d = ch - 0x30;
            if (n > (type(uint256).max - d) / 10) return (false, 0);
            n = n * 10 + d;
        }
        return (true, n);
    }

    function _isDigit(uint8 ch) internal pure returns (bool) {
        return ch >= 0x30 && ch <= 0x39;
    }

    /// @dev True if `NameCoder.encode(name)` won't revert and `name` is not empty.
    function _isEncodable(bytes memory name) internal pure returns (bool) {
        uint256 n = name.length;
        uint256 start;
        for (uint256 i; i <= n; ++i) {
            if (i == n || name[i] == ".") {
                uint256 size = i - start;
                if (size == 0 || size > 255) return false;
                start = i + 1;
            }
        }
        return true;
    }

    /// @dev Lowercase hex without the `0x` prefix.
    function _toHex(address a) internal pure returns (string memory s) {
        bytes memory v = new bytes(40);
        uint256 x = uint160(a);
        for (uint256 i = 40; i > 0; x >>= 4) {
            v[--i] = bytes16("0123456789abcdef")[x & 15];
        }
        return string(v);
    }

    function _keccak(bytes memory v, uint256 start, uint256 end) internal pure returns (bytes32 h) {
        assembly {
            h := keccak256(add(add(v, 32), start), sub(end, start))
        }
    }

    /// @dev Base64-encode `v[start:]` with padding.
    ///      Modified from OpenZeppelin `Base64.encode()`.
    function _base64(bytes memory v, uint256 start) internal pure returns (string memory ret) {
        uint256 len = v.length - start;
        ret = new string(4 * ((len + 2) / 3));
        string memory table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        assembly ("memory-safe") {
            let tablePtr := add(table, 1)
            let dst := add(ret, 32)
            let src := add(v, start) // reads the 3 bytes ending at src + 32
            let end := add(src, len)
            let after := add(end, 32) // the final group may read up to 2 bytes past the end
            let afterCache := mload(after)
            mstore(after, 0)
            for {} lt(src, end) {} {
                src := add(src, 3)
                let input := mload(src)
                mstore8(dst, mload(add(tablePtr, and(shr(18, input), 0x3f))))
                mstore8(add(dst, 1), mload(add(tablePtr, and(shr(12, input), 0x3f))))
                mstore8(add(dst, 2), mload(add(tablePtr, and(shr(6, input), 0x3f))))
                mstore8(add(dst, 3), mload(add(tablePtr, and(input, 0x3f))))
                dst := add(dst, 4)
            }
            mstore(after, afterCache)
            switch mod(len, 3)
            case 1 {
                mstore8(sub(dst, 1), 0x3d)
                mstore8(sub(dst, 2), 0x3d)
            }
            case 2 { mstore8(sub(dst, 1), 0x3d) }
        }
    }

    function _toDecimal(uint256 x) internal pure returns (string memory) {
        uint256 len = 1;
        for (uint256 t = x; t >= 10; t /= 10) ++len;
        bytes memory v = new bytes(len);
        for (uint256 i = len; i > 0; x /= 10) {
            v[--i] = bytes1(uint8(0x30 + (x % 10)));
        }
        return string(v);
    }
}
