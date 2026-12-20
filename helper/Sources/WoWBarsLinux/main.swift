import AvahiAdvertiser
import DeckLink
import Dispatch
import Foundation

// The Linux helper: runs headless, from a terminal or as a systemd user service.

let usage = """
    Usage: wowbars-helper [--network]
           wowbars-helper secret
           wowbars-helper new-secret

      (no command)  Run the helper. It serves the Stream Deck plugin on this computer.
      --network     Also let a Stream Deck on another computer connect, with the secret.
      secret        Show the secret, creating it if there is none.
      new-secret    Replace the secret. Paired plugins then need the new one.
    """

/// Where the secret lives: $XDG_CONFIG_HOME/wowbars-helper/secret, mode 0600.
let secretURL: URL = {
    let config =
        ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
    return config.appendingPathComponent("wowbars-helper/secret")
}()

func fail(_ message: String) -> Never {
    logLine(message)
    exit(1)
}

/// The stored secret, or a new one, saved first.
func loadOrCreateSecret(replace: Bool = false) -> DeckSecret {
    do {
        if !replace, let secret = try DeckSecret.load(from: secretURL) { return secret }
        let secret = try DeckSecret.generate()
        try secret.save(to: secretURL)
        return secret
    } catch {
        fail("Can't read or create the secret in \(secretURL.path): \(error)")
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments {
case ["secret"]:
    print(loadOrCreateSecret().words)
    exit(0)
case ["new-secret"]:
    print(loadOrCreateSecret(replace: true).words)
    logLine("Restart the helper to use the new secret, for example: systemctl --user restart wowbars-helper")
    exit(0)
case [], ["--network"]:
    break
case ["--help"], ["-h"]:
    print(usage)
    exit(0)
default:
    fail(usage)
}

let network = arguments == ["--network"]
let helper = Helper(secret: network ? loadOrCreateSecret() : nil)
helper.start()
// In network mode, plugins on other computers find the helper through mDNS.
let advertiser = network ? AvahiAdvertiser(port: DeckMessage.defaultPort) : nil
if network {
    logLine("WoW Bars Helper: waiting for Stream Deck plugins on port \(DeckMessage.defaultPort), on every network")
    logLine("Plugins on other computers need the secret. Show it with: wowbars-helper secret")
    advertiser?.onNotice = { logLine($0) }
    advertiser?.start()
} else {
    logLine("WoW Bars Helper: waiting for the Stream Deck plugin on 127.0.0.1:\(DeckMessage.defaultPort)")
}

// Stop cleanly on Ctrl-C and on `systemctl --user stop`, so the plugin sees the connection close.
let signals = [SIGINT, SIGTERM].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        advertiser?.stop()
        helper.stop()
        exit(0)
    }
    source.resume()
    return source
}

dispatchMain()
