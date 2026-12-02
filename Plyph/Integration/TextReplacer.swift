import AppKit
import ApplicationServices
import Foundation

enum TextReplacer {
    @discardableResult
    static func replace(
        _ text: String,
        snapshot: ClipboardSnapshot?,
        targetApp: NSRunningApplication?,
        sourceElement: AXUIElement?
    ) async throws -> Bool {
        let debugSession = PlyphDebug.newSession()
        let browserLike = isBrowserLike(targetApp)
        let sourceInWebArea = sourceElement.map(isInsideWebArea) ?? false

        PlyphDebug.log(
            "REPLACE BEGIN outputLen=\(text.count) browserLike=\(browserLike) sourceInWebArea=\(sourceInWebArea) axTrusted=\(AXAccess.isTrusted) target={\(PlyphDebug.appSummary(targetApp))} frontmost={\(PlyphDebug.frontmostSummary())} source={\(PlyphDebug.elementSummary(sourceElement))} snapshot=\(snapshot != nil)",
            session: debugSession)

        if let targetApp {
            let wasAlreadyActive = NSWorkspace.shared.frontmostApplication?.processIdentifier
                == targetApp.processIdentifier
            PlyphDebug.log(
                "Activating target app; wasAlreadyActive=\(wasAlreadyActive) before frontmost={\(PlyphDebug.frontmostSummary())}",
                session: debugSession)
            targetApp.activate(options: [.activateIgnoringOtherApps])
            await waitForApp(targetApp, timeout: 1.5)
            PlyphDebug.log(
                "Activation wait finished; frontmost={\(PlyphDebug.frontmostSummary())}",
                session: debugSession)

            if !browserLike && !sourceInWebArea && !wasAlreadyActive {
                let appElement = AXUIElementCreateApplication(targetApp.processIdentifier)
                var mainWindowRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(
                    appElement,
                    kAXMainWindowAttribute as CFString,
                    &mainWindowRef
                ) == .success,
                   let mainWindow = mainWindowRef {
                    AXUIElementSetAttributeValue(
                        appElement,
                        kAXFocusedWindowAttribute as CFString,
                        mainWindow)
                    AXUIElementSetAttributeValue(
                        unsafeBitCast(mainWindow, to: AXUIElement.self),
                        kAXMainAttribute as CFString,
                        true as CFTypeRef)
                }
            }

            try? await Task.sleep(
                nanoseconds: (browserLike || sourceInWebArea) ? 120_000_000 : 160_000_000)
        }

        let modifiersReleased = await KeyPoster.waitModifiersReleased()
        let currentFocused = AXElement.focusedElement()
        let focusedInWebArea = currentFocused.map(isInsideWebArea) ?? false
        let webContent = browserLike || sourceInWebArea || focusedInWebArea

        PlyphDebug.log(
            "Modifiers released=\(modifiersReleased) webContent=\(webContent) focusedInWebArea=\(focusedInWebArea) frontmost={\(PlyphDebug.frontmostSummary())} currentFocused={\(PlyphDebug.elementSummary(currentFocused))}",
            session: debugSession)
        guard modifiersReleased else {
            PlyphDebug.log("REPLACE ABORT releaseShortcutKeys", session: debugSession)
            throw PromptError.releaseShortcutKeys
        }

        // Web views can report AX write success without updating the DOM.
        if webContent {
            return await pasteWebContent(
                text,
                snapshot: snapshot,
                targetApp: targetApp,
                debugSession: debugSession)
        }

        if let sourceElement {
            if tryVerifiedAXReplace(
                on: sourceElement,
                to: text,
                label: "Tier1/source",
                debugSession: debugSession)
            {
                ClipboardStore.restore(snapshot)
                PlyphDebug.log("REPLACE END via Tier1/source", session: debugSession)
                return true
            }
        } else {
            PlyphDebug.log("Tier1/source skipped: sourceElement=nil", session: debugSession)
        }

        if let currentFocused {
            if tryVerifiedAXReplace(
                on: currentFocused,
                to: text,
                label: "Tier1/focused",
                debugSession: debugSession)
            {
                ClipboardStore.restore(snapshot)
                PlyphDebug.log("REPLACE END via Tier1/focused", session: debugSession)
                return true
            }
        } else {
            PlyphDebug.log("Tier1/focused skipped: system focused element=nil", session: debugSession)
        }

        if let sourceElement {
            if tryVerifiedWebKitOperation(
                on: sourceElement,
                to: text,
                label: "Tier1.5/source",
                debugSession: debugSession)
            {
                ClipboardStore.restore(snapshot)
                PlyphDebug.log("REPLACE END via Tier1.5/source", session: debugSession)
                return true
            }
        }

        if let element = AXElement.focusedElement() {
            if tryVerifiedWebKitOperation(
                on: element,
                to: text,
                label: "Tier1.5/focused",
                debugSession: debugSession)
            {
                ClipboardStore.restore(snapshot)
                PlyphDebug.log("REPLACE END via Tier1.5/focused", session: debugSession)
                return true
            }
        }

        let originalClipboard = snapshot ?? ClipboardStore.snapshot()
        ClipboardStore.write(text)
        let writtenCount = ClipboardStore.changeCount
        PlyphDebug.log(
            "Non-web clipboard write count=\(writtenCount) len=\(ClipboardStore.currentString().count)",
            session: debugSession)
        try? await Task.sleep(nanoseconds: 60_000_000)

        var dispatched = false
        if let targetApp {
            dispatched = await AXMenuAction.performPaste(in: targetApp)
        }
        PlyphDebug.log(
            "Non-web AX menu paste reported=\(dispatched)",
            session: debugSession)

        if !dispatched {
            dispatched = KeyPoster.postPasteUsingSystemEvents(debugSession: debugSession)
            PlyphDebug.log(
                "Non-web System Events paste dispatch=\(dispatched)",
                session: debugSession)
        }
        if !dispatched {
            dispatched = KeyPoster.postPaste(
                to: nil,
                debugSession: debugSession)
            PlyphDebug.log(
                "Non-web CGEvent paste dispatch=\(dispatched)",
                session: debugSession)
        }

        try? await Task.sleep(nanoseconds: 700_000_000)
        if ClipboardStore.changeCount == writtenCount {
            if let originalClipboard {
                ClipboardStore.restore(originalClipboard)
            } else {
                ClipboardStore.clear()
            }
        }
        PlyphDebug.log("REPLACE END non-web fallback dispatched=\(dispatched)", session: debugSession)
        return dispatched
    }

    static func sendUndo(to targetApp: NSRunningApplication?) async {
        guard await KeyPoster.waitModifiersReleased() else { return }
        try? await Task.sleep(nanoseconds: 25_000_000)
        KeyPoster.postUndo(to: targetApp)
    }

    private static func pasteWebContent(
        _ text: String,
        snapshot: ClipboardSnapshot?,
        targetApp: NSRunningApplication?,
        debugSession: String
    ) async -> Bool {
        let originalClipboard = snapshot ?? ClipboardStore.snapshot()
        let originalWasEmpty = originalClipboard == nil
        let beforeWriteCount = ClipboardStore.changeCount

        PlyphDebug.log(
            "WEB paste path BEGIN clipboardCount=\(beforeWriteCount) clipboardStringLen=\(ClipboardStore.currentString().count) originalWasEmpty=\(originalWasEmpty) frontmost={\(PlyphDebug.frontmostSummary())} focused={\(PlyphDebug.elementSummary(AXElement.focusedElement()))}",
            session: debugSession)

        ClipboardStore.write(text)
        let writtenCount = ClipboardStore.changeCount
        PlyphDebug.log(
            "WEB clipboard WRITE requestedLen=\(text.count) resultingLen=\(ClipboardStore.currentString().count) countBefore=\(beforeWriteCount) countAfter=\(writtenCount)",
            session: debugSession)

        try? await Task.sleep(nanoseconds: 100_000_000)
        PlyphDebug.log(
            "WEB BEFORE System Events paste target={\(PlyphDebug.appSummary(targetApp))} frontmost={\(PlyphDebug.frontmostSummary())} focused={\(PlyphDebug.elementSummary(AXElement.focusedElement()))}",
            session: debugSession)

        var dispatched = KeyPoster.postPasteUsingSystemEvents(debugSession: debugSession)
        PlyphDebug.log(
            "WEB System Events dispatch returned=\(dispatched)",
            session: debugSession)
        if !dispatched, let targetApp {
            dispatched = await AXMenuAction.performPaste(in: targetApp)
            PlyphDebug.log("WEB AX menu paste fallback returned=\(dispatched)", session: debugSession)
        }
        if !dispatched {
            dispatched = KeyPoster.postPaste(to: nil, debugSession: debugSession)
            PlyphDebug.log("WEB CGEvent fallback returned=\(dispatched)", session: debugSession)
        }

        try? await Task.sleep(nanoseconds: 700_000_000)
        PlyphDebug.log(
            "WEB AFTER paste frontmost={\(PlyphDebug.frontmostSummary())} focused={\(PlyphDebug.elementSummary(AXElement.focusedElement()))} clipboardCount=\(ClipboardStore.changeCount) clipboardLen=\(ClipboardStore.currentString().count)",
            session: debugSession)

        if ClipboardStore.changeCount == writtenCount {
            if let originalClipboard {
                ClipboardStore.restore(originalClipboard)
                PlyphDebug.log("WEB clipboard restored original snapshot", session: debugSession)
            } else {
                ClipboardStore.clear()
                PlyphDebug.log("WEB clipboard restored original empty state", session: debugSession)
            }
        } else {
            PlyphDebug.log(
                "WEB clipboard not restored because another process changed it writtenCount=\(writtenCount) currentCount=\(ClipboardStore.changeCount)",
                session: debugSession)
        }

        PlyphDebug.log(
            "REPLACE END web path dispatched=\(dispatched)",
            session: debugSession)
        return dispatched
    }

    private static func isBrowserLike(_ app: NSRunningApplication?) -> Bool {
        guard let bundleID = app?.bundleIdentifier?.lowercased() else { return false }
        let markers = [
            "safari", "webkit", "chrome", "chromium", "firefox", "edge",
            "brave", "vivaldi", "opera", "thebrowser"
        ]
        return markers.contains { bundleID.contains($0) }
    }

    private static func tryVerifiedAXReplace(
        on element: AXUIElement,
        to text: String,
        label: String,
        debugSession: String
    ) -> Bool {
        let settable = AXElement.selectedTextSettable(element)
        PlyphDebug.log(
            "\(label) settable=\(settable) element={\(PlyphDebug.elementSummary(element))}",
            session: debugSession)
        guard settable else { return false }

        let beforeValue = AXElement.valueString(of: element)
        let beforeSelected = AXElement.selectedText(of: element)
        let success = AXElement.setSelectedText(element, to: text)
        PlyphDebug.log("\(label) setSelectedText success=\(success)", session: debugSession)
        guard success else { return false }

        return verifyAXMutation(
            on: element,
            beforeValue: beforeValue,
            beforeSelected: beforeSelected,
            replacement: text,
            label: label,
            debugSession: debugSession)
    }

    private static func tryVerifiedWebKitOperation(
        on element: AXUIElement,
        to text: String,
        label: String,
        debugSession: String
    ) -> Bool {
        let beforeValue = AXElement.valueString(of: element)
        let beforeSelected = AXElement.selectedText(of: element)
        let success = AXElement.performWebKitTextOperationReplace(element: element, text: text)
        PlyphDebug.log("\(label) AXTextOperation success=\(success)", session: debugSession)
        guard success else { return false }

        return verifyAXMutation(
            on: element,
            beforeValue: beforeValue,
            beforeSelected: beforeSelected,
            replacement: text,
            label: label,
            debugSession: debugSession)
    }

    private static func verifyAXMutation(
        on element: AXUIElement,
        beforeValue: String?,
        beforeSelected: String?,
        replacement: String,
        label: String,
        debugSession: String
    ) -> Bool {
        if let beforeSelected, beforeSelected == replacement {
            return true
        }
        let afterValue = AXElement.valueString(of: element)
        let afterSelected = AXElement.selectedText(of: element)

        if let beforeValue, let afterValue, beforeValue == afterValue {
            PlyphDebug.log(
                "\(label) reported success but AXValue unchanged (len=\(beforeValue.count)); falling back to paste",
                session: debugSession)
            return false
        }
        if let beforeSelected, !beforeSelected.isEmpty,
           let afterSelected, afterSelected == beforeSelected
        {
            PlyphDebug.log(
                "\(label) reported success but AXSelectedText unchanged (len=\(beforeSelected.count)); falling back to paste",
                session: debugSession)
            return false
        }
        return true
    }

    private static func isInsideWebArea(_ element: AXUIElement) -> Bool {
        var current: AXUIElement? = element
        for _ in 0..<120 {
            guard let node = current else { return false }
            if role(of: node) == "AXWebArea" {
                return true
            }
            if AXElement.hasAttribute(node, "AXDOMClassList")
                || AXElement.hasAttribute(node, "AXDOMIdentifier")
            {
                return true
            }

            var parentRef: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(
                node,
                kAXParentAttribute as CFString,
                &parentRef)
            guard error == .success, let parentRef else { return false }
            current = unsafeBitCast(parentRef, to: AXUIElement.self)
        }
        return false
    }

    private static func role(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXRoleAttribute as CFString,
            &value) == .success else { return nil }
        return value as? String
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
