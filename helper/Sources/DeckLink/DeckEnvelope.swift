import Crypto
import Foundation

/// A signed frame on an authenticated connection (docs/deck-protocol-v2.md §5).
public struct DeckEnvelope: Codable, Equatable, Sendable {
    public var seq: UInt64
    /// The message as JSON text. The MAC covers these exact bytes.
    public var msg: String
    public var mac: Data

    /// Wraps a message and signs it.
    public static func seal(
        _ message: DeckMessage, session: SymmetricKey, direction: DeckAuth.Direction, seq: UInt64
    ) -> Data {
        let msg = String(decoding: message.encoded(), as: UTF8.self)
        let mac = DeckAuth.envelopeMAC(session: session, direction: direction, seq: seq, msg: msg)
        return try! JSONEncoder().encode(DeckEnvelope(seq: seq, msg: msg, mac: mac))
    }

    /// The message inside a frame, if its MAC is right and its sequence number is `seq`.
    /// The MAC is checked before the message is parsed. Nil means the connection must close.
    public static func open(
        _ data: Data, session: SymmetricKey, direction: DeckAuth.Direction, seq: UInt64
    ) -> String? {
        guard let envelope = try? JSONDecoder().decode(DeckEnvelope.self, from: data), envelope.seq == seq,
            DeckAuth.isValidEnvelope(envelope.mac, session: session, direction: direction, seq: seq, msg: envelope.msg)
        else { return nil }
        return envelope.msg
    }
}
