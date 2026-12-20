import Crypto
import CryptoExtras
import Foundation

/// The cryptography of protocol version 2 (docs/deck-protocol-v2.md §3–5): the key derived from
/// the shared secret, the handshake MACs, the session key and signed envelopes.
public enum DeckAuth {
    /// Which side sent a frame. It is the first byte of every envelope MAC, so a frame can't be
    /// reflected back to its sender.
    public enum Direction: UInt8, Sendable {
        case helperToPlugin = 0x48  // "H"
        case pluginToHelper = 0x50  // "P"
    }

    /// scrypt parameters (§3.3). They need 128 MiB of memory.
    public static let scryptRounds = 1 << 17
    public static let scryptBlockSize = 8
    public static let scryptParallelism = 1
    public static let keyLength = 32

    /// Lowercases the words, trims them, and turns every run of whitespace and hyphens into one
    /// hyphen (§3.2).
    public static func normalise(_ words: String) -> String {
        words.lowercased()
            .split(whereSeparator: { $0.isWhitespace || $0 == "-" })
            .joined(separator: "-")
    }

    /// The secret key K: scrypt of the normalised words (§3.3). Takes a noticeable fraction of a
    /// second, so derive it once per secret.
    public static func secretKey(words: String, salt: Data) throws -> SymmetricKey {
        try KDF.Scrypt.deriveKey(
            from: Data(normalise(words).utf8), salt: salt, outputByteCount: keyLength,
            rounds: scryptRounds, blockSize: scryptBlockSize, parallelism: scryptParallelism,
            maxMemory: 256 << 20)
    }

    /// Mc, which proves the plugin knows the secret.
    public static func clientMAC(key: SymmetricKey, helperNonce: Data, pluginNonce: Data) -> Data {
        mac(key, label: "wowbars-v2 client", helperNonce, pluginNonce)
    }

    /// Ms, which proves the helper knows the secret.
    public static func serverMAC(key: SymmetricKey, helperNonce: Data, pluginNonce: Data) -> Data {
        mac(key, label: "wowbars-v2 server", helperNonce, pluginNonce)
    }

    /// S, the key that signs this connection's envelopes.
    public static func sessionKey(key: SymmetricKey, helperNonce: Data, pluginNonce: Data) -> SymmetricKey {
        SymmetricKey(data: mac(key, label: "wowbars-v2 session", helperNonce, pluginNonce))
    }

    /// Whether `mac` is HMAC(K, label ‖ Nh ‖ Np) for the client's label. Constant-time.
    public static func isValidClientMAC(_ mac: Data, key: SymmetricKey, helperNonce: Data, pluginNonce: Data) -> Bool {
        isValid(mac, key, label: "wowbars-v2 client", helperNonce, pluginNonce)
    }

    /// Whether `mac` is the server's MAC. Constant-time.
    public static func isValidServerMAC(_ mac: Data, key: SymmetricKey, helperNonce: Data, pluginNonce: Data) -> Bool {
        isValid(mac, key, label: "wowbars-v2 server", helperNonce, pluginNonce)
    }

    /// An envelope's MAC: HMAC(S, D ‖ seq ‖ msg), with seq as a big-endian UInt64 (§5).
    public static func envelopeMAC(session: SymmetricKey, direction: Direction, seq: UInt64, msg: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: envelopeBytes(direction, seq, msg), using: session))
    }

    /// Whether an envelope's MAC is right. Constant-time.
    public static func isValidEnvelope(
        _ mac: Data, session: SymmetricKey, direction: Direction, seq: UInt64, msg: String
    ) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: envelopeBytes(direction, seq, msg), using: session)
    }

    // MARK: Private

    private static func handshakeBytes(_ label: String, _ helperNonce: Data, _ pluginNonce: Data) -> Data {
        Data(label.utf8) + helperNonce + pluginNonce
    }

    private static func mac(_ key: SymmetricKey, label: String, _ helperNonce: Data, _ pluginNonce: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: handshakeBytes(label, helperNonce, pluginNonce), using: key))
    }

    private static func isValid(
        _ mac: Data, _ key: SymmetricKey, label: String, _ helperNonce: Data, _ pluginNonce: Data
    ) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: handshakeBytes(label, helperNonce, pluginNonce), using: key)
    }

    private static func envelopeBytes(_ direction: Direction, _ seq: UInt64, _ msg: String) -> Data {
        var data = Data([direction.rawValue])
        withUnsafeBytes(of: seq.bigEndian) { data.append(contentsOf: $0) }
        data.append(contentsOf: msg.utf8)
        return data
    }
}
