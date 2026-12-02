import AppKit
import ApplicationServices

enum AXAccess {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    static func promptIfNeeded() -> Bool {
        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
        ] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openSystemSettings() {
        guard let url = URL(
            string:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ) else { return }
        NSWorkspace.shared.open(url)
    }
}

enum AXElement {
    static func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            systemWide, kAXFocusedUIElementAttribute as CFString, &value)
        guard error == .success, let raw = value else { return nil }
        return unsafeBitCast(raw, to: AXUIElement.self)
    }

    static func waitFocusRestored(
        in app: NSRunningApplication,
        timeout: TimeInterval = 1.5
    ) async {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        let deadline = Date().addingTimeInterval(timeout)

        try? await Task.sleep(nanoseconds: 100_000_000)

        var previousDescription: String?
        while Date() < deadline {
            var value: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(
                appElement, kAXFocusedUIElementAttribute as CFString, &value)
            let desc: String?
            if err == .success, let el = value {
                var role: CFTypeRef?
                AXUIElementCopyAttributeValue(
                    unsafeBitCast(el, to: AXUIElement.self),
                    kAXRoleAttribute as CFString, &role)
                desc = role as? String
            } else {
                desc = nil
            }

            if desc != nil && desc == previousDescription {
                return
            }
            previousDescription = desc
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    static func selectedText(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            element, kAXSelectedTextAttribute as CFString, &value)
        guard error == .success, let text = value as? String else { return nil }
        return text
    }

    static func valueString(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            element, kAXValueAttribute as CFString, &value)
        guard error == .success, let text = value as? String else { return nil }
        return text
    }

    static func hasAttribute(_ element: AXUIElement, _ attribute: String) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
    }

    static func selectedTextSettable(_ element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        let error = AXUIElementIsAttributeSettable(
            element, kAXSelectedTextAttribute as CFString, &settable)
        return error == .success && settable.boolValue
    }

    @discardableResult
    static func setSelectedText(_ element: AXUIElement, to text: String) -> Bool {
        let error = AXUIElementSetAttributeValue(
            element, kAXSelectedTextAttribute as CFString, text as CFTypeRef)
        return error == .success
    }

    @discardableResult
    static func performWebKitTextOperationReplace(element: AXUIElement, text: String) -> Bool {
        var rangeRef: CFTypeRef?
        let rangeErr = AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &rangeRef)
        
        guard rangeErr == .success, let range = rangeRef else { return false }
        
        let operationTypes = [
            "TextOperationReplacePreserveCase",
            "AXTextOperationReplacePreserveCase",
            "TextOperationReplace",
            "AXTextOperationReplace"
        ]
        
        for type in operationTypes {
            let params: [String: Any] = [
                "AXTextOperationType": type,
                "AXTextOperationMarkerRanges": [range],
                "AXTextOperationReplacementString": text
            ]
            var resultRef: CFTypeRef?
            let err = AXUIElementCopyParameterizedAttributeValue(
                element, "AXTextOperation" as CFString, params as CFDictionary, &resultRef)
            
            if err == .success {
                return true
            }
        }
        return false
    }
}

enum AXMenuAction {
    @MainActor
    @discardableResult
    static func performPaste(in app: NSRunningApplication) async -> Bool {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            var menuBarRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(
                appElement, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
               let menuBarRef {
                let menuBar = unsafeBitCast(menuBarRef, to: AXUIElement.self)
                var childrenRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(
                    menuBar, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                   let menus = childrenRef as? [AXUIElement] {
                    
                    for menu in menus {
                        if searchAndPressPaste(in: menu) {
                            return true
                        }
                    }
                }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private static func searchAndPressPaste(in element: AXUIElement) -> Bool {
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef) == .success,
           let title = titleRef as? String {
            let lower = title.lowercased()
            if lower.hasPrefix("paste") || lower.hasPrefix("einsetzen") || lower.hasPrefix("coller") ||
               lower.hasPrefix("pegar") || lower.hasPrefix("incolla") || lower.hasPrefix("貼") || lower.hasPrefix("粘") {
                
                var enabledRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabledRef) == .success,
                   let enabled = enabledRef as? Bool, enabled == true {
                    let err = AXUIElementPerformAction(element, kAXPressAction as CFString)
                    if err == .success {
                        return true
                    }
                }
                return false
            }
        }

        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                if searchAndPressPaste(in: child) {
                    return true
                }
            }
        }
        return false
    }

    static func isCopyEnabled(in app: NSRunningApplication) -> Bool {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            appElement, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBarRef else { return false }
        let menuBar = unsafeBitCast(menuBarRef, to: AXUIElement.self)

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            menuBar, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let menus = childrenRef as? [AXUIElement] else { return false }

        for menu in menus {
            if searchAndCheckCopyEnabled(in: menu) {
                return true
            }
        }
        return false
    }

    private static func searchAndCheckCopyEnabled(in element: AXUIElement) -> Bool {
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef) == .success,
           let title = titleRef as? String {
            let lower = title.lowercased()
            if lower.hasPrefix("copy") || lower.hasPrefix("kopieren") || lower.hasPrefix("copier") ||
               lower.hasPrefix("copiar") || lower.hasPrefix("copia") || lower.hasPrefix("拷") || lower.hasPrefix("复") {
                
                var enabledRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabledRef) == .success,
                   let enabled = enabledRef as? Bool {
                    return enabled
                }
                return false
            }
        }

        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                if searchAndCheckCopyEnabled(in: child) {
                    return true
                }
            }
        }
        return false
    }
}
