import Crypto
import Foundation

/// The shared secret of network mode (docs/deck-protocol-v2.md §3): six words, a salt, and the
/// key derived from them.
public struct DeckSecret: Codable, Equatable, Sendable {
    public static let wordCount = 6
    public static let saltLength = 16

    /// Lowercase, joined by hyphens.
    public var words: String
    public var salt: Data
    /// K, derived from the words and salt. Kept so the slow derivation runs only once.
    public var key: Data

    public var symmetricKey: SymmetricKey { SymmetricKey(data: key) }

    /// A new secret: words and salt from the system's secure random source, and the key
    /// derived from them. Takes a noticeable fraction of a second.
    public static func generate() throws -> DeckSecret {
        var rng = SystemRandomNumberGenerator()
        let words = (0..<wordCount).map { _ in EFFWordlist.words.randomElement(using: &rng)! }.joined(separator: "-")
        let salt = randomBytes(saltLength)
        let key = try DeckAuth.secretKey(words: words, salt: salt)
        return DeckSecret(words: words, salt: salt, key: key.withUnsafeBytes { Data($0) })
    }

    /// Bytes from the system's secure random source.
    static func randomBytes(_ count: Int) -> Data {
        var rng = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &rng) })
    }

    /// The secret stored at `url`, or nil if there is none.
    public static func load(from url: URL) throws -> DeckSecret? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(DeckSecret.self, from: Data(contentsOf: url))
    }

    /// Stores the secret in a file only the user can read (mode 0600), in a folder only the
    /// user can open. The file is written whole under another name first, then renamed.
    public func save(to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).new")
        try? FileManager.default.removeItem(at: temporary)
        guard
            FileManager.default.createFile(
                atPath: temporary.path, contents: try JSONEncoder().encode(self), attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
        guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
