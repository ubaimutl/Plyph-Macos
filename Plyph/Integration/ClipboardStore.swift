import AppKit
import Foundation

struct ClipboardSnapshot {
    let items: [[NSPasteboard.PasteboardType: Data]]
    let string: String
}

enum ClipboardStore {
    static var changeCount: Int {
        NSPasteboard.general.changeCount
    }

    static func currentString() -> String {
        NSPasteboard.general.string(forType: .string) ?? ""
    }

    static func clear() {
        NSPasteboard.general.clearContents()
    }

    static func write(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func snapshot() -> ClipboardSnapshot? {
        let pasteboard = NSPasteboard.general
        let string = pasteboard.string(forType: .string) ?? ""
        var items: [[NSPasteboard.PasteboardType: Data]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var data: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let bytes = item.data(forType: type) {
                    data[type] = bytes
                }
            }
            if !data.isEmpty {
                items.append(data)
            }
        }
        if items.isEmpty && string.isEmpty {
            return nil
        }
        return ClipboardSnapshot(items: items, string: string)
    }

    static func restore(_ snapshot: ClipboardSnapshot?) {
        guard let snapshot else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if snapshot.items.isEmpty {
            return
        }
        for stored in snapshot.items {
            let item = NSPasteboardItem()
            for (type, data) in stored {
                item.setData(data, forType: type)
            }
            pasteboard.writeObjects([item])
        }
    }
}
