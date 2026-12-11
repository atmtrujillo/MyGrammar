import Foundation
import Testing
@testable import MyGrammar

@Suite("TonePresetStore Tests", .serialized)
@MainActor
struct TonePresetStoreTests {
    @Test("Seeds 4 default presets and persists edits, additions, deletions, and resets")
    func presetStoreLifecycle() throws {
        let suiteName = "com.mygrammar.tests.presets.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = TonePresetStore(defaults: defaults)
        #expect(store.presets.map(\.name) == ["Fix Grammar", "Concise", "Professional", "Friendly"])

        var edited = store.presets[1]
        edited.systemPrompt = "Make it ultra brief."
        store.updatePreset(edited)

        let custom = store.addPreset(name: "Academic", systemPrompt: "Use formal academic phrasing.")
        #expect(store.presets.count == 5)

        // Reload from same UserDefaults to verify JSON persistence.
        let reloaded = TonePresetStore(defaults: defaults)
        #expect(reloaded.presets.count == 5)
        #expect(reloaded.presets[1].systemPrompt == "Make it ultra brief.")
        #expect(reloaded.presets.last?.name == "Academic")

        reloaded.deletePreset(id: custom.id)
        #expect(reloaded.presets.count == 4)

        reloaded.resetToDefaults()
        #expect(reloaded.presets == TonePreset.defaults)
    }
}
