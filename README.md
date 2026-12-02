# nft-resolver

On-chain ENS [Wildcard](https://docs.ens.domains/ensip/10) NFT Owner-tracking Resolver Contract

## [NFTResolver.sol](./src/NFTResolver.sol)

Mainnet Deployment: [`0x777d6040BF55F18e1d3A18E17AACF1f9c23a4ee7`](https://etherscan.io/address/0x777d6040BF55F18e1d3A18E17AACF1f9c23a4ee7) ⭐️ — [v1](./deployments/1/NFTResolver/v1.json)
* Deployment Gas: [2.05m](https://etherscan.io/tx/0xcfd925af482e1f0286fd20ae2162c1f808c7f167adbd84e4669d739847525f9e)

The owner registers an NFT collection under a label, e.g. `chonks`. The rest of the name is ignored, so any name can use this resolver:

| Name | Resolves to |
| --- | --- |
| `chonks.*` | the collection |
| `123.chonks.*` | holder of token #123 |
| `chonks123.*` | holder of token #123 |
| `chonks-123.*` | holder of token #123 |
| any other 2LD, e.g. `nft.eth`, `nope123.eth` | this resolver |

| Record | Value |
| --- | --- |
| `addr()`, `addr(60)` | the address above |
| `text("avatar")` | [ENSIP-12](https://docs.ens.domains/ensip/12) avatar: `eip155:1/erc721:<nft>/<token>`, or the on-chain SVG for CryptoPunks as `data:image/svg+xml;base64,...` |
| `text("url")` | `tokenURI(token)` |
| `text("description")` | `name()` of the collection |
| `text("name")` | primary name of the holder (or collection) from the [UniversalResolver](https://docs.ens.domains/resolvers/universal) `reverse(addr, 60)`, or empty if that fails (e.g. offchain names) |

Other profiles revert `UnsupportedResolverProfile(bytes4)`.

### Holders

* CryptoPunks use `punkIndexToAddress()`; everything else uses ERC-721 `ownerOf()`.
* If the holder is a wrapper contract that also has `ownerOf(token)`, the wrapper's holder is used instead, up to 4 levels deep. Each probe is limited to 100k gas.
* [EIP-7702](https://eips.ethereum.org/EIPS/eip-7702) delegated accounts are treated as EOAs and are never unwrapped.

### Registry

* `setNFT(label, nft)` / `setNFTs(labels, nfts)`: owner only. Use `address(0)` to unregister.
* A label must be 1–255 bytes and can't end in a digit or hyphen, so `<label><token>` isn't ambiguous.
* `nftOf(label)`, `nfts(labelhash)`
* Ownership is [EIP-173](https://eips.ethereum.org/EIPS/eip-173): `owner()`, `transferOwnership()`.

## Legacy Deployment

[0x56942dd93A6778F4331994A1e5b2f59613DE1387](https://etherscan.io/address/0x56942dd93a6778f4331994a1e5b2f59613de1387) — [Additional Information](https://discuss.ens.domains/t/nftresolver-on-chain-wildcard-nft-owner-tracking-resolver/17073)

### Known Bugs (fixed in v1)

1. `2023-05-29` — if a name matches an NFT registration and the name uses this resolver directly, e.g. `chonks` &rarr; `0xE68d1aEeE2C17E43A955103DaB5E341eE439f55c` for `chonks.eth`, `addr()` [incorrectly returns the address of the resolver itself](https://twitter.com/adraffy/status/1663313066866651136) instead of the NFT.
1. `while (owner.code.length > 0)` tries to unwrap every holder with code. For an EIP-7702 account whose delegate answers `ownerOf()` with itself, the loop never ends and resolution runs out of gas. An `ownerOf()` that returns junk or consumes all gas also breaks resolution.
1. The avatar was `eip155:1/erc1155:<nft>/0x<hex token>` for ERC-721 tokens.
1. The CryptoPunks avatar was the raw `data:image/svg+xml;utf8,<svg ... fill="#...">` from the punks data contract, which is not a valid URI: `#` starts the fragment, so the image is cut off at the first color.

### Registrations

Extracted from the legacy `NFTRegistered` events and registered on v1. Also in [registrations.json](./registrations.json).

| Label | Collection | Address |
| --- | --- | --- |
| `moo` | Good Morning Cafe | [`0xE43D741e21d8Bf30545A88c46e4FF5681518eBad`](https://etherscan.io/address/0xE43D741e21d8Bf30545A88c46e4FF5681518eBad) |
| `keek` | Good Morning Cafe: Keekusaurs | [`0x01298589d7c2bD82f54Ca84060d58967772123F2`](https://etherscan.io/address/0x01298589d7c2bD82f54Ca84060d58967772123F2) |
| `chonk` | Chonk Society | [`0xE68d1aEeE2C17E43A955103DaB5E341eE439f55c`](https://etherscan.io/address/0xE68d1aEeE2C17E43A955103DaB5E341eE439f55c) |
| `cozy` | Cozy Penguin | [`0x63d48Ed3f50aBA950c17e37CA03356CCd6b6a280`](https://etherscan.io/address/0x63d48Ed3f50aBA950c17e37CA03356CCd6b6a280) |
| `cc` | Cool Cats | [`0x1A92f7381B9F03921564a437210bB9396471050C`](https://etherscan.io/address/0x1A92f7381B9F03921564a437210bB9396471050C) |
| `azuki` | Azuki | [`0xED5AF388653567Af2F388E6224dC7C4b3241C544`](https://etherscan.io/address/0xED5AF388653567Af2F388E6224dC7C4b3241C544) |
| `doodle` | Doodles | [`0x8a90CAb2b38dba80c64b7734e58Ee1dB38B8992e`](https://etherscan.io/address/0x8a90CAb2b38dba80c64b7734e58Ee1dB38B8992e) |
| `chonks` | Chonk Society | [`0xE68d1aEeE2C17E43A955103DaB5E341eE439f55c`](https://etherscan.io/address/0xE68d1aEeE2C17E43A955103DaB5E341eE439f55c) |
| `bayc` | BoredApeYachtClub | [`0xBC4CA0EdA7647A8aB7C2061c2E118A18a936f13D`](https://etherscan.io/address/0xBC4CA0EdA7647A8aB7C2061c2E118A18a936f13D) |
| `nfs` | Non-Fungible Soup | [`0xdc8bEd466ee117Ebff8Ee84896d6aCd42170d4bB`](https://etherscan.io/address/0xdc8bEd466ee117Ebff8Ee84896d6aCd42170d4bB) |
| `punk` | CRYPTOPUNKS | [`0xb47e3cd837dDF8e4c57F05d70Ab865de6e193BBB`](https://etherscan.io/address/0xb47e3cd837dDF8e4c57F05d70Ab865de6e193BBB) |
| `noun` | Nouns | [`0x9C8fF314C9Bc7F6e59A9d9225Fb22946427eDC03`](https://etherscan.io/address/0x9C8fF314C9Bc7F6e59A9d9225Fb22946427eDC03) |
| `ue` | Unemployables | [`0xE0Be388Ab81c47B0f098D2030a1c9Ef190691a8A`](https://etherscan.io/address/0xE0Be388Ab81c47B0f098D2030a1c9Ef190691a8A) |
| `seizon` | Seizon | [`0xA6Cd272874Ee7C872Eb66801Eff62784C0b13285`](https://etherscan.io/address/0xA6Cd272874Ee7C872Eb66801Eff62784C0b13285) |
| `chonksociety` | Chonk Society | [`0xE68d1aEeE2C17E43A955103DaB5E341eE439f55c`](https://etherscan.io/address/0xE68d1aEeE2C17E43A955103DaB5E341eE439f55c) |
| `frens` | frENS | [`0x02e9b2389156Ee8Ed963B1341A69d5F54AdA4D82`](https://etherscan.io/address/0x02e9b2389156Ee8Ed963B1341A69d5F54AdA4D82) |
| `totem` | NFTotem | [`0x2f7BA9643E8083152dF22e0a477C7112D532837D`](https://etherscan.io/address/0x2f7BA9643E8083152dF22e0a477C7112D532837D) |
| `flore` | The Florentines | [`0x31bbc8Af58717059A356fdeF3d4B04160906FEB1`](https://etherscan.io/address/0x31bbc8Af58717059A356fdeF3d4B04160906FEB1) |

To register them on a new deployment:

```sh
cast send $RESOLVER "setNFTs(string[],address[])" \
	"[$(jq -r 'keys_unsorted|join(",")' registrations.json)]" \
	"[$(jq -r '[.[]]|join(",")' registrations.json)]"
```

## Development

```sh
forge build
forge test                                    # unit tests
MAINNET_RPC_URL=<rpc> forge test --mc Fork    # mainnet fork tests
```
