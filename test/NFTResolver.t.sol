// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {
    NameCoder,
    IERC165,
    IExtendedResolver,
    IAddrResolver,
    IAddressResolver,
    ITextResolver,
    IContentHashResolver,
    UNIVERSAL_RESOLVER,
    INameResolver
} from "ens-std/ENS.sol";
import {NFTResolver} from "../src/NFTResolver.sol";
import {Ownable} from "../src/Ownable.sol";
import {MockERC721, SelfOwner, GasBurner, Silent, Junk, MockUniversalResolver} from "./mocks.sol";

contract NFTResolverTest is Test {
    NFTResolver resolver;
    MockERC721 chonks;

    address constant HOLDER = address(0x1234);

    function setUp() external {
        resolver = new NFTResolver();
        chonks = new MockERC721("Chonk Society");
        resolver.setNFT("chonks", address(chonks));
        chonks.mint(HOLDER, 123);
    }

    ////////////////////////////////////////////////////////////////////////
    // Helpers
    ////////////////////////////////////////////////////////////////////////

    function _resolve(string memory name, bytes memory data) internal view returns (bytes memory) {
        return resolver.resolve(NameCoder.encode(name), data);
    }

    function _addr(string memory name) internal view returns (address) {
        return abi.decode(_resolve(name, abi.encodeCall(IAddrResolver.addr, (bytes32(0)))), (address));
    }

    function _addr(string memory name, uint256 coinType) internal view returns (bytes memory) {
        return abi.decode(_resolve(name, abi.encodeCall(IAddressResolver.addr, (bytes32(0), coinType))), (bytes));
    }

    function _text(string memory name, string memory key) internal view returns (string memory) {
        return abi.decode(_resolve(name, abi.encodeCall(ITextResolver.text, (bytes32(0), key))), (string));
    }

    ////////////////////////////////////////////////////////////////////////
    // Ownable
    ////////////////////////////////////////////////////////////////////////

    function test_owner() external view {
        assertEq(resolver.owner(), address(this));
    }

    function test_transferOwnership() external {
        address other = makeAddr("other");
        vm.expectEmit(address(resolver));
        emit Ownable.OwnershipTransferred(address(this), other);
        resolver.transferOwnership(other);
        assertEq(resolver.owner(), other);
        vm.expectRevert(Ownable.Unauthorized.selector);
        resolver.setNFT("abc", address(chonks));
    }

    function test_onlyOwner() external {
        vm.startPrank(makeAddr("other"));
        vm.expectRevert(Ownable.Unauthorized.selector);
        resolver.setNFT("abc", address(chonks));
        vm.expectRevert(Ownable.Unauthorized.selector);
        resolver.setNFTs(new string[](0), new address[](0));
        vm.expectRevert(Ownable.Unauthorized.selector);
        resolver.transferOwnership(address(1));
        vm.stopPrank();
    }

    function test_renounceOwnership() external {
        resolver.transferOwnership(address(0));
        vm.expectRevert(Ownable.Unauthorized.selector);
        resolver.setNFT("abc", address(chonks));
    }

    ////////////////////////////////////////////////////////////////////////
    // Introspection
    ////////////////////////////////////////////////////////////////////////

    function test_supportsInterface() external view {
        assertTrue(resolver.supportsInterface(type(IERC165).interfaceId));
        assertTrue(resolver.supportsInterface(type(IExtendedResolver).interfaceId));
        assertTrue(resolver.supportsInterface(0x7f5828d0)); // EIP-173
        assertFalse(resolver.supportsInterface(0xffffffff));
        assertFalse(resolver.supportsInterface(type(IAddrResolver).interfaceId));
    }

    ////////////////////////////////////////////////////////////////////////
    // Registry
    ////////////////////////////////////////////////////////////////////////

    function test_setNFT() external {
        vm.expectEmit(address(resolver));
        emit NFTResolver.NFTRegistered(address(chonks), "chonk");
        resolver.setNFT("chonk", address(chonks));
        assertEq(resolver.nftOf("chonk"), address(chonks));
        assertEq(resolver.nfts(keccak256("chonk")), address(chonks));
    }

    function test_setNFT_unregister() external {
        resolver.setNFT("chonks", address(0));
        assertEq(resolver.nftOf("chonks"), address(0));
        resolver.setNFT("whatever123", address(0)); // any label can be cleared
    }

    function test_setNFT_overwrite() external {
        MockERC721 other = new MockERC721("Other");
        resolver.setNFT("chonks", address(other));
        assertEq(resolver.nftOf("chonks"), address(other));
    }

    function test_setNFT_invalidLabel() external {
        string[6] memory labels = ["", "chonks1", "chonks-", "123", "a-", "x9"];
        for (uint256 i; i < labels.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(NFTResolver.InvalidLabel.selector, labels[i]));
            resolver.setNFT(labels[i], address(chonks));
        }
        vm.expectRevert();
        resolver.setNFT(string(new bytes(256)), address(chonks));
    }

    function test_isValidLabel() external view {
        assertTrue(resolver.isValidLabel("a"));
        assertTrue(resolver.isValidLabel("0xmons")); // leading digits are fine
        assertTrue(resolver.isValidLabel("a-b"));
        assertTrue(resolver.isValidLabel(string(new bytes(255))));
        assertFalse(resolver.isValidLabel(""));
        assertFalse(resolver.isValidLabel("a1"));
        assertFalse(resolver.isValidLabel("a-"));
        assertFalse(resolver.isValidLabel(string(new bytes(256))));
    }

    function test_setNFT_notContract() external {
        vm.expectRevert(abi.encodeWithSelector(NFTResolver.InvalidNFT.selector, HOLDER));
        resolver.setNFT("abc", HOLDER);
    }

    function test_setNFT_delegatedAccountIsNotContract() external {
        (address eoa, uint256 pk) = makeAddrAndKey("eoa");
        vm.signAndAttachDelegation(address(chonks), pk);
        assertGt(eoa.code.length, 0);
        vm.expectRevert(abi.encodeWithSelector(NFTResolver.InvalidNFT.selector, eoa));
        resolver.setNFT("abc", eoa);
    }

    function test_setNFTs() external {
        MockERC721 other = new MockERC721("Other");
        string[] memory labels = new string[](2);
        address[] memory nfts = new address[](2);
        (labels[0], nfts[0]) = ("a", address(chonks));
        (labels[1], nfts[1]) = ("b", address(other));
        resolver.setNFTs(labels, nfts);
        assertEq(resolver.nftOf("a"), address(chonks));
        assertEq(resolver.nftOf("b"), address(other));
    }

    function test_setNFTs_lengthMismatch() external {
        vm.expectRevert(NFTResolver.LengthMismatch.selector);
        resolver.setNFTs(new string[](1), new address[](2));
    }

    ////////////////////////////////////////////////////////////////////////
    // Parsing
    ////////////////////////////////////////////////////////////////////////

    function _assertParse(string memory name, address nft, bool hasToken, uint256 token, bool isSelf) internal view {
        (address nft_, bool hasToken_, uint256 token_, bool isSelf_) = resolver.parseName(NameCoder.encode(name));
        assertEq(nft_, nft, string.concat(name, ": nft"));
        assertEq(hasToken_, hasToken, string.concat(name, ": hasToken"));
        assertEq(token_, token, string.concat(name, ": token"));
        assertEq(isSelf_, isSelf, string.concat(name, ": isSelf"));
    }

    function test_parseName() external view {
        _assertParse("chonks.eth", address(chonks), false, 0, false);
        _assertParse("chonks.nft.eth", address(chonks), false, 0, false);
        _assertParse("chonks", address(chonks), false, 0, false);
        _assertParse("123.chonks.eth", address(chonks), true, 123, false);
        _assertParse("chonks123.eth", address(chonks), true, 123, false);
        _assertParse("chonks-123.eth", address(chonks), true, 123, false);
    }

    function test_parseName_unregistered() external view {
        _assertParse("nope.eth", address(0), false, 0, true);
        _assertParse("nope123.eth", address(0), false, 0, true);
        _assertParse("123.eth", address(0), false, 0, true);
        _assertParse("nope.nft.eth", address(0), false, 0, false);
        _assertParse("123.nope.eth", address(0), false, 0, false);
        _assertParse("123", address(0), false, 0, false);
        _assertParse("eth", address(0), false, 0, false);
        _assertParse("a.b.c.d", address(0), false, 0, false);
        (address nft, bool hasToken,, bool isSelf) = resolver.parseName(hex"00");
        assertEq(nft, address(0));
        assertFalse(hasToken);
        assertFalse(isSelf);
    }

    function test_parseName_malformed() external {
        vm.expectRevert();
        resolver.parseName(hex"0561626300"); // length overflows
        vm.expectRevert();
        resolver.parseName(hex"03616263"); // no terminator
        vm.expectRevert();
        resolver.parseName("");
    }

    ////////////////////////////////////////////////////////////////////////
    // addr()
    ////////////////////////////////////////////////////////////////////////

    function test_addr_collection() external view {
        assertEq(_addr("chonks.nft.eth"), address(chonks));
        assertEq(_addr("chonks.anything.else.eth"), address(chonks));
    }

    /// @dev Mainnet bug: `chonks.eth` resolved to the resolver instead of the collection.
    function test_addr_registered2LD() external view {
        assertEq(_addr("chonks.eth"), address(chonks));
        assertEq(_addr("chonks.eth", 60), abi.encodePacked(address(chonks)));
    }

    function test_addr_unregistered2LD() external view {
        assertEq(_addr("nft.eth"), address(resolver));
        assertEq(_addr("nft.eth", 60), abi.encodePacked(address(resolver)));
        assertEq(_addr("nft.box"), address(resolver));
        assertEq(_addr("nft123.eth"), address(resolver));
        assertEq(_addr("123.eth"), address(resolver));
    }

    function test_addr_unregistered() external view {
        assertEq(_addr("eth"), address(0));
        assertEq(_addr("nope.nft.eth"), address(0));
        assertEq(_addr("123.nope.eth"), address(0));
        assertEq(_addr("nope123.nft.eth"), address(0));
        assertEq(_addr("nope.eth", 0), "");
        assertEq(_addr("nope.nft.eth", 60), "");
    }

    function test_addr_holder() external view {
        assertEq(_addr("123.chonks.nft.eth"), HOLDER);
        assertEq(_addr("chonks123.nft.eth"), HOLDER);
        assertEq(_addr("chonks-123.nft.eth"), HOLDER);
        assertEq(_addr("chonks123.eth"), HOLDER);
        assertEq(_addr("chonks-0123.eth"), HOLDER);
        assertEq(_addr("chonks123.eth", 60), abi.encodePacked(HOLDER));
    }

    function test_addr_unminted() external view {
        assertEq(_addr("999.chonks.eth"), address(0));
        assertEq(_addr("chonks999.eth", 60), "");
    }

    function test_addr_otherCoinType() external view {
        assertEq(_addr("chonks123.eth", 0), "");
        assertEq(_addr("chonks.eth", 0x80000000), "");
    }

    ////////////////////////////////////////////////////////////////////////
    // Holders
    ////////////////////////////////////////////////////////////////////////

    function test_holderOf_wrapped() external {
        MockERC721 wrapper = new MockERC721("Wrapped");
        MockERC721 wrapper2 = new MockERC721("Wrapped Wrapped");
        chonks.mint(address(wrapper), 1);
        wrapper.mint(address(wrapper2), 1);
        wrapper2.mint(HOLDER, 1);
        (address target, address holder) = resolver.holderOf(address(chonks), 1);
        assertEq(target, address(wrapper2));
        assertEq(holder, HOLDER);
        assertEq(_addr("chonks1.eth"), HOLDER);
    }

    function test_holderOf_contractHolder() external {
        address safe = address(new Silent());
        chonks.mint(safe, 1);
        (address target, address holder) = resolver.holderOf(address(chonks), 1);
        assertEq(target, address(chonks));
        assertEq(holder, safe);
    }

    function test_holderOf_selfOwner() external {
        address self = address(new SelfOwner());
        chonks.mint(self, 1);
        (address target, address holder) = resolver.holderOf(address(chonks), 1);
        assertEq(target, address(chonks));
        assertEq(holder, self);
    }

    function test_holderOf_cycle() external {
        MockERC721 a = new MockERC721("A");
        MockERC721 b = new MockERC721("B");
        chonks.mint(address(a), 1);
        a.mint(address(b), 1);
        b.mint(address(a), 1);
        (, address holder) = resolver.holderOf(address(chonks), 1);
        assertTrue(holder == address(a) || holder == address(b));
    }

    function test_holderOf_gasBurner() external {
        address burner = address(new GasBurner());
        chonks.mint(burner, 1);
        uint256 g = gasleft();
        (, address holder) = resolver.holderOf(address(chonks), 1);
        assertEq(holder, burner);
        assertLt(g - gasleft(), 200_000);
    }

    function test_holderOf_junk() external {
        address junk = address(new Junk());
        chonks.mint(junk, 1);
        (, address holder) = resolver.holderOf(address(chonks), 1);
        assertEq(holder, junk);
        // collection that returns junk
        resolver.setNFT("junk", junk);
        assertEq(_addr("junk1.eth"), address(0));
    }

    /// @dev Mainnet bug: `while (owner.code.length > 0)` loops forever when the holder is an
    ///      EIP-7702 account whose delegate answers `ownerOf()` with itself.
    function test_holderOf_delegatedAccount() external {
        (address eoa, uint256 pk) = makeAddrAndKey("eoa");
        vm.signAndAttachDelegation(address(new SelfOwner()), pk);
        assertEq(eoa.code.length, 23);
        chonks.mint(eoa, 1);
        (address target, address holder) = resolver.holderOf(address(chonks), 1);
        assertEq(target, address(chonks));
        assertEq(holder, eoa);
        assertEq(_addr("chonks1.eth"), eoa);
    }

    /// @dev The mainnet holder loop, for comparison.
    function legacyHolderOf(address nft, uint256 token) external view returns (address owner) {
        owner = MockERC721(nft).ownerOf(token);
        while (owner.code.length > 0) {
            try MockERC721(owner).ownerOf(token) returns (address ret) {
                owner = ret;
            } catch {
                break;
            }
        }
    }

    function test_legacyHolderOf_delegatedAccount_outOfGas() external {
        (address eoa, uint256 pk) = makeAddrAndKey("eoa");
        vm.signAndAttachDelegation(address(new SelfOwner()), pk);
        chonks.mint(eoa, 1);
        (bool ok,) = address(this).call{gas: 10_000_000}(abi.encodeCall(this.legacyHolderOf, (address(chonks), 1)));
        assertFalse(ok);
    }

    /// @dev Even if the delegate is an ERC-721, a delegated account is never unwrapped.
    function test_holderOf_delegatedAccountToERC721() external {
        (address eoa, uint256 pk) = makeAddrAndKey("eoa");
        vm.signAndAttachDelegation(address(chonks), pk);
        chonks.mint(eoa, 1);
        (address target, address holder) = resolver.holderOf(address(chonks), 1);
        assertEq(target, address(chonks));
        assertEq(holder, eoa);
    }

    function test_holderOf_null() external view {
        (address target, address holder) = resolver.holderOf(address(0), 1);
        assertEq(target, address(0));
        assertEq(holder, address(0));
    }

    ////////////////////////////////////////////////////////////////////////
    // text()
    ////////////////////////////////////////////////////////////////////////

    function test_text_avatar() external view {
        assertEq(
            _text("chonks123.eth", "avatar"),
            string.concat("eip155:31337/erc721:", vm.toLowercase(vm.toString(address(chonks))), "/123")
        );
        assertEq(_text("chonks.eth", "avatar"), "");
        assertEq(_text("chonks999.eth", "avatar"), "");
    }

    function test_text_avatar_wrapped() external {
        MockERC721 wrapper = new MockERC721("Wrapped");
        chonks.mint(address(wrapper), 1);
        wrapper.mint(HOLDER, 1);
        assertEq(
            _text("chonks1.eth", "avatar"),
            string.concat("eip155:31337/erc721:", vm.toLowercase(vm.toString(address(wrapper))), "/1")
        );
    }

    function test_text_url() external view {
        assertEq(_text("chonks123.eth", "url"), "https://example.com/123");
        assertEq(_text("chonks999.eth", "url"), "");
        assertEq(_text("chonks.eth", "url"), "");
    }

    function test_text_description() external view {
        assertEq(_text("chonks.eth", "description"), "Chonk Society");
        assertEq(_text("chonks123.eth", "description"), "Chonk Society");
        assertEq(_text("nope.eth", "description"), "");
    }

    /// @dev No holder, so the registry is never called (there is none on this chain).
    function test_text_name_noHolder() external view {
        assertEq(_text("chonks999.eth", "name"), "");
    }

    function test_text_name() external {
        MockUniversalResolver ur = new MockUniversalResolver(HOLDER, "holder.eth");
        vm.etch(address(UNIVERSAL_RESOLVER), address(ur).code);
        // `primary` is a short storage string: copy its slot
        vm.store(address(UNIVERSAL_RESOLVER), 0, vm.load(address(ur), 0));
        assertEq(resolver.primaryNameOf(HOLDER), "holder.eth");
        assertEq(_text("chonks123.eth", "name"), "holder.eth");
        assertEq(_text("123.chonks.eth", "name"), "holder.eth");
        assertEq(_text("chonks.eth", "name"), ""); // collection has no name
        assertEq(resolver.primaryNameOf(address(0xbad)), ""); // reverts are empty
    }

    function test_text_name_noUniversalResolver() external view {
        assertEq(address(UNIVERSAL_RESOLVER).code.length, 0);
        assertEq(resolver.primaryNameOf(HOLDER), "");
        assertEq(_text("chonks123.eth", "name"), "");
    }

    function test_text_unknownKey() external view {
        assertEq(_text("chonks123.eth", "com.twitter"), "");
    }

    ////////////////////////////////////////////////////////////////////////
    // Other profiles
    ////////////////////////////////////////////////////////////////////////

    function test_contenthash_unsupported() external {
        vm.expectRevert(
            abi.encodeWithSelector(
                NFTResolver.UnsupportedResolverProfile.selector, IContentHashResolver.contenthash.selector
            )
        );
        _resolve("chonks.eth", abi.encodeCall(IContentHashResolver.contenthash, (0)));
    }

    function test_unsupportedProfile() external {
        bytes memory data = abi.encodeCall(INameResolver.name, (bytes32(0)));
        vm.expectRevert(
            abi.encodeWithSelector(NFTResolver.UnsupportedResolverProfile.selector, INameResolver.name.selector)
        );
        _resolve("chonks.eth", data);
    }

    function test_resolve_malformedName() external {
        vm.expectRevert(abi.encodeWithSelector(NameCoder.DNSDecodingFailed.selector, hex"03616263"));
        resolver.resolve(hex"03616263", abi.encodeCall(IAddrResolver.addr, (bytes32(0))));
    }
}

contract InternalTest is Test, NFTResolver {
    function _assertLabels(string memory name, string memory label, bool hasToken, uint256 token) internal pure {
        bytes memory dns = NameCoder.encode(name);
        (bytes32 labelHash_, bool hasToken_, uint256 token_) = _parseLabels(dns, NameCoder.labelOffsets(dns, 0));
        assertEq(labelHash_, keccak256(bytes(label)), string.concat(name, ": label"));
        assertEq(hasToken_, hasToken, string.concat(name, ": hasToken"));
        assertEq(token_, token, string.concat(name, ": token"));
    }

    function test_parseLabels() external pure {
        _assertLabels("chonks.eth", "chonks", false, 0);
        _assertLabels("chonks.nft.eth", "chonks", false, 0);
        _assertLabels("123.chonks.eth", "chonks", true, 123);
        _assertLabels("chonks123.eth", "chonks", true, 123);
        _assertLabels("chonks-123.eth", "chonks", true, 123);
        _assertLabels("chonks--123.eth", "chonks-", true, 123);
        _assertLabels("0.chonks", "chonks", true, 0);
        _assertLabels("chonks0", "chonks", true, 0);
        _assertLabels("chonks007.eth", "chonks", true, 7);
        _assertLabels("0xmons.eth", "0xmons", false, 0);
        _assertLabels("0xmons1.eth", "0xmons", true, 1);
        _assertLabels("a1b2.eth", "a1b", true, 2);
        _assertLabels("-5.eth", "", true, 5);
        _assertLabels("1.2.eth", "2", true, 1);
        _assertLabels(
            "115792089237316195423570985008687907853269984665640564039457584007913129639935.chonks",
            "chonks",
            true,
            type(uint256).max
        );
    }

    function test_parseLabels_tokenWithoutLabel() external pure {
        bytes memory dns = NameCoder.encode("123");
        (bytes32 labelHash, bool hasToken, uint256 token) = _parseLabels(dns, NameCoder.labelOffsets(dns, 0));
        assertEq(labelHash, bytes32(0));
        assertTrue(hasToken);
        assertEq(token, 123);
    }

    function test_parseLabels_overflow() external pure {
        // uint256.max + 1 is not a token
        string memory big = "115792089237316195423570985008687907853269984665640564039457584007913129639936";
        _assertLabels(string.concat(big, ".chonks"), big, false, 0);
        _assertLabels(string.concat("chonks", big, ".eth"), string.concat("chonks", big), false, 0);
    }

    function test_base64() external pure {
        assertEq(_base64("", 0), "");
        assertEq(_base64("f", 0), "Zg==");
        assertEq(_base64("fo", 0), "Zm8=");
        assertEq(_base64("foo", 0), "Zm9v");
        assertEq(_base64("xxfoob", 2), "Zm9vYg==");
    }

    function testFuzz_base64(bytes memory v, uint8 skip) external pure {
        uint256 start = skip % (v.length + 1);
        bytes memory tail = new bytes(v.length - start);
        for (uint256 i; i < tail.length; ++i) {
            tail[i] = v[start + i];
        }
        assertEq(_base64(v, start), vm.toBase64(tail));
    }

    /// @dev Dirty memory after the input must not leak into the last group.
    function testFuzz_base64_dirty(bytes memory v) external pure {
        string memory expected = vm.toBase64(v);
        bytes memory dirty = bytes.concat(v, bytes32(type(uint256).max));
        assembly {
            mstore(dirty, mload(v)) // shrink, leaving 0xff after the end
        }
        assertEq(_base64(dirty, 0), expected);
    }
}
