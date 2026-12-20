import Dispatch
import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import Testing

@testable import DeckLink

@Suite struct DeckMessageTests {
    @Test func roundTripsEveryMessage() {
        let salt = Data(repeating: 1, count: 16)
        let nonce = Data(repeating: 2, count: 32)
        for m in [
            DeckMessage.slot(slot: 3, image: "data:x"), .hello(version: 1), .press(slot: 59),
            .hello(version: 2, auth: .hmac(salt: salt, nonce: nonce)), .auth(nonce: nonce, mac: salt),
            .welcome(mac: salt), .error(code: "auth-failed"),
        ] {
            #expect(DeckMessage.decode(m.encoded()) == m)
        }
    }

    @Test func decodesThePluginsPressMessage() {
        #expect(DeckMessage.decode(Data(#"{"type":"press","slot":12}"#.utf8)) == .press(slot: 12))
    }

    @Test func rejectsBadMessages() {
        for text in [
            #"{"type":"press"}"#, #"{"type":"press","slot":60}"#, #"{"type":"press","slot":-1}"#,
            #"{"type":"slot","slot":1}"#, #"{"type":"dance"}"#, "not json",
        ] {
            #expect(DeckMessage.decode(Data(text.utf8)) == nil, "\(text)")
        }
    }

    @Test func helloDefaultsToVersionZero() {
        #expect(DeckMessage.decode(Data(#"{"type":"hello"}"#.utf8)) == .hello(version: 0))
    }

    @Test func helloSaysWhetherToAuthenticate() throws {
        let bare = try JSONSerialization.jsonObject(with: DeckMessage.hello(version: 2).encoded()) as? [String: Any]
        #expect(bare?["auth"] as? String == "none")
        let hmac = DeckMessage.hello(version: 2, auth: .hmac(salt: Data([1]), nonce: Data([2]))).encoded()
        let fields = try JSONSerialization.jsonObject(with: hmac) as? [String: Any]
        #expect(fields?["auth"] as? String == "hmac-sha256")
        #expect(fields?["salt"] as? String == "AQ==")
        // hmac-sha256 without its salt and nonce can't be used.
        #expect(DeckMessage.decode(Data(#"{"type":"hello","version":2,"auth":"hmac-sha256"}"#.utf8)) == nil)
    }
}

/// Collects values from callbacks so a test can wait for them.
final class Inbox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []

    func put(_ item: T) {
        lock.withLock { items.append(item) }
    }

    /// The items collected so far.
    func snapshot() -> [T] {
        lock.withLock { items }
    }

    /// Waits up to `timeout` seconds until `ready` holds for the collected items.
    func wait(timeout: Double = 5, until ready: ([T]) -> Bool) async -> [T] {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let now = lock.withLock { items }
            if ready(now) || Date() > deadline { return now }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

/// A plugin stand-in: a SwiftNIO WebSocket client. (Foundation's client needs libcurl
/// with WebSocket support on Linux, which the Swift container images don't have.)
final class Client: @unchecked Sendable {
    private let channel: Channel
    private let inbox = Inbox<String>()
    private var taken = 0

    init(port: Int) async throws {
        let inbox = inbox
        let upgraded = MultiThreadedEventLoopGroup.singleton.next().makePromise(of: Void.self)
        let upgrader = NIOWebSocketClientUpgrader(upgradePipelineHandler: { channel, _ in
            channel.eventLoop.makeCompletedFuture {
                try channel.pipeline.syncOperations.addHandler(Collector(inbox: inbox))
                upgraded.succeed()
            }
        })
        channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    // Forward the bytes that arrive with the upgrade response: the server
                    // sends hello at once, and dropping them would lose it.
                    try channel.pipeline.syncOperations.addHTTPClientHandlers(
                        leftOverBytesStrategy: .forwardBytes, withClientUpgrade: (upgraders: [upgrader], completionHandler: { _ in }))
                    try channel.pipeline.syncOperations.addHandler(UpgradeRequest(port: port))
                }
            }
            .connect(host: "127.0.0.1", port: port).get()
        try await upgraded.futureResult.get()
    }

    /// The next message from the server, or nil if none arrives within 5 s.
    func receive() async -> DeckMessage? {
        await receiveText().flatMap { DeckMessage.decode(Data($0.utf8)) }
    }

    /// The next frame's text, or nil if none arrives within 5 s.
    func receiveText() async -> String? {
        let items = await inbox.wait { $0.count > self.taken }
        guard items.count > taken else { return nil }
        taken += 1
        return items[taken - 1]
    }

    /// Whether the server closes the connection within 5 s.
    func closes() async -> Bool {
        let closed = Inbox<Bool>()
        channel.closeFuture.whenComplete { _ in closed.put(true) }
        return await !closed.wait { !$0.isEmpty }.isEmpty
    }

    func send(_ text: String) async throws {
        var buffer = channel.allocator.buffer(capacity: text.utf8.count)
        buffer.writeString(text)
        let frame = WebSocketFrame(fin: true, opcode: .text, maskKey: .random(), data: buffer)
        try await channel.writeAndFlush(frame).get()
    }

    func close() {
        channel.close(promise: nil)
    }
}

/// Asks for the WebSocket upgrade by hand and returns, as text, every byte the server sends,
/// and whether the server closed the connection within 5 s. Frames from the server aren't
/// masked, so their JSON shows in the text as it is.
func rawUpgrade(port: Int) async throws -> (String, Bool) {
    let done = MultiThreadedEventLoopGroup.singleton.next().makePromise(of: (String, Bool).self)
    let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
        .channelInitializer { channel in
            channel.eventLoop.makeCompletedFuture {
                try channel.pipeline.syncOperations.addHandler(RawReader(done: done))
            }
        }
        .connect(host: "127.0.0.1", port: port).get()
    let request =
        "GET / HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
        + "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n"
    try await channel.writeAndFlush(ByteBuffer(string: request)).get()
    return try await done.futureResult.get()
}

/// Collects raw bytes until the connection closes, or closes it itself after 5 s.
private final class RawReader: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer

    let done: EventLoopPromise<(String, Bool)>
    private var bytes: [UInt8] = []
    private var timedOut = false

    init(done: EventLoopPromise<(String, Bool)>) { self.done = done }

    func channelActive(context: ChannelHandlerContext) {
        let loop = context.eventLoop
        let channel = context.channel
        loop.scheduleTask(in: .seconds(5)) {
            self.timedOut = true
            channel.close(promise: nil)
        }
        context.fireChannelActive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var buffer = unwrapInboundIn(data)
        bytes += buffer.readBytes(length: buffer.readableBytes) ?? []
    }

    func channelInactive(context: ChannelHandlerContext) {
        done.succeed((String(decoding: bytes, as: UTF8.self), !timedOut))
    }
}

/// Sends the HTTP upgrade request once connected, then leaves the pipeline.
private final class UpgradeRequest: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = HTTPClientResponsePart
    typealias OutboundOut = HTTPClientRequestPart

    let port: Int
    init(port: Int) { self.port = port }

    func channelActive(context: ChannelHandlerContext) {
        var headers = HTTPHeaders()
        headers.add(name: "Host", value: "127.0.0.1:\(port)")
        headers.add(name: "Content-Length", value: "0")
        let head = HTTPRequestHead(version: .http1_1, method: .GET, uri: "/", headers: headers)
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
        context.pipeline.syncOperations.removeHandler(context: context, promise: nil)
    }
}

/// Collects the text frames the server sends.
private final class Collector: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = WebSocketFrame

    let inbox: Inbox<String>
    init(inbox: Inbox<String>) { self.inbox = inbox }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        if frame.opcode == .text {
            inbox.put(String(decoding: frame.unmaskedData.readableBytesView, as: UTF8.self))
        }
    }
}

@Suite(.serialized) struct DeckServerTests {
    let queue = DispatchQueue(label: "DeckServerTests")

    /// Starts a server on a free port and waits until it listens.
    func started(_ server: DeckServer) async throws -> Int {
        server.start()
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let port = server.localPort { return port }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw CancellationError()
    }

    @Test func greetsThenSendsTheLatestImages() async throws {
        let server = DeckServer(port: 0, callbackQueue: queue)
        defer { server.stop() }
        server.update(slot: 5, image: "data:five")
        server.update(slot: 2, image: "data:two-old")
        server.update(slot: 2, image: "data:two")
        let client = try await Client(port: try await started(server))
        defer { client.close() }

        #expect(await client.receive() == .hello(version: DeckMessage.protocolVersion))
        #expect(await client.receive() == .slot(slot: 2, image: "data:two"))
        #expect(await client.receive() == .slot(slot: 5, image: "data:five"))

        server.update(slot: 59, image: "data:new")
        #expect(await client.receive() == .slot(slot: 59, image: "data:new"))
    }

    @Test func reportsPressesAndIgnoresBadMessages() async throws {
        let server = DeckServer(port: 0, callbackQueue: queue)
        let presses = Inbox<Int>()
        server.onPress = { presses.put($0) }
        defer { server.stop() }
        let client = try await Client(port: try await started(server))
        defer { client.close() }
        _ = await client.receive()  // hello

        try await client.send("not json")
        try await client.send(#"{"type":"press","slot":60}"#)
        try await client.send(#"{"type":"press","slot":12}"#)
        #expect(await presses.wait { $0.count >= 1 } == [12])
    }

    @Test func countsConnectedPlugins() async throws {
        let server = DeckServer(port: 0, callbackQueue: queue)
        let counts = Inbox<Int>()
        server.onClientsChanged = { counts.put($0) }
        defer { server.stop() }
        let port = try await started(server)

        let a = try await Client(port: port)
        _ = await a.receive()
        let b = try await Client(port: port)
        _ = await b.receive()
        #expect(await counts.wait { $0.last == 2 }.last == 2)

        a.close()
        #expect(await counts.wait { $0.last == 1 }.last == 1)
        b.close()
        #expect(await counts.wait { $0.last == 0 }.last == 0)
    }

    @Test func retriesWhileThePortIsTaken() async throws {
        let first = DeckServer(port: 0, callbackQueue: queue)
        let port = try await started(first)
        let second = DeckServer(port: port, callbackQueue: queue)
        defer { second.stop() }
        second.start()
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(second.localPort == nil)

        first.stop()
        let deadline = Date().addingTimeInterval(5)
        while second.localPort == nil && Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(second.localPort == port)
    }

    @Test func listensOnLoopbackOnlyByDefault() {
        let server = DeckServer()
        defer { server.stop() }
        #expect(server.host == "127.0.0.1")
        #expect(server.port == Int(DeckMessage.defaultPort))
    }
}
