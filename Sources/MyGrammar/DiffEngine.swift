import AppKit
import SwiftUI

enum DiffSegment: Equatable, Sendable {
    case unchanged(String)
    case deleted(String)
    case inserted(String)

    var text: String {
        switch self {
        case .unchanged(let value), .deleted(let value), .inserted(let value):
            return value
        }
    }
}

/// Computes lossless word-level diffs using Swift's native CollectionDifference.
enum DiffEngine {
    /// Splits text into lossless word, newline, horizontal-whitespace, and punctuation tokens.
    static func tokenize(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }

        var tokens: [String] = []
        let characters = Array(text)
        var index = 0

        while index < characters.count {
            let char = characters[index]

            if char == "\n" {
                tokens.append("\n")
                index += 1
            } else if char.isWhitespace {
                var end = index + 1
                while end < characters.count, characters[end].isWhitespace, characters[end] != "\n" {
                    end += 1
                }
                tokens.append(String(characters[index..<end]))
                index = end
            } else if isWordCharacter(char) {
                var end = index + 1
                while end < characters.count {
                    let current = characters[end]
                    if isWordCharacter(current) {
                        end += 1
                    } else if (current == "'" || current == "’"),
                              end + 1 < characters.count,
                              isWordCharacter(characters[end + 1])
                    {
                        end += 1
                    } else {
                        break
                    }
                }
                tokens.append(String(characters[index..<end]))
                index = end
            } else {
                tokens.append(String(char))
                index += 1
            }
        }

        return tokens
    }

    /// Computes coalesced word-level diff segments from `original` to `corrected`.
    static func computeDiff(original: String, corrected: String) -> [DiffSegment] {
        if original == corrected {
            return original.isEmpty ? [] : [.unchanged(original)]
        }

        let oldTokens = tokenize(original)
        let newTokens = tokenize(corrected)
        let difference = newTokens.difference(from: oldTokens)

        var removedOldIndices = Set<Int>()
        for change in difference.removals {
            if case .remove(let offset, _, _) = change {
                removedOldIndices.insert(offset)
            }
        }

        var insertedNewIndices = Set<Int>()
        for change in difference.insertions {
            if case .insert(let offset, _, _) = change {
                insertedNewIndices.insert(offset)
            }
        }

        var rawSegments: [DiffSegment] = []
        var oldIndex = 0
        var newIndex = 0

        while oldIndex < oldTokens.count || newIndex < newTokens.count {
            while oldIndex < oldTokens.count && removedOldIndices.contains(oldIndex) {
                rawSegments.append(.deleted(oldTokens[oldIndex]))
                oldIndex += 1
            }
            while newIndex < newTokens.count && insertedNewIndices.contains(newIndex) {
                rawSegments.append(.inserted(newTokens[newIndex]))
                newIndex += 1
            }
            if oldIndex < oldTokens.count && newIndex < newTokens.count {
                rawSegments.append(.unchanged(newTokens[newIndex]))
                oldIndex += 1
                newIndex += 1
            }
        }

        return coalesce(rawSegments)
    }

    /// Renders diff segments into an AttributedString with red strikethrough deletions and green highlights.
    static func makeAttributedDiff(segments: [DiffSegment]) -> AttributedString {
        var result = AttributedString()

        for (index, segment) in segments.enumerated() {
            switch segment {
            case .unchanged(let text):
                var part = AttributedString(text)
                part.foregroundColor = .primary
                result.append(part)

            case .deleted(let text):
                var part = AttributedString(text)
                part.foregroundColor = Color(nsColor: .systemRed)
                part.strikethroughStyle = .single
                part.backgroundColor = Color(nsColor: .systemRed).opacity(0.14)
                result.append(part)

                // Add a narrow visual separator when a deleted word is immediately followed by an inserted word.
                if index + 1 < segments.count,
                   case .inserted(let nextText) = segments[index + 1],
                   let lastChar = text.last, !lastChar.isWhitespace,
                   let firstChar = nextText.first, !firstChar.isWhitespace
                {
                    result.append(AttributedString(" "))
                }

            case .inserted(let text):
                var part = AttributedString(text)
                part.foregroundColor = Color(nsColor: .systemGreen)
                part.backgroundColor = Color(nsColor: .systemGreen).opacity(0.16)
                result.append(part)
            }
        }

        return result
    }

    private static func coalesce(_ segments: [DiffSegment]) -> [DiffSegment] {
        var merged: [DiffSegment] = []
        merged.reserveCapacity(segments.count)

        for segment in segments {
            guard let last = merged.last else {
                merged.append(segment)
                continue
            }

            switch (last, segment) {
            case (.unchanged(let a), .unchanged(let b)):
                merged[merged.count - 1] = .unchanged(a + b)
            case (.deleted(let a), .deleted(let b)):
                merged[merged.count - 1] = .deleted(a + b)
            case (.inserted(let a), .inserted(let b)):
                merged[merged.count - 1] = .inserted(a + b)
            default:
                merged.append(segment)
            }
        }

        return merged
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}
