import Crypto
import Dispatch
import Foundation
import NIOCore
import Testing

@testable import DeckLink

@Suite struct DeckSecretTests {
    @Test func theWordlistIsTheEFFLargeListWithoutHyphens() {
        #expect(EFFWordlist.words.count == 7772)
        #expect(Set(EFFWordlist.words).count == 7772)
        #expect(EFFWordlist.words.first == "abacus" && EFFWordlist.words.last == "zoom")
        #expect(EFFWordlist.words.allSatisfy { $0.allSatisfy { $0.isLowercase && $0.isLetter } })
    }

    @Test func generatesSixWordsASaltAndTheirKey() throws {
        let secret = try DeckSecret.generate()
        let words = secret.words.split(separator: "-")
        #expect(words.count == 6)
        #expect(words.allSatisfy { EFFWordlist.words.contains($0) })
        #expect(secret.salt.count == 16)
        let key = try DeckAuth.secretKey(words: secret.words, salt: secret.salt)
        #expect(secret.key == key.withUnsafeBytes { Data($0) })
    }

    @Test func randomBytesDiffer() {
        #expect(DeckSecret.randomBytes(32).count == 32)
        #expect(DeckSecret.randomBytes(32) != DeckSecret.randomBytes(32))
    }

    @Test func savesToAFileOnlyTheUserCanRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wowbars-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("config/secret")
        #expect(try DeckSecret.load(from: url) == nil)

        let secret = DeckSecret(words: "a-b-c-d-e-f", salt: Data([1, 2]), key: Data([3, 4]))
        try secret.save(to: url)
        #expect(try DeckSecret.load(from: url) == secret)
        let file = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((file[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let dir = try FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)
        #expect((dir[.posixPermissions] as? NSNumber)?.intValue == 0o700)

        // Saving again replaces the secret.
        let next = DeckSecret(words: "g-h-i-j-k-l", salt: Data([5]), key: Data([6]))
        try next.save(to: url)
        #expect(try DeckSecret.load(from: url) == next)
    }
}

@Suite struct RateLimiterTests {
    @Test func blocksAfterFiveFailuresInAMinute() {
        var limiter = RateLimiter()
        let early = (0..<4).map { limiter.recordFailure("a", at: Double($0)) }
        #expect(early == [false, false, false, false])
        #expect(!limiter.isBlocked("a", at: 4))
        let fifth = limiter.recordFailure("a", at: 4)
        #expect(fifth)
        #expect(limiter.isBlocked("a", at: 5))
        #expect(!limiter.isBlocked("b", at: 5))
        #expect(limiter.isBlocked("a", at: 63))
        #expect(!limiter.isBlocked("a", at: 64.5))
    }

    @Test func forgetsOldFailures() {
        var limiter = RateLimiter()
        for t in 0..<4 { limiter.recordFailure("a", at: Double(t)) }
        let late = limiter.recordFailure("a", at: 70)
        #expect(!late)
        #expect(!limiter.isBlocked("a", at: 70))
    }
}

@Suite struct DeckEnvelopeTests {
    let session = SymmetricKey(data: Data(repeating: 7, count: 32))

    @Test func opensWhatItSeals() {
        let data = DeckEnvelope.seal(.press(slot: 12), session: session, direction: .pluginToHelper, seq: 3)
        let msg = DeckEnvelope.open(data, session: session, direction: .pluginToHelper, seq: 3)
        #expect(msg.flatMap { DeckMessage.decode(Data($0.utf8)) } == .press(slot: 12))
    }

    @Test func rejectsTheWrongSequenceDirectionKeyOrText() throws {
        let data = DeckEnvelope.seal(.press(slot: 12), session: session, direction: .pluginToHelper, seq: 3)
        #expect(DeckEnvelope.open(data, session: session, direction: .pluginToHelper, seq: 4) == nil)
        #expect(DeckEnvelope.open(data, session: session, direction: .helperToPlugin, seq: 3) == nil)
        let other = SymmetricKey(data: Data(repeating: 8, count: 32))
        #expect(DeckEnvelope.open(data, session: other, direction: .pluginToHelper, seq: 3) == nil)
        var envelope = try JSONDecoder().decode(DeckEnvelope.self, from: data)
        envelope.msg = envelope.msg.replacingOccurrences(of: "12", with: "13")
        let tampered = try JSONEncoder().encode(envelope)
        #expect(DeckEnvelope.open(tampered, session: session, direction: .pluginToHelper, seq: 3) == nil)
        #expect(DeckEnvelope.open(Data("{}".utf8), session: session, direction: .pluginToHelper, seq: 3) == nil)
    }
}

@Suite(.serialized) struct NetworkModeServerTests {
    let queue = DispatchQueue(label: "NetworkModeServerTests")
    // A fixed secret, so the tests skip the slow key derivation.
    let secret = DeckSecret(
        words: "abacus-bagel-cactus-dolphin-eclipse-fossil", salt: Data(repeating: 1, count: 16),
        key: Data(repeating: 9, count: 32))

    func server(timeout: TimeAmount = .seconds(10)) -> DeckServer {
        let server = DeckServer(port: 0, secret: secret, callbackQueue: queue)
        server.authenticatesLoopback = true
        server.handshakeTimeout = timeout
        return server
    }

    func started(_ server: DeckServer) async throws -> Int {
        server.start()
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let port = server.localPort { return port }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw CancellationError()
    }

    /// Reads `hello`, answers with `auth` made from `key`, and returns the helper's nonce and
    /// the plugin's.
    func authenticate(_ client: Client, key: SymmetricKey) async throws -> (Data, Data) {
        guard case .hello(2, .hmac(let salt, let nh)) = await client.receive() else {
            throw CancellationError()
        }
        #expect(salt == secret.salt)
        #expect(nh.count == 32)
        let np = DeckSecret.randomBytes(32)
        let mac = DeckAuth.clientMAC(key: key, helperNonce: nh, pluginNonce: np)
        try await client.send(String(decoding: DeckMessage.auth(nonce: np, mac: mac).encoded(), as: UTF8.self))
        return (nh, np)
    }

    @Test func authenticatesBothSidesThenSignsEveryMessage() async throws {
        let server = server()
        let presses = Inbox<Int>()
        let counts = Inbox<Int>()
        server.onPress = { presses.put($0) }
        server.onClientsChanged = { counts.put($0) }
        defer { server.stop() }
        server.update(slot: 4, image: "data:four")
        let client = try await Client(port: try await started(server))
        defer { client.close() }

        let key = secret.symmetricKey
        let (nh, np) = try await authenticate(client, key: key)
        guard case .welcome(let ms) = await client.receive() else {
            Issue.record("no welcome")
            return
        }
        #expect(DeckAuth.isValidServerMAC(ms, key: key, helperNonce: nh, pluginNonce: np))
        #expect(await counts.wait { $0.last == 1 }.last == 1)

        let session = DeckAuth.sessionKey(key: key, helperNonce: nh, pluginNonce: np)
        let first = try #require(await client.receiveText())
        let slot = DeckEnvelope.open(Data(first.utf8), session: session, direction: .helperToPlugin, seq: 0)
        #expect(slot.flatMap { DeckMessage.decode(Data($0.utf8)) } == .slot(slot: 4, image: "data:four"))
        server.update(slot: 5, image: "data:five")
        let second = try #require(await client.receiveText())
        #expect(DeckEnvelope.open(Data(second.utf8), session: session, direction: .helperToPlugin, seq: 1) != nil)

        for (seq, slot) in [(0, 12), (1, 13)] {
            let envelope = DeckEnvelope.seal(.press(slot: slot), session: session, direction: .pluginToHelper, seq: UInt64(seq))
            try await client.send(String(decoding: envelope, as: UTF8.self))
        }
        #expect(await presses.wait { $0.count >= 2 } == [12, 13])
    }

    @Test func closesOnAReplayedEnvelope() async throws {
        let server = server()
        let notices = Inbox<String>()
        server.onNotice = { notices.put($0) }
        defer { server.stop() }
        let client = try await Client(port: try await started(server))
        let (nh, np) = try await authenticate(client, key: secret.symmetricKey)
        _ = await client.receive()  // welcome
        let session = DeckAuth.sessionKey(key: secret.symmetricKey, helperNonce: nh, pluginNonce: np)
        let envelope = DeckEnvelope.seal(.press(slot: 3), session: session, direction: .pluginToHelper, seq: 0)
        try await client.send(String(decoding: envelope, as: UTF8.self))
        try await client.send(String(decoding: envelope, as: UTF8.self))
        #expect(await client.closes())
        #expect(await notices.wait { !$0.isEmpty }.first?.contains("bad signature") == true)
    }

    @Test func refusesTheWrongSecretAndThenRateLimits() async throws {
        let server = server()
        let notices = Inbox<String>()
        let counts = Inbox<Int>()
        server.onNotice = { notices.put($0) }
        server.onClientsChanged = { counts.put($0) }
        defer { server.stop() }
        let port = try await started(server)
        let wrong = SymmetricKey(data: Data(repeating: 1, count: 32))

        for _ in 0..<5 {
            let client = try await Client(port: port)
            _ = try await authenticate(client, key: wrong)
            #expect(await client.receive() == .error(code: "auth-failed"))
            #expect(await client.closes())
        }
        #expect(await notices.wait { $0.count >= 5 }.first?.contains("wrong secret") == true)
        #expect(notices.snapshot().last?.contains("refused for a minute") == true)

        // Blocked: the right secret doesn't help for a minute.
        // The helper answers the upgrade with the error and closes at once. NIO's client upgrade
        // can lose bytes that arrive with the close, so read the raw reply.
        let (reply, closed) = try await rawUpgrade(port: port)
        #expect(reply.hasPrefix("HTTP/1.1 101"))
        #expect(reply.contains(#""rate-limited""#))
        #expect(closed)
        #expect(counts.snapshot().isEmpty)
    }

    @Test func timesOutAPluginThatDoesNotAuthenticate() async throws {
        let server = server(timeout: .milliseconds(200))
        let notices = Inbox<String>()
        server.onNotice = { notices.put($0) }
        defer { server.stop() }
        let client = try await Client(port: try await started(server))
        guard case .hello(2, .hmac) = await client.receive() else {
            Issue.record("no hello")
            return
        }
        #expect(await client.receive() == .error(code: "timeout"))
        #expect(await client.closes())
        #expect(await notices.wait { !$0.isEmpty }.first?.contains("update the plugin") == true)
    }

    @Test func loopbackNeedsNoSecret() async throws {
        let server = DeckServer(port: 0, secret: secret, callbackQueue: queue)
        defer { server.stop() }
        server.update(slot: 1, image: "data:one")
        let client = try await Client(port: try await started(server))
        defer { client.close() }
        #expect(await client.receive() == .hello(version: 2, auth: .none))
        #expect(await client.receive() == .slot(slot: 1, image: "data:one"))
    }

    @Test func recognisesLoopbackAddresses() throws {
        for ip in ["127.0.0.1", "127.1.2.3", "::1", "::ffff:127.0.0.1"] {
            #expect(DeckServer.isLoopback(try SocketAddress(ipAddress: ip, port: 1)), "\(ip)")
        }
        for ip in ["192.168.1.2", "::ffff:10.0.0.1", "fe80::1"] {
            #expect(!DeckServer.isLoopback(try SocketAddress(ipAddress: ip, port: 1)), "\(ip)")
        }
        #expect(!DeckServer.isLoopback(nil))
    }

    @Test func showsMappedIPv4AddressesAsIPv4() {
        #expect(DeckServer.plainAddress("::ffff:192.0.2.1") == "192.0.2.1")
        #expect(DeckServer.plainAddress("192.0.2.1") == "192.0.2.1")
        #expect(DeckServer.plainAddress("fe80::1") == "fe80::1")
        #expect(DeckServer.plainAddress("::ffff:1") == "::ffff:1")
    }
}
