import AppKit

public struct PasteboardSnapshot: Sendable {
    private struct Item: Sendable {
        var payloads: [String: Data]
    }

    private var items: [Item]
    /// `NSPasteboard.changeCount` when the snapshot was taken.
    public private(set) var changeCount: Int

    @MainActor
    public static func take() -> PasteboardSnapshot {
        let pasteboard = NSPasteboard.general
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            var payloads: [String: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    payloads[type.rawValue] = data
                }
            }
            return Item(payloads: payloads)
        }
        return PasteboardSnapshot(items: items, changeCount: pasteboard.changeCount)
    }

    @MainActor
    public func restore() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let restored = items.map { item in
            let pasteboardItem = NSPasteboardItem()
            for (type, data) in item.payloads {
                pasteboardItem.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            return pasteboardItem
        }
        if !restored.isEmpty {
            pasteboard.writeObjects(restored)
        }
    }

    @MainActor
    public static func currentPlainText() -> String {
        NSPasteboard.general.string(forType: .string) ?? ""
    }
}
