// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IRegistry, ENSV2_MAINNET, NameCoder, IAddrResolver, ITextResolver} from "ens-std/ENS.sol";
import {NFTResolver, ICryptoPunks, ICryptoPunksData} from "../src/NFTResolver.sol";

/// @dev The mainnet deployment: 0x56942dd93A6778F4331994A1e5b2f59613DE1387
interface ILegacyNFTResolver {
    function contractFor(string memory label) external view returns (address);
    function holderOf(address nft, uint256 token) external view returns (address target, address owner);
}

/// @dev Run with `MAINNET_RPC_URL=... forge test`.
contract NFTResolverForkTest is Test {
    ILegacyNFTResolver constant LEGACY = ILegacyNFTResolver(0x56942dd93A6778F4331994A1e5b2f59613DE1387);
    address constant CRYPTO_PUNKS = 0xb47e3cd837dDF8e4c57F05d70Ab865de6e193BBB;
    address constant CRYPTO_PUNKS_DATA = 0x16F5A35647D6F03D5D3da7b35409D65ba03aF3B2;
    address constant RAFFY = 0x51050ec063d393217B436747617aD1C2285Aeeee;

    NFTResolver resolver;
    string[] labels;
    address[] nfts;

    function setUp() external {
        string memory url = vm.envOr("MAINNET_RPC_URL", string(""));
        if (bytes(url).length == 0) {
            vm.skip(true, "MAINNET_RPC_URL not set");
            return;
        }
        vm.createSelectFork(url);
        resolver = new NFTResolver(IRegistry(address(0)));
        string memory json = vm.readFile("registrations.json");
        labels = vm.parseJsonKeys(json, "$");
        for (uint256 i; i < labels.length; ++i) {
            nfts.push(vm.parseJsonAddress(json, string.concat(".", labels[i])));
        }
        resolver.setNFTs(labels, nfts);
    }

    function _addr(string memory name) internal view returns (address) {
        return abi.decode(resolver.resolve(NameCoder.encode(name), abi.encodeCall(IAddrResolver.addr, (0))), (address));
    }

    function _text(string memory name, string memory key) internal view returns (string memory) {
        return
            abi.decode(resolver.resolve(NameCoder.encode(name), abi.encodeCall(ITextResolver.text, (0, key))), (string));
    }

    function test_root() external view {
        assertEq(address(resolver.ROOT()), address(ENSV2_MAINNET));
    }

    function test_registrations_matchLegacy() external view {
        assertEq(labels.length, 18);
        for (uint256 i; i < labels.length; ++i) {
            assertEq(resolver.nftOf(labels[i]), LEGACY.contractFor(labels[i]), labels[i]);
        }
    }

    function test_holders_matchLegacy() external view {
        for (uint256 i; i < labels.length; ++i) {
            for (uint256 token = 1; token <= 3; ++token) {
                (address target, address holder) = resolver.holderOf(nfts[i], token);
                try LEGACY.holderOf{gas: 5_000_000}(nfts[i], token) returns (address target0, address holder0) {
                    if (target0 == target) assertEq(holder, holder0, labels[i]);
                } catch {}
                assertEq(_addr(string.concat(labels[i], vm.toString(token), ".eth")), holder);
                assertEq(_addr(string.concat(vm.toString(token), ".", labels[i], ".nft.eth")), holder);
            }
        }
    }

    /// @dev Mainnet bug: `chonks.eth` resolved to the resolver instead of the collection.
    function test_chonks() external view {
        assertEq(_addr("chonks.eth"), 0xE68d1aEeE2C17E43A955103DaB5E341eE439f55c);
        assertEq(_text("chonks.eth", "description"), "Chonk Society");
    }

    function test_punk() external view {
        for (uint256 token; token < 100; ++token) {
            (address target, address holder) = resolver.holderOf(CRYPTO_PUNKS, token);
            if (target != CRYPTO_PUNKS) continue; // wrapped
            assertEq(holder, ICryptoPunks(CRYPTO_PUNKS).punkIndexToAddress(token));
            assertEq(_addr(string.concat("punk", vm.toString(token), ".eth")), holder);
            string memory svg = ICryptoPunksData(CRYPTO_PUNKS_DATA).punkImageSvg(uint16(token));
            string memory prefix = "data:image/svg+xml;utf8,";
            assertTrue(vm.contains(svg, prefix));
            assertTrue(vm.contains(svg, "#")); // why it must be encoded
            assertEq(
                _text(string.concat("punk", vm.toString(token), ".eth"), "avatar"),
                string.concat("data:image/svg+xml;base64,", vm.toBase64(bytes(vm.replace(svg, prefix, ""))))
            );
            return;
        }
        revert("no unwrapped punk");
    }

    function test_avatar() external view {
        (address target,) = resolver.holderOf(0xED5AF388653567Af2F388E6224dC7C4b3241C544, 1);
        assertEq(
            _text("azuki1.eth", "avatar"), string.concat("eip155:1/erc721:", vm.toLowercase(vm.toString(target)), "/1")
        );
    }

    function test_primaryName() external view {
        assertEq(resolver.primaryNameOf(RAFFY), "raffy.eth");
        assertEq(resolver.primaryNameOf(address(0xdead)), "");
        assertEq(resolver.primaryNameOf(address(0)), "");
    }

    function test_unregistered2LD() external view {
        assertEq(_addr("nft.eth"), address(resolver));
    }
}
