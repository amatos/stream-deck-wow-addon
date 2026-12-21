#if os(macOS)
    import Foundation
    import Security
    import Testing

    @testable import DeckLink

    /// Uses the login keychain, under an account of its own that it removes afterwards.
    @Suite struct DeckSecretKeychainTests {
        let account = "test-\(UUID().uuidString)"

        private func remove() {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: DeckSecret.keychainService,
                kSecAttrAccount as String: account,
            ]
            SecItemDelete(query as CFDictionary)
        }

        @Test func savesLoadsAndReplacesTheSecret() throws {
            defer { remove() }
            #expect(try DeckSecret.loadFromKeychain(account: account) == nil)

            let first = DeckSecret(words: "a-b-c-d-e-f", salt: Data([1, 2]), key: Data([3, 4]))
            try first.saveToKeychain(account: account)
            #expect(try DeckSecret.loadFromKeychain(account: account) == first)

            let second = DeckSecret(words: "g-h-i-j-k-l", salt: Data([5, 6]), key: Data([7, 8]))
            try second.saveToKeychain(account: account)
            #expect(try DeckSecret.loadFromKeychain(account: account) == second)
        }

        @Test func describesKeychainErrors() {
            #expect(!KeychainError(status: errSecItemNotFound).description.isEmpty)
        }
    }
#endif
