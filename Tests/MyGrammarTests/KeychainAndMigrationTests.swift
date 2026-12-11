import Foundation
import Testing
@testable import MyGrammar

@Suite("KeychainHelper & Migration Tests", .serialized)
struct KeychainAndMigrationTests {
    @Test("Saves, reads, updates, and deletes API key in isolated Keychain service")
    func crudOperations() throws {
        let testService = "com.mygrammar.app.tests.\(UUID().uuidString)"
        let keychain = KeychainHelper(service: testService, account: "test-key")
        defer { try? keychain.deleteAPIKey() }

        #expect(keychain.readAPIKey() == nil)

        try keychain.saveAPIKey("AIza-initial-key")
        #expect(keychain.readAPIKey() == "AIza-initial-key")

        try keychain.saveAPIKey("  AIza-updated-key  ")
        #expect(keychain.readAPIKey() == "AIza-updated-key")

        try keychain.deleteAPIKey()
        #expect(keychain.readAPIKey() == nil)
    }

    @Test("Migrates legacy UserDefaults API key into Keychain and removes plaintext copy")
    func migratesLegacyUserDefaultsKey() throws {
        let suiteName = "com.mygrammar.tests.defaults.\(UUID().uuidString)"
        let testService = "com.mygrammar.app.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let keychain = KeychainHelper(service: testService, account: "migrated-key")
        defer {
            try? keychain.deleteAPIKey()
            defaults.removePersistentDomain(forName: suiteName)
        }

        defaults.set("AIza-legacy-phase1-key", forKey: KeychainHelper.legacyUserDefaultsKey)

        let migrated = keychain.migrateFromUserDefaultsIfNeeded(defaults: defaults)
        #expect(migrated == true)
        #expect(keychain.readAPIKey() == "AIza-legacy-phase1-key")
        #expect(defaults.string(forKey: KeychainHelper.legacyUserDefaultsKey) == nil)
    }
}
