import Crypto
import Foundation
import Testing

@testable import DeckLink

/// Checks DeckAuth against the shared test vectors, which the plugin's tests also use.
@Suite struct DeckAuthTests {
    struct Vectors: Decodable {
        struct Normalisation: Decodable {
            var input: String
            var output: String
        }
        struct Scrypt: Decodable {
            var rounds: Int
            var r: Int
            var p: Int
            var length: Int

            enum CodingKeys: String, CodingKey {
                case rounds = "N"
                case r, p, length
            }
        }
        struct Envelope: Decodable {
            var direction: String
            var seq: UInt64
            var msg: String
            var mac: String
        }
        var normalisation: [Normalisation]
        var secret: String
        var salt: String
        var scrypt: Scrypt
        var key: String
        var helperNonce: String
        var pluginNonce: String
        var clientMac: String
        var serverMac: String
        var sessionKey: String
        var envelopes: [Envelope]
    }

    static let vectorsURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("../../../docs/deck-protocol-vectors.json")

    let v: Vectors
    let key: SymmetricKey
    let nh: Data
    let np: Data

    init() throws {
        v = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: Self.vectorsURL))
        key = SymmetricKey(data: Data(base64Encoded: v.key)!)
        nh = Data(base64Encoded: v.helperNonce)!
        np = Data(base64Encoded: v.pluginNonce)!
    }

    static func bytes(_ key: SymmetricKey) -> Data {
        key.withUnsafeBytes { Data($0) }
    }

    @Test func normalisesTheWords() {
        for n in v.normalisation { #expect(DeckAuth.normalise(n.input) == n.output) }
        #expect(DeckAuth.normalise(v.secret) == v.secret)
    }

    @Test func usesTheSpecifiedScryptParameters() {
        #expect(DeckAuth.scryptRounds == v.scrypt.rounds)
        #expect(DeckAuth.scryptBlockSize == v.scrypt.r)
        #expect(DeckAuth.scryptParallelism == v.scrypt.p)
        #expect(DeckAuth.keyLength == v.scrypt.length)
    }

    @Test func derivesTheSecretKey() throws {
        let derived = try DeckAuth.secretKey(words: v.normalisation[0].input, salt: Data(base64Encoded: v.salt)!)
        #expect(Self.bytes(derived).base64EncodedString() == v.key)
    }

    @Test func computesTheHandshakeMACs() {
        let mc = DeckAuth.clientMAC(key: key, helperNonce: nh, pluginNonce: np)
        let ms = DeckAuth.serverMAC(key: key, helperNonce: nh, pluginNonce: np)
        #expect(mc.base64EncodedString() == v.clientMac)
        #expect(ms.base64EncodedString() == v.serverMac)
        #expect(Self.bytes(DeckAuth.sessionKey(key: key, helperNonce: nh, pluginNonce: np)).base64EncodedString() == v.sessionKey)
    }

    @Test func checksTheHandshakeMACs() {
        let mc = Data(base64Encoded: v.clientMac)!
        let ms = Data(base64Encoded: v.serverMac)!
        #expect(DeckAuth.isValidClientMAC(mc, key: key, helperNonce: nh, pluginNonce: np))
        #expect(DeckAuth.isValidServerMAC(ms, key: key, helperNonce: nh, pluginNonce: np))
        // Each label proves one side only, so neither MAC passes for the other.
        #expect(!DeckAuth.isValidClientMAC(ms, key: key, helperNonce: nh, pluginNonce: np))
        #expect(!DeckAuth.isValidServerMAC(mc, key: key, helperNonce: nh, pluginNonce: np))
        // New nonces on another connection make a recorded MAC useless.
        #expect(!DeckAuth.isValidClientMAC(mc, key: key, helperNonce: np, pluginNonce: nh))
    }

    @Test func signsAndChecksEnvelopes() throws {
        let session = SymmetricKey(data: Data(base64Encoded: v.sessionKey)!)
        for e in v.envelopes {
            let direction = try #require(DeckAuth.Direction(rawValue: Array(e.direction.utf8)[0]))
            let mac = DeckAuth.envelopeMAC(session: session, direction: direction, seq: e.seq, msg: e.msg)
            #expect(mac.base64EncodedString() == e.mac)
            #expect(DeckAuth.isValidEnvelope(mac, session: session, direction: direction, seq: e.seq, msg: e.msg))
            // A replayed sequence number, a reflected frame or a changed message fails.
            #expect(!DeckAuth.isValidEnvelope(mac, session: session, direction: direction, seq: e.seq + 1, msg: e.msg))
            let other: DeckAuth.Direction = direction == .helperToPlugin ? .pluginToHelper : .helperToPlugin
            #expect(!DeckAuth.isValidEnvelope(mac, session: session, direction: other, seq: e.seq, msg: e.msg))
            #expect(!DeckAuth.isValidEnvelope(mac, session: session, direction: direction, seq: e.seq, msg: e.msg + " "))
        }
    }
}
