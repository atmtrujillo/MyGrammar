import AppKit

/// Captures, modifies, and restores NSPasteboard.general contents without losing user data.
@MainActor
final class ClipboardManager {
    struct Snapshot: Sendable {
        /// Preserves every pasteboard item's type-to-data representation.
        let items: [[String: Data]]
    }

    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int {
        pasteboard.changeCount
    }

    /// Saves all current items and representations from the pasteboard.
    func saveSnapshot() -> Snapshot {
        guard let currentItems = pasteboard.pasteboardItems, !currentItems.isEmpty else {
            return Snapshot(items: [])
        }

        var savedItems: [[String: Data]] = []
        savedItems.reserveCapacity(currentItems.count)

        for item in currentItems {
            var representations: [String: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    representations[type.rawValue] = data
                }
            }
            if !representations.isEmpty {
                savedItems.append(representations)
            }
        }

        return Snapshot(items: savedItems)
    }

    /// Restores a previously captured snapshot using fresh NSPasteboardItem instances.
    func restore(_ snapshot: Snapshot) {
        pasteboard.clearContents()
        guard !snapshot.items.isEmpty else { return }

        let restoredItems: [NSPasteboardItem] = snapshot.items.map { representations in
            let item = NSPasteboardItem()
            for (rawType, data) in representations {
                item.setData(data, forType: NSPasteboard.PasteboardType(rawType))
            }
            return item
        }

        pasteboard.writeObjects(restoredItems)
    }

    func clear() {
        pasteboard.clearContents()
    }

    func readString() -> String? {
        pasteboard.string(forType: .string)
    }

    func writeString(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
