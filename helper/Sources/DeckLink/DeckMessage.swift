import Foundation
import StripKit

/// Messages between the helper (WebSocket server) and the Stream Deck plugin.
/// Documented in docs/deck-protocol-v2.md.
public enum DeckMessage: Equatable, Sendable {
    /// How the helper asks the plugin to authenticate, in `hello`.
    public enum Auth: Equatable, Sendable {
        /// A loopback connection: no handshake, and messages aren't signed.
        case none
        /// The shared-secret handshake (§4), with the salt for the key and the helper's nonce.
        case hmac(salt: Data, nonce: Data)
    }

    /// helper -> plugin: the image to show for a strip slot (0...59).
    case slot(slot: Int, image: String)
    /// helper -> plugin: sent on connect.
    case hello(version: Int, auth: Auth = .none)
    /// plugin -> helper: a key showing `slot` was pressed.
    case press(slot: Int)
    /// plugin -> helper: the plugin's nonce and its proof that it knows the secret.
    case auth(nonce: Data, mac: Data)
    /// helper -> plugin: the helper's proof that it knows the secret.
    case welcome(mac: Data)
    /// helper -> plugin: why the helper is about to close the connection.
    case error(code: String)

    public static let protocolVersion = 2
    public static let defaultPort: UInt16 = 47811
    static let hmacAuth = "hmac-sha256"

    private struct Wire: Codable {
        var type: String
        var slot: Int?
        var image: String?
        var version: Int?
        var auth: String?
        var salt: Data?
        var nonce: Data?
        var mac: Data?
        var code: String?
    }

    public func encoded() -> Data {
        let wire: Wire
        switch self {
        case .slot(let slot, let image): wire = Wire(type: "slot", slot: slot, image: image)
        case .hello(let version, .none): wire = Wire(type: "hello", version: version, auth: "none")
        case .hello(let version, .hmac(let salt, let nonce)):
            wire = Wire(type: "hello", version: version, auth: Self.hmacAuth, salt: salt, nonce: nonce)
        case .press(let slot): wire = Wire(type: "press", slot: slot)
        case .auth(let nonce, let mac): wire = Wire(type: "auth", nonce: nonce, mac: mac)
        case .welcome(let mac): wire = Wire(type: "welcome", mac: mac)
        case .error(let code): wire = Wire(type: "error", code: code)
        }
        return try! JSONEncoder().encode(wire)
    }

    /// Parses a message; nil for malformed or unknown messages, or out-of-range slots.
    public static func decode(_ data: Data) -> DeckMessage? {
        guard let w = try? JSONDecoder().decode(Wire.self, from: data) else { return nil }
        switch w.type {
        case "press":
            guard let s = w.slot, (0..<Spec.slots).contains(s) else { return nil }
            return .press(slot: s)
        case "slot":
            guard let s = w.slot, (0..<Spec.slots).contains(s), let image = w.image else { return nil }
            return .slot(slot: s, image: image)
        case "hello":
            guard w.auth == hmacAuth else { return .hello(version: w.version ?? 0) }
            guard let salt = w.salt, let nonce = w.nonce else { return nil }
            return .hello(version: w.version ?? 0, auth: .hmac(salt: salt, nonce: nonce))
        case "auth":
            guard let nonce = w.nonce, let mac = w.mac else { return nil }
            return .auth(nonce: nonce, mac: mac)
        case "welcome":
            guard let mac = w.mac else { return nil }
            return .welcome(mac: mac)
        case "error":
            guard let code = w.code else { return nil }
            return .error(code: code)
        default:
            return nil
        }
    }
}
