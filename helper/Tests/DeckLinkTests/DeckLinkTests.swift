import Dispatch
import Foundation
import Testing

@testable import DeckLink

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

@Suite struct DeckMessageTests {
    @Test func roundTripsEveryMessage() {
        for m in [DeckMessage.slot(slot: 3, image: "data:x"), .hello(version: 1), .press(slot: 59)] {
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
}

/// Collects values from callbacks so a test can wait for them.
final class Inbox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []

    func put(_ item: T) {
        lock.withLock { items.append(item) }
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

/// A plugin stand-in: a Foundation WebSocket client.
struct Client {
    let task: URLSessionWebSocketTask

    init(port: Int) {
        task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.resume()
    }

    func receive() async throws -> DeckMessage? {
        switch try await task.receive() {
        case .string(let text): return DeckMessage.decode(Data(text.utf8))
        case .data(let data): return DeckMessage.decode(data)
        @unknown default: return nil
        }
    }

    func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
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
        let client = Client(port: try await started(server))
        defer { client.close() }

        #expect(try await client.receive() == .hello(version: DeckMessage.protocolVersion))
        #expect(try await client.receive() == .slot(slot: 2, image: "data:two"))
        #expect(try await client.receive() == .slot(slot: 5, image: "data:five"))

        server.update(slot: 59, image: "data:new")
        #expect(try await client.receive() == .slot(slot: 59, image: "data:new"))
    }

    @Test func reportsPressesAndIgnoresBadMessages() async throws {
        let server = DeckServer(port: 0, callbackQueue: queue)
        let presses = Inbox<Int>()
        server.onPress = { presses.put($0) }
        defer { server.stop() }
        let client = Client(port: try await started(server))
        defer { client.close() }
        _ = try await client.receive()  // hello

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

        let a = Client(port: port)
        _ = try await a.receive()
        let b = Client(port: port)
        _ = try await b.receive()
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
