# Helper ↔ Stream Deck plugin protocol — version 2

> [!NOTE]
> **Implemented** in the Linux helper (`wowbars-helper --network`) and the plugin. The macOS helper has network mode too, but no switch for it in its window yet: turn it on with `defaults write cc.matos.streamdeck.wowbars.helper networkMode -bool true` and restart the helper. Tracking issue: [#25](https://github.com/amatos/stream-deck-wow-addon/issues/25).

Version 2 lets a Stream Deck on another computer reach the helper over the local network. For example, WoW runs on Linux and the official Stream Deck app runs on macOS or Windows. Version 2 adds an opt-in network mode. The plugin finds helpers with mDNS (multicast DNS, name lookup without a DNS server). Both sides prove they know a shared secret. On one machine nothing changes. The slot and press messages are the same as in version 1, and loopback connections need no secret.

## 1. Transport

- WebSocket on port `47811`. Every frame is one JSON text frame.
- The plugin connects as a client and reconnects every 2 s while the helper is unavailable.
- **Loopback mode (default).** The helper listens on `127.0.0.1` only and doesn't advertise.
- **Network mode (opt-in).** The user turns on "Allow a Stream Deck on another computer" in the helper. The helper then listens on all interfaces and advertises itself (§2). Every connection from a non-loopback address must authenticate (§4). Loopback connections may skip authentication. A local process can already send keys to WoW. An SSH tunnel also arrives as loopback, and SSH has already checked who is on the other end.

## 2. Discovery

In network mode the helper advertises over mDNS / DNS-SD:

| Field | Value |
|---|---|
| Service type | `_wowbars._tcp` |
| Instance name | `WoW Bars Helper on <host name>` |
| Port | `47811` |
| TXT | `v=2` |

- On Linux the helper advertises through Avahi. Avahi is recommended but not required: without it the user types the host name or IP address.
- On macOS the helper advertises through the system's mDNSResponder (Bonjour), so macOS asks the user for Local Network access. The app's Info.plist lists `_wowbars._tcp` under `NSBonjourServices` and says why it needs the network (`NSLocalNetworkUsageDescription`).
- The plugin backend browses with its own small mDNS query code on top of `dns-packet`. It sends each query from a random UDP port, not 5353, once per network interface. mDNS responders answer such queries by unicast, straight back to that port (RFC 6762 §6.7). The questions also set the QU bit, which asks for unicast replies. The plugin never listens on port 5353, so Windows Firewall treats the replies as answers to the plugin's own query and lets them in. The property inspector can't use UDP, so the backend sends it the list of helpers it found.
- The inspector shows three things: the helpers it found, as a list to click; a field for a host name or IP address; and the secret field. The host field is needed because mDNS doesn't cross subnets, and some networks block multicast.
- The plugin keeps the chosen helper in its **global settings**, not per key. It stores names (the instance name, or the host as typed), never a resolved IP. It looks the name up again on every reconnect, so a new IP address from DHCP doesn't break the connection.

## 3. Shared secret

### 3.1 Generation

- The helper generates the secret; users can't choose their own.
- It is **six words** chosen independently and uniformly from the [EFF large wordlist](https://www.eff.org/dice) without its four hyphenated words (`drop-down`, `felt-tip`, `t-shirt`, `yo-yo`): 7,772 words, about 77.5 bits.
- Words come from the operating system's cryptographically secure random source (`SystemRandomNumberGenerator`), never a seeded generator.
- The helper shows the words lowercase and joined by hyphens, with a copy button: `abacus-bagel-cactus-dolphin-eclipse-fossil`.
- With the secret the helper also generates a **salt**: 16 random bytes from the same source.
- "New secret" replaces both. A paired plugin then fails authentication until the user enters the new words.

### 3.2 Normalisation

Before deriving the key, the plugin normalises what the user typed or pasted: lowercase it, trim it, and replace every run of whitespace and hyphens with a single `-`. `  Abacus  bagel-CACTUS dolphin eclipse  fossil ` normalises to `abacus-bagel-cactus-dolphin-eclipse-fossil`. The helper's own words are already normalised.

### 3.3 Key derivation

The **secret key** `K` is derived from the UTF-8 bytes of the normalised words:

```
K = scrypt(password = normalised words, salt, N = 2^17, r = 8, p = 1, length = 32 bytes)
```

- scrypt is a key derivation function (KDF) built to be slow and to need a lot of memory: 128 MiB with these parameters. That makes each guess against a recorded handshake expensive.
- Node: `crypto.scrypt`, with `maxmem` raised to 256 MiB. The default limit of 32 MiB is too low for these parameters. Swift: `KDF.Scrypt` from swift-crypto's `CryptoExtras`, on macOS and Linux.
- Derivation takes a noticeable fraction of a second. The helper derives `K` once, when it creates the secret. The plugin derives it once per (secret, salt) pair and keeps it in memory.

### 3.4 Storage

- **Helper:** the words, salt and `K` live in a file only the user can read (mode `0600`), or in the system keyring. The Linux helper uses the file, `$XDG_CONFIG_HOME/wowbars-helper/secret`. The macOS helper uses the login keychain: a generic password with service `cc.matos.streamdeck.wowbars.helper` and account `network-secret`.
- **Plugin:** the words live in the plugin's global settings. The Stream Deck app keeps them in plain text on disk, because plugins have no secrets API. The README must say this.

## 4. Handshake

All values below are base64 (RFC 4648, with padding). `HMAC` is HMAC-SHA256, a keyed hash that only a holder of the key can compute. `‖` is byte concatenation. Labels are ASCII bytes.

```
helper                                               plugin
  │  hello  {version: 2, auth: "hmac-sha256",          │
  │          salt, nonce: Nh}                  ───────▶ │
  │                                                     │  K = scrypt(words, salt)
  │ ◀───────  auth {nonce: Np, mac: Mc}                 │  Mc = HMAC(K, "wowbars-v2 client" ‖ Nh ‖ Np)
  │  check Mc                                           │
  │  welcome {mac: Ms}                         ───────▶ │  Ms = HMAC(K, "wowbars-v2 server" ‖ Nh ‖ Np)
  │                                                     │  check Ms
  │  both: S = HMAC(K, "wowbars-v2 session" ‖ Nh ‖ Np)  │
  │  signed envelopes (§5) in both directions           │
```

| Message | Direction | Fields |
|---|---|---|
| `hello` | helper → plugin | `version`: `2`. `auth`: `"hmac-sha256"`, or `"none"` for a loopback connection. With `"hmac-sha256"` also `salt` (16 bytes) and `nonce` (`Nh`, 32 random bytes, new for every connection). |
| `auth` | plugin → helper | `nonce` (`Np`, 32 random bytes, new for every connection), `mac` (`Mc`). |
| `welcome` | helper → plugin | `mac` (`Ms`). |
| `error` | helper → plugin | `code`: `"auth-failed"`, `"rate-limited"` or `"timeout"`. Sent just before the helper closes the connection. |

- Each side checks the other's MAC with a constant-time comparison. Checking `Mc` proves the plugin knows the secret. Checking `Ms` proves the helper does, so a rogue helper on the network can't pose as the real one.
- The helper sends no `slot` message and acts on no `press` message before the handshake succeeds. The plugin shows nothing from a helper whose `Ms` doesn't verify.
- With `auth: "none"` there is no `auth` or `welcome`, and messages are not wrapped (§6, exactly as in version 1).
- If the plugin has no secret configured and receives `auth: "hmac-sha256"`, it doesn't connect; the inspector shows "This helper needs its secret".

## 5. Signed envelopes

After `welcome`, every frame in both directions is an envelope:

```json
{ "seq": 0, "msg": "{\"type\":\"press\",\"slot\":12}", "mac": "<base64>" }
```

| Field | Meaning |
|---|---|
| `seq` | Sequence number. It starts at 0 in each direction after `welcome` and goes up by 1 with every frame. |
| `msg` | The message (§6) as a JSON string. Signing its exact text avoids canonicalising JSON. |
| `mac` | `HMAC(S, D ‖ seq ‖ msg)`, where `D` is the byte `H` (0x48) for helper → plugin or `P` (0x50) for plugin → helper, `seq` is an unsigned 64-bit big-endian integer and `msg` is its UTF-8 bytes. |

- The receiver checks `mac` (constant-time) **before** parsing `msg`.
- The receiver closes the connection on a bad `mac`, or on a `seq` other than the next one it expects. WebSocket over TCP delivers frames in order, so a gap or repeat means tampering or replay.
- The direction byte stops a frame from being reflected back to the side that sent it. The nonces are new on every connection, so frames recorded from one connection fail in any other.

## 6. Messages

The same as in version 1, sent bare with `auth: "none"` or inside envelopes after authentication.

### Helper → plugin

| Type | Fields | When |
|---|---|---|
| `slot` | `slot`: 0–59, `image`: PNG data URL (144 × 144) | After the handshake, once per slot that has an image; then whenever a slot's appearance changes |

Slots follow the strip format ([`strip-format.md`](strip-format.md) §5.1): 0–11 bar 1, 12–23 bar 2, 24–35 bar 3, 36–47 bar 4, 48–59 bar 5. The helper draws the whole key (icon, unusable dimming, not-enough-mana tint, proc-glow border, count); the plugin only displays it. Keys fade when the helper has no live data from the game.

### Plugin → helper

| Type | Fields | When |
|---|---|---|
| `press` | `slot`: 0–59 | A key showing that slot was pressed |

The helper sends that slot's keybind (strip format §9) to the WoW process. The receiver ignores messages that do not parse, have an unknown `type` or carry an out-of-range slot. On an authenticated connection it still checks their `mac` and counts their `seq` first.

## 7. Limits

- **Handshake timeout.** The helper sends `error` `"timeout"` and closes if no valid `auth` arrives within 10 s of `hello`.
- **Rate limit.** After 5 failed handshakes from one address within 60 s, the helper refuses new connections from that address for 60 s (`error` `"rate-limited"`, then close).
- **Messages to the user.** The helper says why a connection failed (wrong secret, timeout, rate-limited, port blocked by the firewall). The inspector says why it can't connect (no secret, wrong secret, helper too old, helper not found).

## 8. Compatibility with version 1

| Helper | Plugin | Connection | Result |
|---|---|---|---|
| v2 | v1 | loopback | Works. The helper sends `hello` with `auth: "none"`, and v1 plugins ignore the `version` field (`plugin/src/protocol.ts` parses it without checking it). |
| v2 | v1 | network | A v1 plugin can't authenticate, and it can't be changed to say why. The helper times out after 10 s and shows "A Stream Deck plugin at <address> didn't authenticate. It may be an old version: update the plugin." |
| v1 | v2 | loopback, no secret set | Works: the plugin accepts `hello` version 1 and behaves as version 1. |
| v1 | v2 | remote helper set | Doesn't connect. The inspector shows "The helper is too old (protocol 1): update the helper." |

## 9. Test vectors

[`deck-protocol-vectors.json`](deck-protocol-vectors.json) holds a fixed secret, salt and nonces with the expected `K`, `Mc`, `Ms`, `S` and three envelopes. Node's `crypto` generated them, and OpenSSL 3.5 reproduced them independently. The Swift tests (`helper/Tests/DeckLinkTests/DeckAuthTests.swift`) and the TypeScript tests (`plugin/test/auth.test.ts`) both read this file and reproduce every value. There are no copies, so the two can't drift apart.

## 10. Security notes

- **What it protects against:** someone on the same network who can read and send traffic. Without the secret they can't press keys in WoW, feed the plugin images, pose as the helper, or replay recorded traffic.
- **What it doesn't protect:** the content of messages. Anyone on the network can read key images and slot numbers. They aren't secret, so the protocol doesn't encrypt them. It also can't help if either machine is compromised, or if someone on the network blocks traffic.
- **Quantum computers:** the protocol uses no public-key cryptography, so Shor's algorithm has nothing to break. Grover's algorithm at best halves the security of HMAC-SHA256 and does not usefully speed up guessing a 77-bit secret behind scrypt.
- **The weakest point is the secret.** That's why users can't choose it, and why it is long (§3.1). Someone who records one handshake can guess offline. Each guess costs one scrypt derivation.
