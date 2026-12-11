import Foundation
import Observation

struct TonePreset: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var systemPrompt: String
    var isBuiltIn: Bool

    init(id: UUID = UUID(), name: String, systemPrompt: String, isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.systemPrompt = systemPrompt
        self.isBuiltIn = isBuiltIn
    }

    static let defaultFixGrammarID = UUID(uuidString: "11111111-1111-1111-1111-111111111101")!
    static let defaultConciseID = UUID(uuidString: "11111111-1111-1111-1111-111111111102")!
    static let defaultProfessionalID = UUID(uuidString: "11111111-1111-1111-1111-111111111103")!
    static let defaultFriendlyID = UUID(uuidString: "11111111-1111-1111-1111-111111111104")!

    static let defaults: [TonePreset] = [
        TonePreset(
            id: defaultFixGrammarID,
            name: "Fix Grammar",
            systemPrompt: "You are a precise grammar and spelling corrector. Fix grammar, spelling, punctuation, and awkward phrasing while strictly preserving the original meaning, tone, and formatting.",
            isBuiltIn: true
        ),
        TonePreset(
            id: defaultConciseID,
            name: "Concise",
            systemPrompt: "Rewrite the text to be clear, tight, and concise. Eliminate wordiness, filler, and redundancy while preserving the full meaning and formatting.",
            isBuiltIn: true
        ),
        TonePreset(
            id: defaultProfessionalID,
            name: "Professional",
            systemPrompt: "Rewrite the text in a polished, clear, confident workplace tone suitable for professional communication, while preserving the core intent and formatting.",
            isBuiltIn: true
        ),
        TonePreset(
            id: defaultFriendlyID,
            name: "Friendly",
            systemPrompt: "Rewrite the text in a warm, approachable, conversational tone while keeping it natural, clear, and faithful to the original meaning and formatting.",
            isBuiltIn: true
        )
    ]
}

@MainActor
@Observable
final class TonePresetStore {
    static let storageKey = "tonePresets_v2"

    private let defaults: UserDefaults
    var presets: [TonePreset]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([TonePreset].self, from: data),
           !decoded.isEmpty
        {
            self.presets = decoded
        } else {
            self.presets = TonePreset.defaults
        }
    }

    var defaultPreset: TonePreset {
        presets.first ?? TonePreset.defaults[0]
    }

    func preset(for id: UUID?) -> TonePreset {
        if let id, let match = presets.first(where: { $0.id == id }) {
            return match
        }
        return defaultPreset
    }

    func updatePreset(_ updated: TonePreset) {
        guard let index = presets.firstIndex(where: { $0.id == updated.id }) else { return }
        presets[index] = updated
        persist()
    }

    @discardableResult
    func addPreset(name: String, systemPrompt: String) -> TonePreset {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let preset = TonePreset(
            name: cleanName.isEmpty ? "Custom Preset" : cleanName,
            systemPrompt: cleanPrompt.isEmpty
                ? "Improve clarity and grammar while preserving meaning and formatting."
                : cleanPrompt,
            isBuiltIn: false
        )
        presets.append(preset)
        persist()
        return preset
    }

    func deletePreset(id: UUID) {
        guard presets.count > 1 else { return }
        presets.removeAll { $0.id == id }
        persist()
    }

    func resetToDefaults() {
        presets = TonePreset.defaults
        persist()
    }

    private func persist() {
        if let encoded = try? JSONEncoder().encode(presets) {
            defaults.set(encoded, forKey: Self.storageKey)
        }
    }
}
