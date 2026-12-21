import BonjourAdvertiser
import DeckLink
import Dispatch
import Foundation

/// Serves the Stream Deck plugin, on this computer only or also on the network, and switches
/// between the two while the app runs.
///
/// A `DeckServer` keeps its host and secret for life, so a switch, or a new secret, replaces the
/// server. Plugins connected to the old one reconnect, and the new one sends them every key
/// image again. In network mode the helper is also advertised over mDNS.
///
/// Safe to call from any thread. Callbacks run on `callbackQueue`.
public final class DeckHost: @unchecked Sendable {
    /// Called when the plugin reports a key press. Set before `start(secret:)`.
    public var onPress: (@Sendable (Int) -> Void)?
    /// Called with the number of connected plugins. Set before `start(secret:)`.
    public var onClientsChanged: (@Sendable (Int) -> Void)?
    /// Called with messages for the user, from the server and the advertiser. Set before
    /// `start(secret:)`.
    public var onNotice: (@Sendable (String) -> Void)?

    let port: Int
    private let advertises: Bool
    private let callbackQueue: DispatchQueue
    private let lock = NSLock()
    // Guarded by `lock`.
    private var server: DeckServer?
    private var advertiser: BonjourAdvertiser?
    private var images: [Int: String] = [:]

    /// `port` 0 picks a free port, and `advertises` false skips mDNS (both for tests).
    public init(port: Int = Int(DeckMessage.defaultPort), advertises: Bool = true, callbackQueue: DispatchQueue = .main) {
        self.port = port
        self.advertises = advertises
        self.callbackQueue = callbackQueue
    }

    /// Starts serving, or starts again: on this computer only without a secret, on every network
    /// with one. Plugins connected before are disconnected and reconnect by themselves.
    public func start(secret: DeckSecret?) {
        let hadServer = stopCurrent()
        if hadServer, let onClientsChanged { callbackQueue.async { onClientsChanged(0) } }

        let server = DeckServer(
            host: secret == nil ? "127.0.0.1" : DeckServer.anyAddress, port: port, secret: secret, callbackQueue: callbackQueue)
        server.onPress = onPress
        server.onClientsChanged = onClientsChanged
        server.onNotice = onNotice
        let advertiser = secret != nil && advertises ? BonjourAdvertiser(port: UInt16(port)) : nil
        advertiser?.onNotice = onNotice
        lock.withLock {
            for (slot, image) in images { server.update(slot: slot, image: image) }
            self.server = server
            self.advertiser = advertiser
        }
        server.start()
        advertiser?.start()
    }

    /// Stops serving and withdraws the advertisement.
    public func stop() {
        stopCurrent()
    }

    /// Sets a slot's image and sends it to every connected plugin. Kept for the next server too.
    public func update(slot: Int, image: String) {
        lock.withLock {
            images[slot] = image
            server?.update(slot: slot, image: image)
        }
    }

    /// The bound port, or nil while not listening.
    public var localPort: Int? {
        lock.withLock { server }?.localPort
    }

    /// Tests: the address the current server listens on, and whether it advertises.
    var listening: (host: String, advertised: Bool)? {
        lock.withLock { server.map { ($0.host, advertiser != nil) } }
    }

    /// Stops the current server and advertiser, if any. Returns whether there was a server.
    @discardableResult
    private func stopCurrent() -> Bool {
        let (server, advertiser) = lock.withLock {
            defer {
                self.server = nil
                self.advertiser = nil
            }
            return (self.server, self.advertiser)
        }
        advertiser?.stop()
        server?.stop()
        return server != nil
    }
}
