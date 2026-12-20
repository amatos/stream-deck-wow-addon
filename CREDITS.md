# Third-party credits

Stream Deck Bars uses the following third-party code. Thanks to their authors.

## LibEditMode — WoW addon

- **Author:** Adrian L Lange (p3lim)
- **Source:** <https://github.com/p3lim-wow/LibEditMode>
- **Version:** release 19, commit `b4816be444fec1160eac31d9a841f74636898acc`
- **License:** custom. See [addon/StreamDeckBars/Libs/LibEditMode/LICENSE.txt](addon/StreamDeckBars/Libs/LibEditMode/LICENSE.txt).
- **Location:** [`addon/StreamDeckBars/Libs/LibEditMode/`](addon/StreamDeckBars/Libs/LibEditMode)

**What we use it for.** Blizzard's Edit Mode has no public API for addon frames. LibEditMode adds the data strip to Edit Mode. With it, you can drag the strip to a new place and change its size from the strip's Edit Mode dialog. The addon loads it in namespaced mode (`namespaced.lua`), so it needs no LibStub and doesn't share a copy with other addons.

**How it's included.** The license lets an addon bundle LibEditMode only unmodified. Files may be removed but not changed. We bundle the runtime files (`LibEditMode.lua`, `namespaced.lua`, `pools.lua`, `embed.xml`, `widgets/`) and `LICENSE.txt`, exactly as released. We leave out its tests, tools, README and packaging files. The license also forbids using LibEditMode's name or its author's name to promote this addon.

To update it, copy the same files from a newer release tag without editing them. Then update the version above.

## CascLib — helper app

- **Author:** Ladislav Zezula
- **Source:** <https://github.com/ladislav-zezula/CascLib>
- **License:** MIT. See [helper/Vendor/CascLib/LICENSE](helper/Vendor/CascLib/LICENSE).
- **Location:** [`helper/Vendor/CascLib/`](helper/Vendor/CascLib). `VERSION` there names the commit.

**What we use it for.** It reads spell and item icons from the WoW install's game storage, so the Stream Deck keys show the same icons as the action bars.

## swift-png — helper app and tests

- **Author:** tayloraswift on GitHub
- **Source:** <https://github.com/tayloraswift/swift-png>
- **Version:** pinned in [`helper/Package.resolved`](helper/Package.resolved)
- **License:** Apache 2.0. It brings in [h](https://github.com/rarestype/h) (Apache 2.0) for checksums.

**What we use it for.** The helper writes its icon cache as PNG files with it, and the tests load PNG screenshots with it. It's pure Swift, so both work on Linux, where Apple's ImageIO doesn't exist.

## SwiftNIO — helper app

- **Author:** Apple and the SwiftNIO project authors
- **Source:** <https://github.com/apple/swift-nio>
- **Version:** pinned in [`helper/Package.resolved`](helper/Package.resolved)
- **License:** Apache 2.0. It brings in [swift-atomics](https://github.com/apple/swift-atomics), [swift-collections](https://github.com/apple/swift-collections) and [swift-system](https://github.com/apple/swift-system), all Apache 2.0.

**What we use it for.** The WebSocket server the Stream Deck plugin connects to. It runs on macOS and Linux, where Apple's Network framework doesn't exist.

## Swift Crypto — helper app

- **Author:** Apple and the Swift Crypto project authors
- **Source:** <https://github.com/apple/swift-crypto>
- **Version:** pinned in [`helper/Package.resolved`](helper/Package.resolved)
- **License:** Apache 2.0. It brings in [swift-asn1](https://github.com/apple/swift-asn1) (Apache 2.0). On Linux it builds a vendored copy of [BoringSSL](https://boringssl.googlesource.com/boringssl) (Apache 2.0).

**What we use it for.** HMAC-SHA256 and scrypt for protocol version 2 ([`docs/deck-protocol-v2.md`](docs/deck-protocol-v2.md)). On macOS it uses Apple's CryptoKit; on Linux it provides the same API.

## EFF large wordlist — helper app

- **Author:** the Electronic Frontier Foundation
- **Source:** <https://www.eff.org/dice>
- **License:** [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/us/)

**What we use it for.** The helper picks the six words of the network-mode secret from this list ([`docs/deck-protocol-v2.md`](docs/deck-protocol-v2.md) §3.1). It's in [`helper/Sources/DeckLink/EFFWordlist.swift`](helper/Sources/DeckLink/EFFWordlist.swift), without the list's dice numbers and its four hyphenated words.

## Stream Deck plugin dependencies

The plugin bundles its npm runtime dependencies. `make dist-plugin` collects their license texts into `THIRD_PARTY_LICENSES` inside the built plugin.
