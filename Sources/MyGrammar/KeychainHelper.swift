import Foundation
import Security
import os

enum KeychainError: LocalizedError, Equatable {
    case encodingFailed
    case unexpectedStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode API key for Keychain storage."
        case .unexpectedStatus(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
            return "Keychain error: \(message)"
        }
    }
}

/// Stores and retrieves the Gemini API key securely in the macOS login Keychain.
final class KeychainHelper: Sendable {
    static let shared = KeychainHelper()
    static let legacyUserDefaultsKey = "geminiAPIKey"

    private static let logger = Logger(subsystem: "com.mygrammar.app", category: "KeychainHelper")

    let service: String
    let account: String

    init(service: String = "com.mygrammar.app", account: String = "gemini-api-key") {
        self.service = service
        self.account = account
    }

    func readAPIKey() -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8)
        else {
            if status != errSecItemNotFound {
                Self.logger.error("SecItemCopyMatching failed with status \(status)")
            }
            return nil
        }

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func saveAPIKey(_ rawKey: String) throws {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            try deleteAPIKey()
            return
        }

        guard let encoded = key.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }

        let baseQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]

        let attributesToUpdate: [CFString: Any] = [
            kSecValueData: encoded
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus != errSecItemNotFound {
            // If an existing item cannot be updated (e.g., after an ad-hoc rebuild changes CDHash),
            // remove and re-insert cleanly.
            SecItemDelete(baseQuery as CFDictionary)
        }

        var addQuery = baseQuery
        addQuery[kSecValueData] = encoded
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            Self.logger.error("SecItemAdd failed with status \(addStatus)")
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    func deleteAPIKey() throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            Self.logger.error("SecItemDelete failed with status \(status)")
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Migrates any legacy Phase 1 API key stored in UserDefaults (@AppStorage) into Keychain,
    /// then deletes the plaintext key from UserDefaults once Keychain storage is confirmed.
    @discardableResult
    func migrateFromUserDefaultsIfNeeded(
        defaults: UserDefaults = .standard,
        legacyKey: String = KeychainHelper.legacyUserDefaultsKey
    ) -> Bool {
        guard let legacyValue = defaults.string(forKey: legacyKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !legacyValue.isEmpty
        else {
            defaults.removeObject(forKey: legacyKey)
            return false
        }

        if readAPIKey() != nil {
            // Keychain already holds a key; remove the stale plaintext copy.
            defaults.removeObject(forKey: legacyKey)
            Self.logger.info("Removed stale plaintext API key from UserDefaults (Keychain key already present).")
            return true
        }

        do {
            try saveAPIKey(legacyValue)
            defaults.removeObject(forKey: legacyKey)
            Self.logger.info("Migrated Gemini API key from UserDefaults into macOS Keychain.")
            return true
        } catch {
            Self.logger.error("Failed to migrate API key to Keychain: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
