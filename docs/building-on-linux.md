# Building the helper on Linux

The macOS app (`WoWBarsHelper`) and its CoreGraphics renderer (`DeckKit`) need macOS. These helper modules build and test on Linux:

| Module            | What it is                                                                                                |
| ----------------- | --------------------------------------------------------------------------------------------------------- |
| `StripKit`        | Finds and decodes the strip.                                                                              |
| `IconKit`         | Reads icons from the WoW install (with CascLib) and caches them.                                          |
| `DeckLink`        | The plugin protocol, the WebSocket server, and what each key shows.                                       |
| `DeckCairo`       | Draws key images with Cairo. Built on Linux only.                                                         |
| `X11Capture`      | Finds WoW's window and captures it on X11 and XWayland (libxcb with MIT-SHM). Built on Linux only.        |
| `UInputKeys`      | Sends the bindings to WoW through a /dev/uinput virtual keyboard. Built on Linux only.                    |
| `AvahiAdvertiser` | Advertises the helper over mDNS through Avahi in network mode. Built on Linux only.                       |
| `WoWBarsLinux`    | The Linux helper, `wowbars-helper`: a headless program that joins the modules above. Built on Linux only. |

The Linux helper is tracked in [#20](https://github.com/amatos/stream-deck-wow-addon/issues/20). See [Running the helper](#running-the-helper).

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
| Avahi client library          | 0.8                                                               | 0.8 (Ubuntu 24.04, NixOS)                       | `libavahi-client-dev`   |
| pkg-config or pkgconf         | Any                                                               | pkgconf 1.8.1 (Ubuntu 24.04), pkg-config 0.29.2 | `pkg-config`            |
| A sans-serif font             | Any, through fontconfig. Used for the count digits.               | DejaVu Sans 2.37 (Ubuntu 24.04), Noto Sans Bold | `fonts-dejavu-core`     |

Cairo pulls in fontconfig and FreeType, which draw the count text. On Ubuntu 24.04 these were fontconfig 2.15.0 and FreeType 2.13.2, and on NixOS fontconfig 2.18.3 and FreeType 26.6.20 (its pkg-config version).

On Debian or Ubuntu:

```sh
sudo apt-get install libcairo2-dev zlib1g-dev pkg-config fonts-dejavu-core libxcb-shm0-dev libavahi-client-dev
swift test --package-path helper
```

On other distributions, install the Cairo, zlib, libxcb and pkg-config development packages under their local names. The window capture tests need an X display; without `DISPLAY` they are skipped. CI runs them under Xvfb with `-noreset`: without it, Xvfb resets when its last client disconnects, and tests that connect at that moment fail. CI runs the same tests in the `swift:6.4-noble` container on every pull request (`.github/workflows/ci.yml`, job "Helper on Linux").

## Sending keys: access to /dev/uinput

The helper sends WoW's bindings through a virtual keyboard on `/dev/uinput`, so the user running it needs write access to that device. The tests don't need it.

- **NixOS:** set `hardware.uinput.enable = true;` and add yourself to the `uinput` group (`users.users.<name>.extraGroups = [ "uinput" ];`), then log in again.
- **Other distributions:** add a udev rule that gives the logged-in user access, in `/etc/udev/rules.d/60-wowbars-uinput.rules`:

  ```
  KERNEL=="uinput", SUBSYSTEM=="misc", OPTIONS+="static_node=uinput", TAG+="uaccess"
  ```

  Then run `sudo udevadm control --reload && sudo udevadm trigger`, or reboot.

Check with `ls -l /dev/uinput` (and `getfacl /dev/uinput` for the `uaccess` route). Keys from the virtual keyboard go to the focused window, so the helper sends them only while WoW's window has focus.

## Running the helper

`wowbars-helper` has no window. It captures WoW's window, serves key images to the Stream Deck plugin on `127.0.0.1:47811`, and sends the plugin's key presses to WoW. It needs an X display (X11, or XWayland under a Wayland desktop) and access to `/dev/uinput`.

Build and run it from the repository root:

```sh
swift build -c release --package-path helper --product wowbars-helper
helper/.build/release/wowbars-helper
```

It logs to standard error: the X display, WoW's window, the strip's state, the install it reads icons from, plugin connections, and presses it didn't send. It caches icons in `~/.cache/wowbars-helper/icons/`, with one folder per client version.

To start it with your desktop session, use a systemd user service. Copy the binary to `~/.local/bin/`, then create `~/.config/systemd/user/wowbars-helper.service`:

```ini
[Unit]
Description=WoW Bars Helper
PartOf=graphical-session.target
After=graphical-session.target

[Service]
ExecStart=%h/.local/bin/wowbars-helper
Restart=on-failure

[Install]
WantedBy=graphical-session.target
```

Then run `systemctl --user enable --now wowbars-helper` and read the log with `journalctl --user -u wowbars-helper`. The service needs `DISPLAY`. KDE Plasma passes it to user services. Check with `systemctl --user show-environment`. If it is missing, run `systemctl --user import-environment DISPLAY` when the session starts.

### A Stream Deck on another computer

With `--network`, the helper also lets a Stream Deck on another computer connect. It listens on every network, and a plugin on another computer must prove it knows a shared secret ([`deck-protocol-v2.md`](deck-protocol-v2.md)). Plugins on this computer don't need it.

```sh
wowbars-helper --network   # run in network mode
wowbars-helper secret      # show the secret, creating it if there is none
wowbars-helper new-secret  # replace it; restart the helper to use it
```

The secret is six words, such as `abacus-bagel-cactus-dolphin-eclipse-fossil`. The helper picks them. You can't choose your own. It keeps them in `~/.config/wowbars-helper/secret` (or under `$XDG_CONFIG_HOME`), a file only you can read. For the systemd service, add `--network` to `ExecStart`.

In network mode the helper also advertises itself over mDNS as "WoW Bars Helper on <computer name>" (service `_wowbars._tcp`), so the plugin can find it. That needs the Avahi daemon. Most desktop distributions run it; on NixOS set `services.avahi.enable = true;`. Without it the helper says so and still works: type this computer's name or IP address in the plugin. To check the advertisement, run `avahi-browse -rt _wowbars._tcp` here, or `dns-sd -B _wowbars._tcp` on a Mac.

If a firewall runs on this computer, open TCP port 47811: `sudo firewall-cmd --add-port=47811/tcp --permanent && sudo firewall-cmd --reload`, or `sudo ufw allow 47811/tcp`. On NixOS, add `networking.firewall.allowedTCPPorts = [ 47811 ];`. mDNS also needs UDP port 5353: `sudo firewall-cmd --add-service=mdns --permanent`, `sudo ufw allow 5353/udp`, or `services.avahi.openFirewall = true;` on NixOS.

Then choose the helper in the plugin. See [A Stream Deck on another computer](../README.md#a-stream-deck-on-another-computer) in the README.

## Troubleshooting

| Error                                                                       | Cause and fix                                                                                                                                                                                                                                                                     |
| --------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `unknown or missing subcommand 'swift-build'`                               | The Swift toolchain has no SwiftPM. On Nix, use the flake's shell or add `swiftpm`. Elsewhere, install the full toolchain from swift.org.                                                                                                                                         |
| `'zlib.h' file not found`, or `couldn't find pc file for cairo` (or `zlib`) | The development package or pkg-config is missing. SwiftPM finds Cairo and zlib only through pkg-config. It runs clang in a clean environment, so setting `CPATH` or `C_INCLUDE_PATH` doesn't help. Install the packages, or set `PKG_CONFIG_PATH` if they're in an unusual place. |
| `couldn't find pc file for xdmcp`                                           | Cairo's pkg-config file requires libXdmcp's. Install its development package (`libxdmcp-dev`, or `libxdmcp` on Nix).                                                                                                                                                              |
| `countIsDrawnBottomRightWithAnOutline` fails                                | No font for fontconfig's `sans-serif`, so no count digits are drawn. Install a font such as `fonts-dejavu-core`.                                                                                                                                                                  |
| `warning: 'helper': prohibited flag(s): -D_REENTRANT`                       | Expected. Avahi's pkg-config file asks for `-D_REENTRANT`, which glibc ignores. SwiftPM drops the flag and warns ([swiftlang/swift-package-manager#10604](https://github.com/swiftlang/swift-package-manager/issues/10604)). The build is fine.                                   |

[swift]: https://www.swift.org/install/linux/
