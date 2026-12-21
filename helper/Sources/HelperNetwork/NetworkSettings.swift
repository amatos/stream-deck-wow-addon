import DeckLink
import Foundation

/// Where the secret is kept. The app uses the keychain; tests use memory.
public protocol SecretStore: Sendable {
    func load() throws -> DeckSecret?
    func save(_ secret: DeckSecret) throws
}

/// The login keychain (docs/deck-protocol-v2.md §3.4).
public struct KeychainSecretStore: SecretStore {
    public init() {}

    public func load() throws -> DeckSecret? { try DeckSecret.loadFromKeychain() }
    public func save(_ secret: DeckSecret) throws { try secret.saveToKeychain() }
}

/// "Allow a Stream Deck on another computer" and its secret (docs/deck-protocol-v2.md §1, §3).
/// Safe to use from any thread. `secret()` and `newSecret()` can take a noticeable fraction of a
/// second when they create a secret, so the app calls them off the main thread.
public final class NetworkSettings: @unchecked Sendable {
    public static let defaultsKey = "networkMode"

    private let defaults: UserDefaults
    private let store: SecretStore
    private let generate: @Sendable () throws -> DeckSecret

    public init(
        defaults: UserDefaults = .standard, store: SecretStore = KeychainSecretStore(),
        generate: @escaping @Sendable () throws -> DeckSecret = DeckSecret.generate
    ) {
        self.defaults = defaults
        self.store = store
        self.generate = generate
    }

    /// Whether the helper lets a Stream Deck on another computer connect. Stored in user defaults.
    public var enabled: Bool {
        get { defaults.bool(forKey: Self.defaultsKey) }
        set { defaults.set(newValue, forKey: Self.defaultsKey) }
    }

    /// The stored secret, or a new one, saved first.
    public func secret() throws -> DeckSecret {
        if let secret = try store.load() { return secret }
        return try newSecret()
    }

    /// Replaces the secret with a new one, saved first. Paired plugins then need the new words.
    public func newSecret() throws -> DeckSecret {
        let secret = try generate()
        try store.save(secret)
        return secret
    }
}
