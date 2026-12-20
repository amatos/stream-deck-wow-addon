# Building the helper on Linux

The macOS app (`WoWBarsHelper`) and its CoreGraphics renderer (`DeckKit`) need macOS. These helper modules build and test on Linux:

| Module       | What it is                                                                                         |
| ------------ | -------------------------------------------------------------------------------------------------- |
| `StripKit`   | Finds and decodes the strip.                                                                       |
| `IconKit`    | Reads icons from the WoW install (with CascLib) and caches them.                                   |
| `DeckLink`   | The plugin protocol, the WebSocket server, and what each key shows.                                |
| `DeckCairo`  | Draws key images with Cairo. Built on Linux only.                                                  |
| `X11Capture` | Finds WoW's window and captures it on X11 and XWayland (libxcb with MIT-SHM). Built on Linux only. |

A Linux helper app doesn't exist yet. It's tracked in [#20](https://github.com/amatos/stream-deck-wow-addon/issues/20).

## With Nix

The flake's Linux shell (x86_64 and aarch64) has everything needed:

```sh
nix develop          # or `direnv allow` once
swift test --package-path helper
```

The shell provides:

- Swift and SwiftPM. nixpkgs packages SwiftPM separately from `swift`, and `swift build` fails without it.
- Cairo and pkg-config.
- zlib, for CascLib.
- libXdmcp, only because Cairo's pkg-config file requires it.

It also has the addon and plugin tools (LuaJIT with busted, Node.js and Python).

## Without Nix

Install these, with their development headers:

| Requirement                   | Version                                                           | Tested with                                     | Debian / Ubuntu package |
| ----------------------------- | ----------------------------------------------------------------- | ----------------------------------------------- | ----------------------- |
| Swift toolchain with SwiftPM  | 6.4 or later (the pinned swift-collections needs Swift 6.4 tools) | 6.4.4 (CI), 6.4.0 (Nix)                         | [swift.org][swift]      |
| Cairo                         | Any current release. The renderer uses only long-standing APIs.   | 1.18.0 (Ubuntu 24.04), 1.18.6 (NixOS)           | `libcairo2-dev`         |
| zlib                          | Any current release                                               | 1.3 (Ubuntu 24.04), 1.3.2 (NixOS)               | `zlib1g-dev`            |
| libxcb with its SHM extension | Any current release                                               | 1.15 (Ubuntu 24.04), 1.17.0 (NixOS)             | `libxcb-shm0-dev`       |
| pkg-config or pkgconf         | Any                                                               | pkgconf 1.8.1 (Ubuntu 24.04), pkg-config 0.29.2 | `pkg-config`            |
| A sans-serif font             | Any, through fontconfig. Used for the count digits.               | DejaVu Sans 2.37 (Ubuntu 24.04), Noto Sans Bold | `fonts-dejavu-core`     |

Cairo pulls in fontconfig and FreeType, which draw the count text. On Ubuntu 24.04 these were fontconfig 2.15.0 and FreeType 2.13.2, and on NixOS fontconfig 2.18.3 and FreeType 26.6.20 (its pkg-config version).

On Debian or Ubuntu:

```sh
sudo apt-get install libcairo2-dev zlib1g-dev pkg-config fonts-dejavu-core libxcb-shm0-dev
swift test --package-path helper
```

On other distributions, install the Cairo, zlib, libxcb and pkg-config development packages under their local names. The window capture tests need an X display; without `DISPLAY` they are skipped (CI runs them under Xvfb). CI runs the same tests in the `swift:6.4-noble` container on every pull request (`.github/workflows/ci.yml`, job "Helper on Linux").

## Sending keys: access to /dev/uinput

The helper sends WoW's bindings through a virtual keyboard on `/dev/uinput`, so the user running it needs write access to that device. The tests don't need it.

- **NixOS:** set `hardware.uinput.enable = true;` and add yourself to the `uinput` group (`users.users.<name>.extraGroups = [ "uinput" ];`), then log in again.
- **Other distributions:** add a udev rule that gives the logged-in user access, in `/etc/udev/rules.d/60-wowbars-uinput.rules`:

  ```
  KERNEL=="uinput", SUBSYSTEM=="misc", OPTIONS+="static_node=uinput", TAG+="uaccess"
  ```

  Then run `sudo udevadm control --reload && sudo udevadm trigger`, or reboot.

Check with `ls -l /dev/uinput` (and `getfacl /dev/uinput` for the `uaccess` route). Keys from the virtual keyboard go to the focused window, so the helper sends them only while WoW's window has focus.

## Troubleshooting

| Error                                                                       | Cause and fix                                                                                                                                                                                                                                                                     |
| --------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `unknown or missing subcommand 'swift-build'`                               | The Swift toolchain has no SwiftPM. On Nix, use the flake's shell or add `swiftpm`. Elsewhere, install the full toolchain from swift.org.                                                                                                                                         |
| `'zlib.h' file not found`, or `couldn't find pc file for cairo` (or `zlib`) | The development package or pkg-config is missing. SwiftPM finds Cairo and zlib only through pkg-config. It runs clang in a clean environment, so setting `CPATH` or `C_INCLUDE_PATH` doesn't help. Install the packages, or set `PKG_CONFIG_PATH` if they're in an unusual place. |
| `couldn't find pc file for xdmcp`                                           | Cairo's pkg-config file requires libXdmcp's. Install its development package (`libxdmcp-dev`, or `libxdmcp` on Nix).                                                                                                                                                              |
| `countIsDrawnBottomRightWithAnOutline` fails                                | No font for fontconfig's `sans-serif`, so no count digits are drawn. Install a font such as `fonts-dejavu-core`.                                                                                                                                                                  |

[swift]: https://www.swift.org/install/linux/
