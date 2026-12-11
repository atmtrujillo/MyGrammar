import Testing
@testable import MyGrammar

@Suite("DiffEngine Tests")
struct DiffEngineTests {
    private func reconstructOriginal(from segments: [DiffSegment]) -> String {
        segments.compactMap { segment in
            switch segment {
            case .unchanged(let text), .deleted(let text):
                return text
            case .inserted:
                return nil
            }
        }.joined()
    }

    private func reconstructCorrected(from segments: [DiffSegment]) -> String {
        segments.compactMap { segment in
            switch segment {
            case .unchanged(let text), .inserted(let text):
                return text
            case .deleted:
                return nil
            }
        }.joined()
    }

    @Test("Identical text produces a single unchanged segment")
    func unchangedText() {
        let text = "The quick brown fox jumps over the lazy dog."
        let segments = DiffEngine.computeDiff(original: text, corrected: text)
        #expect(segments == [.unchanged(text)])
    }

    @Test("Computes accurate word-level deletions and insertions while preserving lossless invariants")
    func wordLevelTypoFixes() {
        let original = "She dont likes going too the store."
        let corrected = "She doesn't like going to the store."

        let segments = DiffEngine.computeDiff(original: original, corrected: corrected)

        #expect(reconstructOriginal(from: segments) == original)
        #expect(reconstructCorrected(from: segments) == corrected)
        #expect(segments.contains(.deleted("dont")))
        #expect(segments.contains(.inserted("doesn't")))
        #expect(segments.contains(.deleted("likes")))
        #expect(segments.contains(.inserted("like")))
        #expect(segments.contains(.deleted("too")))
        #expect(segments.contains(.inserted("to")))
    }

    @Test("Preserves multi-line markdown and punctuation-only edits")
    func multilineAndPunctuation() {
        let original = "- First item\n- Second item without period"
        let corrected = "- First item\n- Second item without period."

        let segments = DiffEngine.computeDiff(original: original, corrected: corrected)

        #expect(reconstructOriginal(from: segments) == original)
        #expect(reconstructCorrected(from: segments) == corrected)
        #expect(segments == [
            .unchanged("- First item\n- Second item without period"),
            .inserted(".")
        ])
    }

    @Test("Attributed diff renders non-empty styled output")
    func attributedRendering() {
        let segments = DiffEngine.computeDiff(original: "teh cat", corrected: "the cat")
        let attributed = DiffEngine.makeAttributedDiff(segments: segments)
        let plain = String(attributed.characters)
        #expect(plain.contains("teh"))
        #expect(plain.contains("the"))
        #expect(plain.contains("cat"))
    }
}
