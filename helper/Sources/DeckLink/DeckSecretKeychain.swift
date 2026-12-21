#if os(macOS)
    import Foundation
    import Security

    /// A Keychain call that failed, with the system's description of why.
    public struct KeychainError: Error, CustomStringConvertible {
        public let status: OSStatus

        public var description: String {
            (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
        }
    }

    /// The macOS helper keeps the secret in the user's login keychain
    /// (docs/deck-protocol-v2.md §3.4), as one generic password holding the words, salt and key.
    extension DeckSecret {
        public static let keychainService = "cc.matos.streamdeck.wowbars.helper"
        public static let keychainAccount = "network-secret"

        /// The secret stored in the keychain, or nil if there is none.
        public static func loadFromKeychain(service: String = keychainService, account: String = keychainAccount) throws -> DeckSecret? {
            var query = Self.query(service: service, account: account)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
            return try JSONDecoder().decode(DeckSecret.self, from: data)
        }

        /// Stores the secret in the keychain, replacing the one already there.
        public func saveToKeychain(service: String = keychainService, account: String = keychainAccount) throws {
            let query = Self.query(service: service, account: account)
            let data = try JSONEncoder().encode(self)
            var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if status == errSecItemNotFound {
                var item = query
                item[kSecValueData as String] = data
                item[kSecAttrLabel as String] = "WoW Bars Helper network secret"
                status = SecItemAdd(item as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
        }

        private static func query(service: String, account: String) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
        }
    }
#endif
