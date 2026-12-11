import AppKit

/// Saves and restores the full contents of the general pasteboard so the
/// paste-based insertion never loses what the user had copied.
struct ClipboardSnapshot {
    let items: [[NSPasteboard.PasteboardType: Data]]
    let changeCount: Int

    var isEmpty: Bool { items.isEmpty }
}

enum ClipboardManager {
    private static let pasteboard = NSPasteboard.general

    static func snapshot() -> ClipboardSnapshot {
        var items: [[NSPasteboard.PasteboardType: Data]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { dict[type] = data }
            }
            if !dict.isEmpty { items.append(dict) }
        }
        return ClipboardSnapshot(items: items, changeCount: pasteboard.changeCount)
    }

    /// Puts `text` on the pasteboard and returns the resulting change count.
    @discardableResult
    static func setText(_ text: String) -> Int {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return pasteboard.changeCount
    }

    /// Restores a snapshot, but only if nothing else has modified the
    /// pasteboard since we wrote our transcription (`expectedChangeCount`).
    static func restore(_ snapshot: ClipboardSnapshot, ifChangeCountIs expectedChangeCount: Int) {
        guard pasteboard.changeCount == expectedChangeCount else {
            Logger.shared.debug("Clipboard changed by another app; not restoring")
            return
        }
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }
        let restored = snapshot.items.map { dict -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in dict { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}
