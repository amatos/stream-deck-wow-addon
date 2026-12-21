import Crypto
import Dispatch
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket

/// WebSocket server the Stream Deck plugin connects to (docs/deck-protocol-v2.md). Built on
/// SwiftNIO, so it runs on macOS and Linux.
///
/// By default it listens on the loopback interface only, and plugins need no secret. In network
/// mode (a `secret` is given) it listens where `host` says. Every connection from another
/// address must then complete the shared-secret handshake, and its messages are signed.
///
/// All state lives on one event loop. Public methods hop onto it, so they are safe to call
/// from any thread. Callbacks run on `callbackQueue`.
public final class DeckServer: @unchecked Sendable {
    /// Called when the plugin reports a key press. Set before `start()`.
    public var onPress: (@Sendable (Int) -> Void)?
    /// Called with the number of connected plugins. Set before `start()`.
    public var onClientsChanged: (@Sendable (Int) -> Void)?
    /// Called with messages for the user: why a plugin couldn't connect, or why the port can't
    /// be used. Set before `start()`.
    public var onNotice: (@Sendable (String) -> Void)?

    /// Time between attempts to bind the port, for example while another helper holds it.
    static let retryDelay = TimeAmount.seconds(2)
    static let nonceLength = 32
    /// Listen on every interface, IPv6 and IPv4, for network mode.
    public static let anyAddress = "::"

    /// The address it listens on.
    public let host: String
    let port: Int
    private let secret: DeckSecret?
    private let key: SymmetricKey?
    private let callbackQueue: DispatchQueue
    private let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    private let loop: EventLoop

    // Confined to `loop`.
    private var listener: Channel?
    private var clients: [ObjectIdentifier: Peer] = [:]
    private var images: [Int: String] = [:]  // latest image per slot
    private var stopped = false
    private var limiter = RateLimiter()
    private var reportedClients = 0
    private var bindFailed = false
    /// Tests: make loopback connections authenticate too.
    var authenticatesLoopback = false
    /// Time a plugin has to authenticate after `hello`. Shorter in tests.
    var handshakeTimeout = TimeAmount.seconds(10)

    /// `port` 0 picks a free port (for tests); `localPort` then reports it. With a `secret`,
    /// connections from other addresses must authenticate; without one they are refused.
    public init(
        host: String = "127.0.0.1", port: Int = Int(DeckMessage.defaultPort), secret: DeckSecret? = nil,
        callbackQueue: DispatchQueue = .main
    ) {
        self.host = host
        self.port = port
        self.secret = secret
        key = secret?.symmetricKey
        self.callbackQueue = callbackQueue
        loop = group.next()
    }

    /// Starts listening, and keeps retrying every 2 s while the port can't be bound.
    public func start() {
        loop.execute { self.listen() }
    }

    /// Stops listening, disconnects every plugin and shuts down the event loop.
    public func stop() {
        let done = loop.submit {
            self.stopped = true
            let channels = [self.listener].compactMap { $0 } + self.clients.values.map(\.channel)
            self.listener = nil
            self.clients = [:]
            return channels
        }
        if let channels = try? done.wait() {
            for c in channels { try? c.close().wait() }
        }
        try? group.syncShutdownGracefully()
    }

    /// The bound port, or nil while not listening.
    public var localPort: Int? {
        try? loop.submit { self.listener?.localAddress?.port }.wait()
    }

    /// Sets a slot's image and sends it to every connected plugin.
    public func update(slot: Int, image: String) {
        loop.execute {
            self.images[slot] = image
            let message = DeckMessage.slot(slot: slot, image: image)
            for peer in self.clients.values where peer.ready { self.send(message, to: peer) }
        }
    }

    // MARK: Loop-confined

    private func listen() {
        guard !stopped, listener == nil else { return }
        let upgrader = NIOWebSocketServerUpgrader(
            shouldUpgrade: { channel, _ in channel.eventLoop.makeSucceededFuture(HTTPHeaders()) },
            upgradePipelineHandler: { channel, _ in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandlers([
                        NIOWebSocketFrameAggregator(
                            minNonFinalFragmentSize: 0, maxAccumulatedFrameCount: 16, maxAccumulatedFrameSize: 1 << 16),
                        ClientHandler(server: self),
                    ])
                }
            })
        ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline(
                    withServerUpgrade: (upgraders: [upgrader], completionHandler: { _ in }))
            }
            .bind(host: host, port: port)
            .whenComplete { result in
                switch result {
                case .success(let channel):
                    if self.stopped {
                        channel.close(promise: nil)
                    } else {
                        self.listener = channel
                        self.bindFailed = false
                    }
                case .failure(let error):
                    if !self.bindFailed {
                        self.bindFailed = true
                        self.notice("Can't listen on port \(self.port) (\(error)). Is another helper running? Trying again every 2 s.")
                    }
                    self.loop.scheduleTask(in: Self.retryDelay) { self.listen() }
                }
            }
    }

    fileprivate func connected(_ c: Channel) {
        guard !stopped else {
            c.close(promise: nil)
            return
        }
        let peer = Peer(channel: c)
        if Self.isLoopback(c.remoteAddress) && !authenticatesLoopback {
            clients[ObjectIdentifier(c)] = peer
            Self.sendBare(.hello(version: DeckMessage.protocolVersion, auth: .none), on: c)
            open(peer)
            return
        }
        guard let secret else {
            c.close(promise: nil)
            return
        }
        if limiter.isBlocked(peer.address, at: Self.now()) {
            // Close once the error is written: closing at once would drop it.
            Self.sendBare(.error(code: "rate-limited"), on: c).whenComplete { _ in c.close(promise: nil) }
            return
        }
        clients[ObjectIdentifier(c)] = peer
        let nonce = DeckSecret.randomBytes(Self.nonceLength)
        peer.helperNonce = nonce
        peer.timeout = loop.scheduleTask(in: handshakeTimeout) {
            self.fail(
                peer, code: "timeout",
                "A Stream Deck plugin at \(peer.address) didn't authenticate. It may be an old version: update the plugin.")
        }
        Self.sendBare(.hello(version: DeckMessage.protocolVersion, auth: .hmac(salt: secret.salt, nonce: nonce)), on: c)
    }

    fileprivate func disconnected(_ c: Channel) {
        guard let peer = clients.removeValue(forKey: ObjectIdentifier(c)) else { return }
        peer.timeout?.cancel()
        reportClients()
    }

    fileprivate func received(_ data: Data, from c: Channel) {
        guard let peer = clients[ObjectIdentifier(c)] else { return }
        if let nonce = peer.helperNonce {
            authenticate(peer, data, helperNonce: nonce)
            return
        }
        var text = data
        if let session = peer.session {
            guard let msg = DeckEnvelope.open(data, session: session, direction: .pluginToHelper, seq: peer.receiveSeq)
            else {
                notice("Closed the connection from \(peer.address): a message had a bad signature or was out of order.")
                close(peer)
                return
            }
            peer.receiveSeq += 1
            text = Data(msg.utf8)
        }
        guard case .press(let slot) = DeckMessage.decode(text), let onPress else { return }
        callbackQueue.async { onPress(slot) }
    }

    /// Checks the plugin's `auth`. On success, proves the helper's side and opens the session.
    private func authenticate(_ peer: Peer, _ data: Data, helperNonce: Data) {
        guard let key, case .auth(let pluginNonce, let mac) = DeckMessage.decode(data),
            pluginNonce.count == Self.nonceLength,
            DeckAuth.isValidClientMAC(mac, key: key, helperNonce: helperNonce, pluginNonce: pluginNonce)
        else {
            fail(peer, code: "auth-failed", "A Stream Deck plugin at \(peer.address) used the wrong secret.")
            return
        }
        peer.timeout?.cancel()
        peer.timeout = nil
        peer.helperNonce = nil
        let proof = DeckAuth.serverMAC(key: key, helperNonce: helperNonce, pluginNonce: pluginNonce)
        Self.sendBare(.welcome(mac: proof), on: peer.channel)
        peer.session = DeckAuth.sessionKey(key: key, helperNonce: helperNonce, pluginNonce: pluginNonce)
        open(peer)
    }

    /// Marks the peer ready and sends it every slot's latest image.
    private func open(_ peer: Peer) {
        peer.ready = true
        for (slot, image) in images.sorted(by: { $0.key < $1.key }) {
            send(.slot(slot: slot, image: image), to: peer)
        }
        reportClients()
    }

    /// Counts a failed handshake, tells the plugin why and closes the connection.
    private func fail(_ peer: Peer, code: String, _ message: String) {
        guard clients[ObjectIdentifier(peer.channel)] != nil else { return }
        if limiter.recordFailure(peer.address, at: Self.now()) {
            notice("\(message) Too many failures: connections from \(peer.address) are refused for a minute.")
        } else {
            notice(message)
        }
        close(peer, after: Self.sendBare(.error(code: code), on: peer.channel))
    }

    /// Forgets the peer now, and closes its connection once `write` is done: closing a channel
    /// fails the writes still pending on it.
    private func close(_ peer: Peer, after write: EventLoopFuture<Void>? = nil) {
        peer.timeout?.cancel()
        clients[ObjectIdentifier(peer.channel)] = nil
        let channel = peer.channel
        if let write {
            write.whenComplete { _ in channel.close(promise: nil) }
        } else {
            channel.close(promise: nil)
        }
        reportClients()
    }

    private func reportClients() {
        let n = clients.values.filter(\.ready).count
        guard n != reportedClients else { return }
        reportedClients = n
        guard let onClientsChanged else { return }
        callbackQueue.async { onClientsChanged(n) }
    }

    private func notice(_ message: String) {
        guard let onNotice else { return }
        callbackQueue.async { onNotice(message) }
    }

    /// Sends a message, in a signed envelope once the peer has authenticated.
    private func send(_ message: DeckMessage, to peer: Peer) {
        guard let session = peer.session else {
            Self.sendBare(message, on: peer.channel)
            return
        }
        Self.sendText(
            DeckEnvelope.seal(message, session: session, direction: .helperToPlugin, seq: peer.sendSeq), on: peer.channel)
        peer.sendSeq += 1
    }

    @discardableResult
    private static func sendBare(_ message: DeckMessage, on c: Channel) -> EventLoopFuture<Void> {
        sendText(message.encoded(), on: c)
    }

    @discardableResult
    private static func sendText(_ data: Data, on c: Channel) -> EventLoopFuture<Void> {
        var buffer = c.allocator.buffer(capacity: data.count)
        buffer.writeBytes(data)
        return c.writeAndFlush(WebSocketFrame(fin: true, opcode: .text, data: buffer))
    }

    static func now() -> Double {
        Double(NIODeadline.now().uptimeNanoseconds) / 1e9
    }

    /// An IPv4 address mapped into IPv6 ("::ffff:192.0.2.1") as plain IPv4, for messages and
    /// the rate limit. Other addresses are unchanged.
    static func plainAddress(_ ip: String) -> String {
        ip.hasPrefix("::ffff:") && ip.contains(".") ? String(ip.dropFirst(7)) : ip
    }

    /// Whether a connection comes from this machine: 127.0.0.0/8, ::1, or IPv4 loopback mapped
    /// into IPv6.
    static func isLoopback(_ address: SocketAddress?) -> Bool {
        guard let ip = address?.ipAddress else { return false }
        return ip.hasPrefix("127.") || ip == "::1" || ip.hasPrefix("::ffff:127.")
    }
}

/// One plugin connection and its handshake state. Confined to the server's event loop, which is
/// why it can be sent to the timeout closure.
private final class Peer: @unchecked Sendable {
    let channel: Channel
    let address: String
    /// Set while the handshake is under way.
    var helperNonce: Data?
    var timeout: Scheduled<Void>?
    /// Set once authenticated; signs envelopes in both directions.
    var session: SymmetricKey?
    var sendSeq: UInt64 = 0
    var receiveSeq: UInt64 = 0
    /// Receives slot images: after `hello` on loopback, after `welcome` otherwise.
    var ready = false

    init(channel: Channel) {
        self.channel = channel
        address = channel.remoteAddress?.ipAddress.map(DeckServer.plainAddress) ?? "an unknown address"
    }
}

/// One plugin connection, after the WebSocket upgrade.
private final class ClientHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = WebSocketFrame
    typealias OutboundOut = WebSocketFrame

    private let server: DeckServer

    init(server: DeckServer) {
        self.server = server
    }

    // The channel is already active when the upgrade adds this handler.
    func handlerAdded(context: ChannelHandlerContext) {
        server.connected(context.channel)
    }

    func channelInactive(context: ChannelHandlerContext) {
        server.disconnected(context.channel)
        context.fireChannelInactive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        switch frame.opcode {
        case .text:
            server.received(Data(frame.unmaskedData.readableBytesView), from: context.channel)
        case .ping:
            let pong = WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData)
            context.writeAndFlush(wrapOutboundOut(pong), promise: nil)
        case .connectionClose:
            context.close(promise: nil)
        default:
            break
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
