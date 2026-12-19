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

## swift-png — helper tests

- **Author:** tayloraswift on GitHub
- **Source:** <https://github.com/tayloraswift/swift-png>
- **Version:** pinned in [`helper/Package.resolved`](helper/Package.resolved)
- **License:** Apache 2.0. It brings in [h](https://github.com/rarestype/h) (Apache 2.0) for checksums.

**What we use it for.** The strip decoder's tests load PNG screenshots with it. It's pure Swift, so the tests run on Linux, where Apple's ImageIO doesn't exist. Only the tests use it: it isn't part of the helper app.

## Stream Deck plugin dependencies

The plugin bundles its npm runtime dependencies. `make dist-plugin` collects their license texts into `THIRD_PARTY_LICENSES` inside the built plugin.
