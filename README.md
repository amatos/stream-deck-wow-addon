# Stream Deck Bars for World of Warcraft

Mirrors World of Warcraft action bars 1–5 on an Elgato Stream Deck and presses them in game. The Stream Deck app runs on macOS. WoW can run on the same Mac, on another Mac, or on Linux with the [Linux helper](docs/building-on-linux.md). Each Stream Deck key shows a live action button, with its icon, usability, not-enough-mana tint, proc glow and item count, and pressing the key fires that button in WoW.

WoW addons cannot talk to other programs, so data moves through the screen and the keyboard:

```mermaid
flowchart LR
    subgraph wow["World of Warcraft"]
        addon["StreamDeckBars addon<br/>draws a pixel strip<br/>+ override keybinds"]
    end
    subgraph helper["WoW Bars Helper (macOS or Linux; Windows app coming eventually)"]
        decode["decode strip → render keys<br/>port 47811, this Mac or LAN<br/>send slot's keybind to WoW"]
    end
    subgraph sd["Stream Deck app"]
        plugin["WoW Bars plugin<br/>(one key / slot)"]
    end
    addon -- "screen capture" --> decode
    decode -- "WebSocket: key images" --> plugin
    plugin -- "WebSocket: key pressed" --> decode
    decode -- "keypress" --> addon
```

1. The **addon** reads bars 1–5 every frame and encodes their state into a tiny grid of coloured pixels (the _strip_) in the corner of the WoW window. It also binds each button to a fixed key combination on the numeric keypad.
2. The **helper** captures the WoW window with ScreenCaptureKit, finds and decodes the strip, extracts the button icons from the local WoW install, and draws a 144 × 144 image for each key.
3. The **plugin** shows those images on Stream Deck keys. When a key is pressed it tells the helper, and the helper posts that button's keybind directly to the WoW process.

## Download

Release 1.1.0 is published on the [GitHub releases page](https://github.com/amatos/stream-deck-wow-addon/releases/tag/v1.1.0). It has three files:

- `StreamDeckBars-1.1.0.zip`: the addon. Unzip it into `Interface/AddOns`.
- `cc.matos.streamdeck.wowbars-1.1.0.streamDeckPlugin`: the Stream Deck plugin. Double-click it to install it.
- `WoW-Bars-Helper-1.1.0.zip`: the macOS helper app. It's signed and notarized, so macOS opens it without a warning.

Since 1.0.0, a Stream Deck can work with WoW on another computer: see [A Stream Deck on another computer](#a-stream-deck-on-another-computer). WoW can also run on Linux, with a helper you build from source: see [Building the helper on Linux](docs/building-on-linux.md).

## Repository layout

| Path                                                                                          | What it is                                                                                                                       |
| --------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| [`addon/StreamDeckBars/`](addon/StreamDeckBars)                                               | The WoW addon (Lua).                                                                                                             |
| [`addon/StreamDeckBars/Libs/LibEditMode/`](addon/StreamDeckBars/Libs/LibEditMode)            | Bundled, unmodified [LibEditMode](https://github.com/p3lim-wow/LibEditMode). It puts the strip in Blizzard's Edit Mode. See [CREDITS.md](CREDITS.md).   |
| [`addon/spec/`](addon/spec)                                                                   | Addon unit tests (busted), with a WoW API mock in `wowmock.lua`.                                                                 |
| [`helper/`](helper)                                                                           | The macOS helper app (Swift package, macOS 15+).                                                                                 |
| [`helper/scripts/bundle.sh`](helper/scripts/bundle.sh)                                        | Builds and signs `WoW Bars Helper.app`.                                                                                          |
| [`helper/Vendor/CascLib/`](helper/Vendor/CascLib)                                             | Vendored [CascLib](https://github.com/ladislav-zezula/CascLib) (MIT) for reading WoW's game files. See `VERSION` for the commit. |
| [`plugin/`](plugin)                                                                           | The Stream Deck plugin (TypeScript, Stream Deck SDK v3).                                                                         |
| [`plugin/cc.matos.streamdeck.wowbars.sdPlugin/`](plugin/cc.matos.streamdeck.wowbars.sdPlugin) | The plugin bundle the Stream Deck app loads: manifest, images, property inspector, and built code in `bin/`.                     |
| [`docs/strip-format.md`](docs/strip-format.md)                                                | Spec of the on-screen strip and the keybinds. It's the source of truth for both the addon and the helper.                        |
| [`docs/deck-protocol.md`](docs/deck-protocol.md)                                              | Spec of the helper ↔ plugin WebSocket protocol.                                                                                  |
| [`docs/deck-protocol-v2.md`](docs/deck-protocol-v2.md)                                        | Protocol version 2: network mode, mDNS discovery and shared-secret authentication. Test vectors in `deck-protocol-vectors.json`. |
| [`docs/building-on-linux.md`](docs/building-on-linux.md)                                      | How to build and test the helper's cross-platform modules on Linux, with Nix or with the listed libraries.                                |
| [`tools/`](tools)                                                                             | Scripts that generate the icons, test fixtures and Stream Deck profiles.                                                         |
| [`.github/`](.github)                                                                         | CI workflow (`workflows/ci.yml`), Dependabot config and its auto-merge workflow.                                                 |
| [`CREDITS.md`](CREDITS.md)                                                                    | Third-party code used by the addon, helper and plugin, and what each is used for.                                                |
| [`Makefile`](Makefile)                                                                        | Entry point for building, testing and installing everything.                                                                     |
| [`WoWBarsHelper.xcodeproj`](WoWBarsHelper.xcodeproj)                                          | Xcode wrapper that builds the helper app through `make` (see [Xcode](#building-from-xcode)).                                     |

### Addon — `addon/StreamDeckBars/`

| File                 | Role                                                                                                                        |
| -------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `StreamDeckBars.toc` | Addon manifest. Settings are saved in `StreamDeckBarsDB`.                                                                   |
| `Encoding.lua`       | Pure encoding of the strip format: symbols, slot records, checksum. Uses no WoW API, and `tools/lua-fixture.lua` reuses it. |
| `Layout.lua`         | Maps bars 1–5 to button frames for Blizzard's bars and for Bartender4.                                                      |
| `State.lua`          | Reads action-bar state from the WoW API, coping with "secret" values that WoW hides during combat.                          |
| `Bindings.lua`       | Applies the override keybinds.                                                                                              |
| `Strip.lua`          | Draws the pixel-exact data grid and the count digits.                                                                       |
| `Options.lua`        | The addon's page in Options > AddOns (Blizzard's Settings API).                                                             |
| `EditMode.lua`       | Puts the strip in Blizzard's Edit Mode through LibEditMode, so it can be dragged and resized.                               |
| `Core.lua`           | Events, the redraw loop (at most 20/s, plus a 1 s heartbeat) and the `/sdb` slash command.                                  |
| `Libs/LibEditMode/`  | Bundled LibEditMode. See [CREDITS.md](CREDITS.md).                                                                          |

### Helper — `helper/Sources/`

| Module          | Role                                                                                                                     |
| --------------- | ------------------------------------------------------------------------------------------------------------------------ |
| `StripKit`      | Locates, samples and decodes the strip, reads count digits, and maps slots to keys. Uses no AppKit.                      |
| `CascBridge`    | CascLib plus a small C bridge for opening the WoW install's storage.                                                     |
| `IconKit`       | Finds the WoW install, reads icon files by FileDataID, decodes BLP textures, and caches them as PNGs.                    |
| `DeckLink`      | The plugin protocol messages, the WebSocket server the plugin connects to (SwiftNIO), the network-mode secret, and what each key shows. |
| `DeckKit`       | Renders Stream Deck key images on macOS (CoreGraphics and CoreText).                                                     |
| `DeckCairo`     | Renders the same key images on Linux (Cairo). Built on Linux only.                                                       |
| `X11Capture`    | Finds and captures WoW's window on Linux (X11 and XWayland, libxcb with MIT-SHM). Built on Linux only.                   |
| `UInputKeys`    | Sends the bindings to WoW on Linux through a /dev/uinput virtual keyboard. Built on Linux only.                          |
| `AvahiAdvertiser` | Advertises the Linux helper over mDNS (Avahi) in network mode. Built on Linux only.                                    |
| `BonjourAdvertiser` | Advertises the macOS helper over mDNS (Bonjour) in network mode. Built on macOS only.                                |
| `HelperNetwork`  | Serves the plugin on this Mac or the network, switching while the app runs, and keeps network mode's setting and secret. Built on macOS only. |
| `WoWBarsHelper` | The app: window capture, key sending, and the settings window. It can sit in the Dock or the menu bar.                   |
| `WoWBarsLinux`  | The headless Linux helper, `wowbars-helper`. It joins the Linux modules above. Built on Linux only.                      |

Extracted icons are cached in `~/Library/Caches/cc.matos.streamdeck.wowbars.helper/icons/`, with one folder per client version.

### Plugin — `plugin/src/`

| File                                    | Role                                                                              |
| --------------------------------------- | --------------------------------------------------------------------------------- |
| `plugin.ts`                             | Entry point: registers the action and connects to the helper.                     |
| `helper-client.ts`                      | WebSocket client. Authenticates with the secret, and reconnects every 2 s.        |
| `protocol.ts`                           | Message parsing and serialisation.                                                |
| `actions/slot.ts`, `slot-controller.ts` | The **WoW Slot** action. Each key mirrors one bar/button.                         |
| `slots.ts`                              | Converts bar/button settings to strip slots.                                      |
| `inspector.ts`, `inspector-entry.ts`    | The property inspector (choose a bar and button), bundled into `ui/inspector.js`. |
| `connection.ts`                         | Where the helper is (global settings), and status texts.                          |
| `mdns.ts`                               | Finds helpers on the network over mDNS.                                           |
| `auth.ts`                               | The secret's key, handshake MACs and signed messages.                             |

## Prerequisites

| For         | Needs                                                                                                                    |
| ----------- | ------------------------------------------------------------------------------------------------------------------------ |
| Helper      | macOS 15+, Xcode / Swift 6 toolchain, and a code-signing identity in your keychain (see [Signing](#signing-the-helper)). |
| Plugin      | Node.js 24 and npm. Stream Deck app 7.1+.                                                                                |
| Addon tests | LuaJIT with busted, luacov and luacheck.                                                                                 |
| Running it  | World of Warcraft with render scale at 100%. The strip uses 1 px blocks and must be captured 1:1.                        |

The Nix flake provides Node.js 24, LuaJIT with busted, luacov and luacheck, and Python. Enter it with `nix develop`, or run `direnv allow` once to load it automatically. Xcode isn't provided by the flake: the shell uses the system Xcode for `swift`, `xcrun` and `codesign`.

The flake also has a shell for NixOS and other Linux (x86_64 and aarch64). There you can work on the addon and the plugin: the `addon-*`, `fixtures`, `fixtures-check`, `version-check` and `plugin-*` targets work, but the helper and `make dist` need macOS. The exceptions are the helper's StripKit, IconKit, DeckLink, DeckCairo, X11Capture, UInputKeys, AvahiAdvertiser and WoWBarsLinux modules: the Linux shell provides Swift, Cairo and pkg-config, and `swift test --package-path helper` builds and tests them. CI does this on every PR. To build without Nix, see [Building the helper on Linux](docs/building-on-linux.md) for the libraries and versions.

> [!NOTE]
> **Without Nix**, install Xcode from the App Store, then the rest with Homebrew and LuaRocks:
>
> ```bash
> brew install node@24 luajit luarocks python
> luarocks --lua-version 5.1 --local install busted LUA_INCDIR="$(brew --prefix luajit)/include/luajit-2.1"
> luarocks --lua-version 5.1 --local install luacov
> luarocks --lua-version 5.1 --local install luacheck
> ```
>
> `node@24` is keg-only, and `make addon-test` and `make addon-lint` expect `busted`, `luacov` and `luacheck` on your `PATH`, so add this to your shell profile:
>
> ```bash
> export PATH="$(brew --prefix node@24)/bin:$PATH"
> eval "$(luarocks --lua-version 5.1 --local path)"
> ```

## Building the artifacts

All commands run from the repository root.

### WoW addon

The addon needs no build step. To copy it into WoW's AddOns folder:

```bash
make addon-install
```

By default it installs into `/Applications/World of Warcraft/_forever_/Interface/AddOns`. To use another WoW flavour or install location, override `WOW_ADDONS`:

```bash
make addon-install WOW_ADDONS="/Applications/World of Warcraft/_retail_/Interface/AddOns"
```

### Helper app

```bash
make helper-app
```

This builds `WoWBarsHelper` in release mode, assembles `helper/build/WoW Bars Helper.app` (Info.plist and icon), signs it with `SIGN_IDENTITY`, and registers it with Launch Services. To build and then (re)launch it:

```bash
make helper-run
```

If a copy is already running, it's quit first.

On first launch, grant the two permissions shown in its window: **Screen Recording**, to see the WoW window, and **Accessibility**, to send keys to WoW.

#### Signing the helper

macOS ties those permissions to the app's code signature. The Makefile therefore signs with a stable identity, set by `SIGN_IDENTITY` in the [`Makefile`](Makefile). To list the identities available to you:

```bash
security find-identity -v -p codesigning
```

To override the identity for a single build:

```bash
make helper-app SIGN_IDENTITY="Apple Development: Your Name (TEAMID)"
```

To sign ad-hoc, with no certificate, use `SIGN_IDENTITY=-`. macOS will then ask for both permissions again after every rebuild. Switching to a different certificate also counts as a new app, so you'll need to grant the permissions again.

macOS keeps one permission entry per bundle ID. The entry only works for the signature that was granted. So local builds use their own bundle ID, `cc.matos.streamdeck.wowbars.helper.dev`, and the release app keeps `cc.matos.streamdeck.wowbars.helper`. Each one gets its own entry in **System Settings → Privacy & Security**, and running one doesn't undo the other's grants. Both entries are named "WoW Bars Helper". To clear an entry without going through System Settings:

```bash
tccutil reset ScreenCapture cc.matos.streamdeck.wowbars.helper.dev
tccutil reset Accessibility cc.matos.streamdeck.wowbars.helper.dev
```

#### Building from Xcode

`WoWBarsHelper.xcodeproj` has one External Build System target that runs `make helper-app SIGN_IDENTITY="$(SIGN_IDENTITY)"`. Choose the certificate per configuration under **Build Settings → User-Defined → SIGN_IDENTITY**:

- **Debug** (Build/Run) uses the Apple Development identity.
- **Release** (Archive) uses the Developer ID Application identity.

Build output, including `swift build` and `codesign` errors, appears in Xcode's build log. Clean only clears Xcode's DerivedData, not `helper/build/`. Run (⌘R) doesn't launch the app, so use `make helper-run` for that.

To work on the Swift code itself with indexing, debugging and tests, open `helper/Package.swift` in Xcode instead.

### Stream Deck plugin

The first time, install the plugin's npm dependencies:

```bash
cd plugin && npm install
```

Then build the plugin:

```bash
make plugin-build
```

This bundles `src/plugin.ts` into `cc.matos.streamdeck.wowbars.sdPlugin/bin/plugin.js` and the property inspector into `ui/inspector.js`. To link the plugin folder into the Stream Deck app (restart the app afterwards):

```bash
make plugin-install
```

The link points at the repository, so later `make plugin-build` runs take effect after a Stream Deck restart.

Then, in the Stream Deck app, drag **WoW Bars → WoW Slot** onto a key and choose its bar and button.

#### Filling a Stream Deck XL profile

Instead of setting up 52 keys by hand, `tools/fill-profile.py` can fill a profile for you. Page 1 holds bars 2 and 3, page 2 holds bars 4 and 5, and the two bottom-right keys on each page go to the previous and next page. It adds a second page if the profile has only one. Quit the Stream Deck app first, because it rewrites profiles while running:

```bash
python3 -I tools/fill-profile.py ~/Library/Application\ Support/com.elgato.StreamDeck/ProfilesV3/<profile>.sdProfile
```

### Generated assets

These files are committed. You only need to regenerate them after changing the script that produces them.

| Asset                                                                            | Command                                                                            |
| -------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| Helper app icon `helper/Resources/AppIcon.icns`                                  | See the two commands below.                                                        |
| Plugin images `plugin/…sdPlugin/imgs/*.png`                                      | `swift tools/plugin-images.swift plugin/cc.matos.streamdeck.wowbars.sdPlugin/imgs` |
| Cross-language test fixture `helper/Tests/StripKitTests/Fixtures/lua-frame.json` | `make fixtures` (needs `luajit`). Rerun it whenever `Encoding.lua` changes.        |

To regenerate the app icon, draw the iconset and then convert it:

```bash
swift tools/app-icon.swift /tmp/AppIcon.iconset
```

```bash
iconutil -c icns /tmp/AppIcon.iconset -o helper/Resources/AppIcon.icns
```

## Packaging a release

`make dist` builds all three artifacts into `dist/`:

| File                                                     | Contents                                                                                           |
| -------------------------------------------------------- | -------------------------------------------------------------------------------------------------- |
| `StreamDeckBars-<version>.zip`                           | The addon folder. Unzip into `Interface/AddOns`.                                                   |
| `cc.matos.streamdeck.wowbars-<version>.streamDeckPlugin` | The plugin. Double-click to install it in the Stream Deck app.                                     |
| `WoW-Bars-Helper-<version>.zip`                          | The helper app, signed with Developer ID, notarized and stapled so Gatekeeper opens it on any Mac. |

The version lives in the top-level `VERSION` file. To change it, run `make set-version V=x.y.z`: it updates `VERSION`, `## Version` in `StreamDeckBars.toc`, and the plugin manifest's `Version` (`x.y.z.0`). The helper reads `VERSION` when it's built. `make dist` stops if the `.toc` or the manifest doesn't match `VERSION`. The helper is built into `helper/build/dist/`, so it doesn't replace your development build.

Notarization needs App Store Connect credentials stored in your keychain once:

```bash
xcrun notarytool store-credentials wowbars-notary
```

`DIST_IDENTITY` (default `Developer ID Application`) and `NOTARY_PROFILE` (default `wowbars-notary`) override the signing identity and the keychain profile. To check the packaging without notarizing, run `make dist NOTARIZE=0`.

## Testing

To run the addon tests with a coverage summary (inside the Nix shell):

```bash
make addon-test
```

To run the helper tests and report coverage for StripKit, IconKit and DeckKit:

```bash
make helper-test
```

To typecheck the plugin and run its tests with coverage:

```bash
make plugin-test
```

`lua-frame.json` is produced by the addon's encoder and decoded by the helper's tests, so the two sides can't drift apart on the strip format.

Each test target fails if line coverage drops below `COVERAGE_MIN` (default 80%). The other checks are:

| Command                | Checks                                                                                                           |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------- |
| `make lint`            | `luacheck` on the addon (`addon/.luacheckrc`) and `swift format lint` on the Swift code (`.swift-format`).        |
| `make fixtures-check`  | The committed `lua-frame.json` still matches the addon's encoder.                                                |
| `make version-check`   | The addon `.toc` and the plugin manifest match `VERSION`.                                                        |
| `make plugin-validate` | Builds the plugin and validates its manifest with Elgato's CLI.                                                  |

GitHub Actions runs all of these on every push to `main` and every pull request (`.github/workflows/ci.yml`): the addon and plugin jobs on Ubuntu, and the helper job on the `xcode-27` macOS runner, so CI's swift-format matches Xcode 27's. Fix Swift lint findings with `swift format -i -r -p` on the paths `make helper-lint` prints. Dependabot keeps the plugin's npm packages and the workflow's actions up to date, except for major TypeScript releases: TypeScript 7 (the native port) drops the JavaScript compiler API that `@rollup/plugin-typescript` uses, so the plugin stays on TypeScript 5.x until that plugin supports 7. Dependabot's minor and patch updates merge on their own once CI and code scanning pass (`workflows/dependabot-auto-merge.yml`); major updates wait for review.

## Using it in game

The addon draws the strip at the top-left of the WoW window and binds the keys on login.

You don't need slash commands to set it up:

- **Settings page.** Open Options > AddOns > Stream Deck Bars, or type `/sdb config`. It has the strip's visibility, its size, the action-bar layout and a button that reapplies the keybinds.
- **Edit Mode.** Open Blizzard's Edit Mode and drag the strip, labelled "Stream Deck Bars strip", where you want it. Click it to open its dialog, which has a size slider and a reset-position button. The position is saved for all Edit Mode layouts.

**Size** draws each strip pixel as a square of 1–4 screen pixels. Keep it at 1 on a display at its native resolution. If macOS scales the display (a HiDPI mode), it blurs a size-1 strip, and a larger size may let the helper read it.

The same settings are also available as `/sdb` commands:

| Command                                 | Effect                                                                       |
| --------------------------------------- | ---------------------------------------------------------------------------- |
| `/sdb` or `/sdb status`                 | Shows the layout, strip position and size, keybind state and sequence.      |
| `/sdb config`                           | Opens the settings page.                                                     |
| `/sdb pos <x> <y>`                      | Moves the strip, in pixels from the window's top-left.                       |
| `/sdb size <1-4>`                       | Sets the strip size: screen pixels per strip pixel.                          |
| `/sdb show`, `/sdb hide`                | Shows or hides the strip.                                                    |
| `/sdb bind`                             | Reapplies the keybinds. Changes made in combat are applied when combat ends. |
| `/sdb keys`                             | Lists every bar/button keybind.                                              |
| `/sdb layout auto\|blizzard\|bartender` | Chooses which bar addon to read. Supports Blizzard's bars and Bartender4.    |

Bars use keypad keys 1–9, 0, `/` and `*`, with Ctrl+Shift for bar 1, Ctrl for bar 2, Shift for bar 3 and no modifier for bar 4. Bar 5 uses Command on macOS and Alt+Ctrl elsewhere. Alt is never used on its own because it's WoW's self-cast modifier. The full table is in [docs/strip-format.md §9](docs/strip-format.md#9-keybinds).

Outside macOS, the addon also binds NumLock to do nothing while its keybinds are on, and says so the first time. A helper may need to turn NumLock on to send keypad keys, and WoW binds NumLock to Toggle Autorun by default. To autorun, bind Toggle Autorun to another key in Options > Keybindings.

### A Stream Deck on another computer

WoW can run on one computer and the Stream Deck on another, for example WoW on Linux or on one Mac, and the Stream Deck app on another Mac. Both must be on the same network.

1. Turn on network mode in the helper, on the computer that runs WoW:
   - **macOS:** in the helper's window, turn on **Allow a Stream Deck on another computer**. The six-word secret appears below the switch, with a **Copy** button. macOS then asks: "Allow “WoW Bars Helper” to find devices on local networks?" Click **Allow**. The first time a Stream Deck connects, the macOS firewall may ask whether "WoW Bars Helper.app" can accept incoming network connections. Click **Allow** there too.

     ![The helper's window with "Allow a Stream Deck on another computer" turned on, showing the secret with Copy and New Secret… buttons](docs/images/macos-helper-network.png)

     ![macOS asking: Allow “WoW Bars Helper” to find devices on local networks?](docs/images/macos-local-network-prompt.png) ![macOS asking: Do you want the application “WoW Bars Helper.app” to accept incoming network connections?](docs/images/macos-firewall-prompt.png)

   - **Linux:** start `wowbars-helper --network` and show the secret with `wowbars-helper secret`. See [docs/building-on-linux.md](docs/building-on-linux.md#a-stream-deck-on-another-computer).
2. In the Stream Deck app, select any WoW Slot key. Under **Helper (all keys)**, choose the helper from the list. If it isn't listed, choose **Another computer, by name or address** and type its host name or IP address. If macOS asks to allow “Stream Deck” to find devices on local networks, click **Allow**.
3. Type the helper's six-word secret. The status line says **Connected** when it works, or says what's wrong.

   ![The plugin's Helper (all keys) settings in the Stream Deck app: Another computer, by name or address, with the address, the secret and "Connected"](docs/images/stream-deck-remote-helper.png)

The setting applies to every key. The plugin finds the helper again by name on every reconnect, so a new IP address doesn't break it.

If you denied a Local Network prompt, turn access back on in System Settings > Privacy & Security > Local Network: for **WoW Bars Helper** on the Mac that runs WoW, or for **Stream Deck** on the Mac with the Stream Deck. If WoW Bars Helper has no access, the plugin can't list it. Typing its computer's name or IP address still works. If you denied the firewall prompt, change it in System Settings > Network > Firewall > Options.

![The helper's window with Local Network access denied: "Couldn't advertise on the network: macOS denied Local Network access. Turn it on for WoW Bars Helper in System Settings > Privacy & Security > Local Network."](docs/images/macos-helper-network-denied.png)

To replace the secret, click **New Secret…** in the helper's window on macOS, or run `wowbars-helper new-secret` on Linux. Stream Decks on other computers then disconnect until you type the new words.

On macOS, the helper keeps the secret in your login keychain, in an item named "WoW Bars Helper network secret". On Linux, it keeps it in `~/.config/wowbars-helper/secret`, a file only you can read.

> [!WARNING]
> The Stream Deck app stores the secret in plain text in its settings on disk. Plugins have no way to store secrets safely.

### If the helper can't find the strip

The helper window says why it can't read the strip. Most often the cause is display scaling. The strip uses 1 px blocks, so the helper must capture WoW's pixels one for one:

- Set WoW's render scale to 100%.
- Run the display at its native resolution, not a scaled HiDPI mode. For example, a display set to "looks like 3840 × 2160" on an 8K panel stretches WoW's output 2×. The stretch blurs the blocks together, and the helper can't find the strip.
- Check that the strip is shown (`/sdb show`) and inside the window (`/sdb pos 0 0`).

Any change to the strip layout must update [docs/strip-format.md](docs/strip-format.md), bump its version, and change both `Encoding.lua` and `StripKit`, then regenerate the fixture.

## Windows port (`windows-helper` branch)

The `windows-helper` branch ports the macOS helper app to Windows 11. It also changes the addon where the port needs it, for example keybinds that work with the Windows client. [`the-plan.md`](the-plan.md) on that branch describes the approach.

> [!WARNING]
> The Windows port is a **work in progress** and of **alpha quality**. It's a lower priority than `main` and will likely lag behind it.

## License

BSD 2-Clause. See [LICENSE](LICENSE). This covers our own code only.

The bundled third-party code keeps its own license. [CREDITS.md](CREDITS.md) lists each part, what it's used for and where its license is:

- [LibEditMode](https://github.com/p3lim-wow/LibEditMode) by p3lim, in the addon, puts the strip in Edit Mode. It is under its own license, which allows only unmodified copies: [LICENSE.txt](addon/StreamDeckBars/Libs/LibEditMode/LICENSE.txt).
- [CascLib](https://github.com/ladislav-zezula/CascLib) by Ladislav Zezula, in the helper, reads icons from the game files. It is MIT-licensed: [LICENSE](helper/Vendor/CascLib/LICENSE).
