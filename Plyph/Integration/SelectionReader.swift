import AppKit
import ApplicationServices
import Foundation

struct Selection {
    let text: String
    let clipboardSnapshot: ClipboardSnapshot?
    let focusedElement: AXUIElement?
}

enum SelectionReader {
    static func read(
        settings: SettingsStore, frontApp: NSRunningApplication?
    ) async throws -> Selection {
        if let element = focusedElement(in: frontApp),
            let text = AXElement.selectedText(of: element),
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return Selection(
                text: text,
                clipboardSnapshot: nil,
                focusedElement: element)
        }

        return try await readViaExplicitCopy(settings: settings, frontApp: frontApp)
    }

    static func readViaExplicitCopy(
        settings: SettingsStore,
        frontApp: NSRunningApplication?,
        allowClipboardFallback: Bool = true,
        timeout: TimeInterval = 2.0
    ) async throws -> Selection {
        guard await KeyPoster.waitModifiersReleased() else {
            throw PromptError.releaseShortcutKeys
        }

        if let frontApp {
            frontApp.activate(options: [.activateIgnoringOtherApps])
            await waitForApp(frontApp, timeout: 1.5)
            await AXElement.waitFocusRestored(in: frontApp, timeout: 1.0)
        } else {
            try? await Task.sleep(nanoseconds: 60_000_000)
        }

        let captureElement = focusedElement(in: frontApp)
        let previous = ClipboardStore.snapshot()
        ClipboardStore.clear()
        let clearedCount = ClipboardStore.changeCount

        KeyPoster.postCopy()

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 30_000_000)
            if ClipboardStore.changeCount != clearedCount {
                let text = ClipboardStore.currentString()
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ClipboardStore.restore(previous)
                    return Selection(
                        text: text,
                        clipboardSnapshot: previous,
                        focusedElement: captureElement)
                }
            }
        }

        ClipboardStore.restore(previous)

        if allowClipboardFallback && settings.clipboardFallback,
            let text = previous?.string,
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return Selection(
                text: text,
                clipboardSnapshot: nil,
                focusedElement: captureElement)
        }

        throw PromptError.selectionCaptureFailed
    }

    private static func focusedElement(in app: NSRunningApplication?) -> AXUIElement? {
        guard let app else { return AXElement.focusedElement() }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &value)
        guard error == .success, let raw = value else { return nil }
        return unsafeBitCast(raw, to: AXUIElement.self)
    }

    private static func waitForApp(_ app: NSRunningApplication, timeout: TimeInterval) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                return
            }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
    }
}
