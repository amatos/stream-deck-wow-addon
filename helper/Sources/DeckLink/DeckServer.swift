import Dispatch
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket

/// WebSocket server the Stream Deck plugin connects to (docs/deck-protocol.md).
/// Listens on the loopback interface only. Built on SwiftNIO, so it runs on macOS and Linux.
///
/// All state lives on one event loop. Public methods hop onto it, so they are safe to call
/// from any thread. Callbacks run on `callbackQueue`.
public final class DeckServer: @unchecked Sendable {
    /// Called when the plugin reports a key press. Set before `start()`.
    public var onPress: (@Sendable (Int) -> Void)?
    /// Called with the number of connected plugins. Set before `start()`.
    public var onClientsChanged: (@Sendable (Int) -> Void)?

    /// Time between attempts to bind the port, for example while another helper holds it.
    static let retryDelay = TimeAmount.seconds(2)

    let host: String
    let port: Int
    private let callbackQueue: DispatchQueue
    private let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    private let loop: EventLoop

    // Confined to `loop`.
    private var listener: Channel?
    private var clients: [ObjectIdentifier: Channel] = [:]
    private var images: [Int: String] = [:]  // latest image per slot
    private var stopped = false

    /// `port` 0 picks a free port (for tests); `localPort` then reports it.
    public init(host: String = "127.0.0.1", port: Int = Int(DeckMessage.defaultPort), callbackQueue: DispatchQueue = .main) {
        self.host = host
        self.port = port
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
            let channels = [self.listener].compactMap { $0 } + Array(self.clients.values)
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
            for c in self.clients.values { Self.send(message, on: c) }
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
                    }
                case .failure:
                    self.loop.scheduleTask(in: Self.retryDelay) { self.listen() }
                }
            }
    }

    fileprivate func connected(_ c: Channel) {
        guard !stopped else {
            c.close(promise: nil)
            return
        }
        clients[ObjectIdentifier(c)] = c
        Self.send(.hello(version: DeckMessage.protocolVersion), on: c)
        for (slot, image) in images.sorted(by: { $0.key < $1.key }) {
            Self.send(.slot(slot: slot, image: image), on: c)
        }
        reportClients()
    }

    fileprivate func disconnected(_ c: Channel) {
        guard clients.removeValue(forKey: ObjectIdentifier(c)) != nil else { return }
        reportClients()
    }

    fileprivate func received(_ data: Data) {
        guard case .press(let slot) = DeckMessage.decode(data), let onPress else { return }
        callbackQueue.async { onPress(slot) }
    }

    private func reportClients() {
        guard let onClientsChanged else { return }
        let n = clients.count
        callbackQueue.async { onClientsChanged(n) }
    }

    private static func send(_ message: DeckMessage, on c: Channel) {
        let data = message.encoded()
        var buffer = c.allocator.buffer(capacity: data.count)
        buffer.writeBytes(data)
        c.writeAndFlush(WebSocketFrame(fin: true, opcode: .text, data: buffer), promise: nil)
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
            server.received(Data(frame.unmaskedData.readableBytesView))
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
