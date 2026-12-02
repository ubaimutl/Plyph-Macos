import AppKit
import ApplicationServices

@MainActor
final class SelectionDotController: NSObject {

    static let shared = SelectionDotController()
    private override init() { super.init() }

    private var enabled = false
    private let toolbar = SelectionToolbarController()
    private var debounceTask: Task<Void, Never>?
    private var onAction: ((ActionReference, NSRunningApplication?, NSPoint, NSRect?) -> Void)?
    private var onMore: ((NSRunningApplication?, SelectionContext, NSRect?) -> Void)?
    var shouldSuppressToolbar: (() -> Bool)?
    private var mouseDownLocation: NSPoint?

    private(set) var lastSelectionAnchor: NSPoint?
    private(set) var lastSelectionRect: NSRect?
    private(set) var lastSelectionTimestamp: Date?

    private var globalMouseUpMonitor: Any?
    private var localMouseUpMonitor: Any?
    private var globalDismissMonitor: Any?
    private var localDismissMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []

    private static let protectedBundleIdentifiers: Set<String> = [
        "com.apple.loginwindow",
        "com.apple.screensaver.engine",
        "com.apple.systemuiserver",
        "com.apple.spotlight",
        "com.apple.securityagent",
        "com.apple.passwords",
        "com.apple.keychainaccess",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.dock",
        "com.raycast.macos",
        "com.runningwithcrayons.alfred",
        "com.runningwithcrayons.alfred-3",
        "com.runningwithcrayons.alfred-4",
        "com.runningwithcrayons.alfred-5",
        "com.1password.1password",
        "com.1password.7",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.lastpass.lastpass",
    ]

    private static let browserBundleIdentifiers: Set<String> = [
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.google.chrome.beta",
        "com.google.chrome.dev",
        "org.chromium.chromium",
        "com.brave.browser",
        "com.brave.browser.beta",
        "com.brave.browser.nightly",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.beta",
        "com.microsoft.edgemac.dev",
        "company.thebrowser.browser",
        "company.thebrowser.dia",
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera",
        "com.operasoftware.operagx",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "app.zen-browser.zen",
        "org.mozilla.librewolf",
        "one.ablaze.floorp",
        "com.kagi.kagimacos",
        "com.sigmaos.sigmaos.macos",
    ]

    private static let unsupportedControlRoles: Set<String> = [
        "AXButton",
        "AXCheckBox",
        "AXRadioButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXMenuItem",
        "AXMenu",
        "AXMenuBar",
        "AXMenuBarItem",
        "AXSlider",
        "AXIncrementor",
        "AXScrollBar",
        "AXSplitter",
        "AXTabGroup",
        "AXToolbar",
        "AXImage",
        "AXProgressIndicator",
        "AXColorWell",
        "AXDisclosureTriangle",
        "AXDateField",
        "AXDockItem",
    ]

    private static let suppressedChromeIdentifiers: [String] = [
        "urlbar-input",
        "urlbar",
        "searchbar",
        "findbar-textbox",
        "web_browser_address_and_search_field",
        "addressandsearchfield",
        "omnibox",
        "locationbar",
        "saveasnametextfield",
        "nsnavpanel",
    ]

    private var isSuppressedByOverlay: Bool {
        shouldSuppressToolbar?() == true || ActionPaletteController.shared.isOpen
    }

    // MARK: - Public

    func start(
        onAction: @escaping (ActionReference, NSRunningApplication?, NSPoint, NSRect?) -> Void,
        onMore: @escaping (NSRunningApplication?, SelectionContext, NSRect?) -> Void
    ) {
        self.onAction = onAction
        self.onMore = onMore
        guard !enabled else { return }
        enabled = true
        installMonitors()
    }

    func stop() {
        guard enabled else { return }
        enabled = false
        removeMonitors()
        hideDot()
    }

    func hideToolbar() {
        hideDot()
    }

    func currentSelectionScreenRect(for app: NSRunningApplication?) -> NSRect? {
        let element: AXUIElement?
        if let app {
            let appEl = AXUIElementCreateApplication(app.processIdentifier)
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
               let ref
            {
                element = unsafeBitCast(ref, to: AXUIElement.self)
            } else {
                element = AXElement.focusedElement()
            }
        } else {
            element = AXElement.focusedElement()
        }
        guard let element else { return recentSelectionRectIfFresh() }

        let mainDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height
        if let rect = selectionRect(in: element, mainDisplayHeight: mainDisplayHeight) {
            return rect
        }
        return recentSelectionRectIfFresh()
    }

    private func recentSelectionRectIfFresh() -> NSRect? {
        guard let ts = lastSelectionTimestamp, Date().timeIntervalSince(ts) < 6.0 else { return nil }
        return lastSelectionRect
    }

    // MARK: - Event Monitoring

    private func installMonitors() {
        guard globalMouseUpMonitor == nil else { return }

        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseUp]
        ) { [weak self] event in
            guard let self else { return }
            if event.modifierFlags.contains(.command) {
                Task { @MainActor in
                    self.mouseDownLocation = nil
                    self.hideDot()
                }
                return
            }
            let loc = NSEvent.mouseLocation
            let clickCount = event.clickCount
            let shiftPressed = event.modifierFlags.contains(.shift)
            Task { @MainActor in
                if self.isSuppressedByOverlay {
                    self.mouseDownLocation = nil
                    self.hideDot()
                    return
                }
                if self.toolbar.isShowingActionStatus {
                    self.mouseDownLocation = nil
                    return
                }
                if self.toolbar.isVisible, self.toolbar.frame.contains(loc) {
                    self.mouseDownLocation = nil
                    return
                }

                let dragged = self.mouseDownLocation.map {
                    self.distanceSquared(from: $0, to: loc) >= 16
                } ?? false
                self.mouseDownLocation = nil

                let selectionGesture = dragged || clickCount >= 2 || shiftPressed
                guard selectionGesture else {
                    self.hideDot()
                    return
                }
                self.scheduleCheck(
                    mouseLocation: loc,
                    selectionGesture: selectionGesture)
            }
        }

        localMouseUpMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseUp]
        ) { [weak self] event in
            guard let self else { return event }
            Task { @MainActor in
                self.mouseDownLocation = nil
            }
            return event
        }

        let dismissMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]

        globalDismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: dismissMask) { [weak self] event in
            guard let self else { return }
            if event.type == .leftMouseDown {
                let location = NSEvent.mouseLocation
                Task { @MainActor in self.mouseDownLocation = location }
            }
            guard self.toolbar.isVisible else { return }
            if event.type == .keyDown && event.keyCode == 53 {
                Task { @MainActor in self.toolbar.handleEscape() }
                return
            }
            if self.toolbar.isShowingActionStatus { return }
            if event.type == .leftMouseDown || event.type == .rightMouseDown
                || event.type == .otherMouseDown || event.type == .scrollWheel
            {
                let mouseLoc = NSEvent.mouseLocation
                if self.toolbar.frame.contains(mouseLoc) || ActionPaletteController.shared.contains(screenPoint: mouseLoc) {
                    return
                }
            }
            Task { @MainActor in self.hideDot() }
        }

        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: dismissMask) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDown {
                let location = NSEvent.mouseLocation
                Task { @MainActor in self.mouseDownLocation = location }
            }
            guard self.toolbar.isVisible else { return event }
            if event.type == .keyDown && event.keyCode == 53 {
                Task { @MainActor in self.toolbar.handleEscape() }
                return event
            }
            if self.toolbar.isShowingActionStatus { return event }
            if event.type == .leftMouseDown || event.type == .rightMouseDown
                || event.type == .otherMouseDown || event.type == .scrollWheel
            {
                let mouseLoc = NSEvent.mouseLocation
                if self.toolbar.frame.contains(mouseLoc) || ActionPaletteController.shared.contains(screenPoint: mouseLoc) {
                    return event
                }
            }
            Task { @MainActor in self.hideDot() }
            return event
        }

        let nc = NSWorkspace.shared.notificationCenter
        let obs1 = nc.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.toolbar.isShowingActionStatus else { return }
                self.hideDot()
            }
        }
        let obs2 = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.toolbar.isShowingActionStatus else { return }
                self.hideDot()
            }
        }
        workspaceObservers = [obs1, obs2]
    }

    private func removeMonitors() {
        if let m = globalMouseUpMonitor {
            NSEvent.removeMonitor(m)
            globalMouseUpMonitor = nil
        }
        if let m = localMouseUpMonitor {
            NSEvent.removeMonitor(m)
            localMouseUpMonitor = nil
        }
        if let m = globalDismissMonitor {
            NSEvent.removeMonitor(m)
            globalDismissMonitor = nil
        }
        if let m = localDismissMonitor {
            NSEvent.removeMonitor(m)
            localDismissMonitor = nil
        }
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
    }

    private func scheduleCheck(mouseLocation: NSPoint, selectionGesture: Bool) {
        debounceTask?.cancel()
        guard !isSuppressedByOverlay else {
            hideDot()
            return
        }
        debounceTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            self.evaluateCurrentSelection(
                mouseLocation: mouseLocation,
                selectionGesture: selectionGesture)
        }
    }

    // MARK: - Selection Evaluation & Suppression Rules

    private func evaluateCurrentSelection(
        mouseLocation: NSPoint,
        selectionGesture: Bool
    ) {
        guard !isSuppressedByOverlay else {
            hideDot()
            return
        }
        guard selectionGesture else {
            hideDot()
            return
        }
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return }
        if frontApp.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            hideDot()
            return
        }

        let bundleID = frontApp.bundleIdentifier
        if let bundleID {
            if Self.protectedBundleIdentifiers.contains(bundleID.lowercased()) {
                hideDot()
                return
            }
            if SettingsStore.shared.isAppExcluded(bundleIdentifier: bundleID) {
                hideDot()
                return
            }
        }

        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        var element: AXUIElement?
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            appElement, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
           let focusedRef {
            element = unsafeBitCast(focusedRef, to: AXUIElement.self)
        }

        if element == nil {
            element = AXElement.focusedElement()
        }

        var hitElement: AXUIElement?
        let systemWide = AXUIElementCreateSystemWide()
        let mainDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height
        let axY = mainDisplayHeight - mouseLocation.y
        _ = AXUIElementCopyElementAtPosition(
            systemWide, Float(mouseLocation.x), Float(axY), &hitElement)

        let candidates = selectionCandidates(focused: element, hit: hitElement)

        for candidate in candidates {
            if isSecureField(element: candidate) {
                hideDot()
                return
            }
        }

        var selectedElement: AXUIElement?
        for candidate in candidates {
            if hasNonEmptySelection(in: candidate) {
                selectedElement = candidate
                break
            }
        }

        guard let selectedElement else {
            hideDot()
            return
        }

        if shouldSuppressForElement(selectedElement, hitElement: hitElement, bundleIdentifier: bundleID) {
            hideDot()
            return
        }

        let resolvedText = selectedText(in: selectedElement)
        if let resolvedText {
            guard Self.isMeaningfulSelection(resolvedText) else {
                hideDot()
                return
            }
        } else if selectionRangeLength(in: selectedElement) < 2 {
            hideDot()
            return
        }

        let proximity = selectionProximity(
            to: mouseLocation,
            in: selectedElement,
            mainDisplayHeight: mainDisplayHeight)
        guard proximity == true || (proximity == nil && selectionGesture) else {
            hideDot()
            return
        }

        let rect = selectionRect(in: selectedElement, mainDisplayHeight: mainDisplayHeight)
        let anchor: NSPoint
        if SettingsStore.shared.floatingToolbarPosition == "cursor" {
            anchor = mouseLocation
        } else {
            anchor = selectionAnchor(
                element: selectedElement,
                mainDisplayHeight: mainDisplayHeight,
                mouseLocation: mouseLocation) ?? mouseLocation
        }

        lastSelectionAnchor = anchor
        lastSelectionRect = rect
        lastSelectionTimestamp = Date()

        let context = SelectionContext(
            text: resolvedText ?? "",
            bundleIdentifier: bundleID,
            isEditable: isEditable(element: selectedElement))
        showDot(
            near: anchor,
            selectionRect: rect,
            on: screen(containing: mouseLocation),
            context: context,
            targetApp: frontApp)
    }

    // MARK: - Selection Heuristics

    static func isMeaningfulSelection(_ rawText: String) -> Bool {
        let strippedScalars = rawText.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0xFFFC, 0xFFFD, // Object replacement / inline attachments
                 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD:
                return false
            default:
                return !CharacterSet.controlCharacters.contains(scalar)
                    || scalar == "\n" || scalar == "\r" || scalar == "\t"
            }
        }
        let cleaned = String(String.UnicodeScalarView(strippedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2 else { return false }

        var letterCount = 0
        for scalar in cleaned.unicodeScalars {
            if CharacterSet.letters.contains(scalar) {
                letterCount += 1
                if letterCount >= 2 { return true }
            }
        }
        return false
    }

    static func shouldSuppressFieldMetadata(
        bundleIdentifier: String?,
        role: String?,
        subrole: String?,
        identifier: String?,
        description: String?,
        placeholder: String?,
        inWebArea: Bool,
        inToolbar: Bool,
        inFileBrowser: Bool
    ) -> Bool {
        let bundle = bundleIdentifier?.lowercased() ?? ""
        let roleStr = role ?? ""
        let subroleStr = subrole ?? ""
        let idLower = identifier?.lowercased() ?? ""
        let descLower = description?.lowercased() ?? ""
        let placeholderLower = placeholder?.lowercased() ?? ""

        if roleStr == "AXSecureTextField" || subroleStr == "AXSecureTextField" {
            return true
        }
        if Self.unsupportedControlRoles.contains(roleStr) {
            return true
        }

        if !idLower.isEmpty,
           Self.suppressedChromeIdentifiers.contains(where: { idLower.contains($0) })
        {
            return true
        }

        if Self.browserBundleIdentifiers.contains(bundle), !inWebArea {
            return true
        }

        if bundle == "com.apple.finder" {
            if inFileBrowser || inToolbar
                || roleStr == "AXSearchField" || subroleStr == "AXSearchField"
                || roleStr == "AXTextField" || roleStr == "AXOutline"
                || roleStr == "AXBrowser" || roleStr == "AXList"
                || roleStr == "AXIcon" || roleStr == "AXTable"
            {
                return true
            }
        }

        if !inWebArea {
            if roleStr == "AXSearchField" || subroleStr == "AXSearchField" {
                return true
            }
            if inFileBrowser && (roleStr == "AXTextField" || roleStr == "AXComboBox" || roleStr == "AXStaticText") {
                return true
            }
            if inToolbar && (roleStr == "AXTextField" || roleStr == "AXComboBox") {
                return true
            }
            if roleStr == "AXComboBox" {
                return true
            }
            if roleStr == "AXTextField" {
                let combinedHint = descLower + " " + placeholderLower
                let chromeHints = [
                    "address and search",
                    "address bar",
                    "search or enter",
                    "search files",
                    "find in page",
                ]
                if chromeHints.contains(where: { combinedHint.contains($0) }) {
                    return true
                }
            }
        }

        return false
    }

    private func shouldSuppressForElement(
        _ element: AXUIElement,
        hitElement: AXUIElement?,
        bundleIdentifier: String?
    ) -> Bool {
        let role = axStringAttribute(element, kAXRoleAttribute as CFString)
        let subrole = axStringAttribute(element, kAXSubroleAttribute as CFString)
        let identifier = axStringAttribute(element, kAXIdentifierAttribute as CFString)
        let description = axStringAttribute(element, kAXDescriptionAttribute as CFString)
        let placeholder = axStringAttribute(element, "AXPlaceholderValue" as CFString)

        var inWebArea = AXElement.hasAttribute(element, "AXDOMClassList")
            || AXElement.hasAttribute(element, "AXDOMIdentifier")
        var inToolbar = false
        var inFileBrowser = false
        var matchedChromeIdentifier = false

        var current: AXUIElement? = element
        var depth = 0
        while let node = current, depth < 64 {
            let nodeRole = axStringAttribute(node, kAXRoleAttribute as CFString) ?? ""
            if nodeRole == "AXWebArea" {
                inWebArea = true
                break
            }
            if depth < 8 {
                if nodeRole == "AXToolbar" || nodeRole == "AXMenuBar" || nodeRole == "AXTabGroup" {
                    inToolbar = true
                }
                if nodeRole == "AXOutline" || nodeRole == "AXBrowser" || nodeRole == "AXIcon" {
                    inFileBrowser = true
                }
            }
            if depth < 4, let nodeID = axStringAttribute(node, kAXIdentifierAttribute as CFString)?.lowercased() {
                if Self.suppressedChromeIdentifiers.contains(where: { nodeID.contains($0) }) {
                    matchedChromeIdentifier = true
                }
            }
            var parentRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, kAXParentAttribute as CFString, &parentRef) == .success,
               let parentRef
            {
                current = unsafeBitCast(parentRef, to: AXUIElement.self)
            } else {
                current = nil
            }
            depth += 1
        }

        if matchedChromeIdentifier {
            return true
        }

        if let hitElement,
           let hitRole = axStringAttribute(hitElement, kAXRoleAttribute as CFString),
           Self.unsupportedControlRoles.contains(hitRole),
           !inWebArea
        {
            return true
        }

        return Self.shouldSuppressFieldMetadata(
            bundleIdentifier: bundleIdentifier,
            role: role,
            subrole: subrole,
            identifier: identifier,
            description: description,
            placeholder: placeholder,
            inWebArea: inWebArea,
            inToolbar: inToolbar,
            inFileBrowser: inFileBrowser)
    }

    private func axStringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &ref) == .success else { return nil }
        return ref as? String
    }

    private func selectionRangeLength(in element: AXUIElement) -> Int {
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeRef,
           let range = cfRange(from: rangeRef)
        {
            return range.length
        }
        return 0
    }

    private func selectionCandidates(
        focused: AXUIElement?, hit: AXUIElement?
    ) -> [AXUIElement] {
        var result: [AXUIElement] = []

        for root in [focused, hit].compactMap({ $0 }) {
            var current: AXUIElement? = root
            var depth = 0
            while let candidate = current, depth < 8 {
                if !result.contains(where: { CFEqual($0, candidate) }) {
                    result.append(candidate)
                }

                var parentRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(
                    candidate, kAXParentAttribute as CFString, &parentRef) == .success,
                   let parentRef {
                    current = unsafeBitCast(parentRef, to: AXUIElement.self)
                } else {
                    current = nil
                }
                depth += 1
            }
        }
        return result
    }

    private func hasNonEmptySelection(in element: AXUIElement) -> Bool {
        var textRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element, kAXSelectedTextAttribute as CFString, &textRef) == .success,
           let text = textRef as? String,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }

        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeRef,
           let range = cfRange(from: rangeRef), range.length > 0 {
            return true
        }

        var markerRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, "AXSelectedTextMarkerRange" as CFString, &markerRef) == .success,
              let markerRef else { return false }

        var markerTextRef: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(
            element, "AXStringForTextMarkerRange" as CFString,
            markerRef, &markerTextRef) == .success,
           let text = markerTextRef as? String {
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        var attributedRef: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(
            element, "AXAttributedStringForTextMarkerRange" as CFString,
            markerRef, &attributedRef) == .success,
           let text = attributedRef as? NSAttributedString {
            return !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return false
    }

    private func selectedText(in element: AXUIElement) -> String? {
        if let text = AXElement.selectedText(of: element),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        var markerRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, "AXSelectedTextMarkerRange" as CFString, &markerRef) == .success,
              let markerRef else { return nil }
        for attribute in [
            "AXStringForTextMarkerRange",
            "AXAttributedStringForTextMarkerRange",
        ] {
            var value: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element, attribute as CFString, markerRef, &value) == .success {
                if let text = value as? String { return text }
                if let text = value as? NSAttributedString { return text.string }
            }
        }
        return nil
    }

    private func isEditable(element: AXUIElement) -> Bool {
        if AXElement.selectedTextSettable(element) { return true }
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element, "AXEditable" as CFString, &value) == .success,
           let editable = value as? Bool {
            return editable
        }
        return false
    }

    private func isSecureField(element: AXUIElement) -> Bool {
        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String,
           role == "AXSecureTextField" {
            return true
        }

        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let subrole = subroleRef as? String,
           subrole == "AXSecureTextField" {
            return true
        }

        return false
    }

    private func selectionRect(in element: AXUIElement, mainDisplayHeight: CGFloat) -> NSRect? {
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeRef,
           let rect = boundsForAXValue(
                rangeRef,
                parameterizedAttribute: kAXBoundsForRangeParameterizedAttribute as CFString,
                in: element,
                mainDisplayHeight: mainDisplayHeight) {
            return rect
        }

        var markerRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element, "AXSelectedTextMarkerRange" as CFString, &markerRef) == .success,
           let markerRef,
           let rect = boundsForAXValue(
                markerRef,
                parameterizedAttribute: "AXBoundsForTextMarkerRange" as CFString,
                in: element,
                mainDisplayHeight: mainDisplayHeight) {
            return rect
        }
        return nil
    }

    private func selectionProximity(
        to point: NSPoint,
        in element: AXUIElement,
        mainDisplayHeight: CGFloat
    ) -> Bool? {
        if let rect = selectionRect(in: element, mainDisplayHeight: mainDisplayHeight) {
            return rect.insetBy(dx: -60, dy: -45).contains(point)
        }
        return nil
    }

    private func boundsForAXValue(
        _ value: CFTypeRef,
        parameterizedAttribute: CFString,
        in element: AXUIElement,
        mainDisplayHeight: CGFloat
    ) -> CGRect? {
        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, parameterizedAttribute, value, &boundsRef) == .success,
              let boundsRef, let axRect = cgRect(from: boundsRef),
              axRect.width > 0, axRect.height > 0 else { return nil }
        return appKitRect(from: axRect, mainDisplayHeight: mainDisplayHeight)
    }

    private func selectionAnchor(
        element: AXUIElement,
        mainDisplayHeight: CGFloat,
        mouseLocation: NSPoint
    ) -> NSPoint? {
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeRef,
           let selectedRange = cfRange(from: rangeRef), selectedRange.length > 0 {
            let first = CFRange(location: selectedRange.location, length: 1)
            let last = CFRange(
                location: selectedRange.location + selectedRange.length - 1,
                length: 1)
            let rects = [first, last].compactMap {
                boundsForRange($0, in: element, mainDisplayHeight: mainDisplayHeight)
            }
            if let closest = rects.min(by: {
                distanceSquared(from: $0.center, to: mouseLocation)
                    < distanceSquared(from: $1.center, to: mouseLocation)
            }) {
                return closest.center
            }
        }

        var markerRangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element, "AXSelectedTextMarkerRange" as CFString, &markerRangeRef) == .success,
           let markerRangeRef {
            var boundsRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                "AXBoundsForTextMarkerRange" as CFString,
                markerRangeRef, &boundsRef) == .success,
               let boundsRef {
                if let axRect = cgRect(from: boundsRef) {
                    let rect = appKitRect(from: axRect, mainDisplayHeight: mainDisplayHeight)
                    let compact = rect.width > 0 && rect.height > 0
                        && rect.width <= 320 && rect.height <= 80
                    let closeToRelease = rect.insetBy(dx: -50, dy: -40).contains(mouseLocation)
                    if compact && closeToRelease {
                        return NSPoint(
                            x: min(max(mouseLocation.x, rect.minX), rect.maxX),
                            y: min(max(mouseLocation.y, rect.minY), rect.maxY))
                    }
                }
            }
        }

        return nil
    }

    private func boundsForRange(
        _ range: CFRange,
        in element: AXUIElement,
        mainDisplayHeight: CGFloat
    ) -> CGRect? {
        var mutableRange = range
        guard let rangeValue = AXValueCreate(.cfRange, &mutableRange) else { return nil }
        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue, &boundsRef) == .success,
              let boundsRef, let axRect = cgRect(from: boundsRef),
              axRect.width > 0, axRect.height > 0, axRect.height < 200 else { return nil }
        return appKitRect(from: axRect, mainDisplayHeight: mainDisplayHeight)
    }

    private func cfRange(from value: CFTypeRef) -> CFRange? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange(location: 0, length: 0)
        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetValue(axValue, .cfRange, &range) else { return nil }
        return range
    }

    private func cgRect(from value: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetValue(axValue, .cgRect, &rect) else { return nil }
        return rect
    }

    private func appKitRect(from rect: CGRect, mainDisplayHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: mainDisplayHeight - rect.maxY,
            width: rect.width,
            height: rect.height)
    }

    private func distanceSquared(from lhs: NSPoint, to rhs: NSPoint) -> CGFloat {
        let dx = lhs.x - rhs.x
        let dy = lhs.y - rhs.y
        return dx * dx + dy * dy
    }

    private func screen(containing point: NSPoint) -> NSScreen? {
        if let exact = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            return exact
        }
        return NSScreen.screens.min {
            distanceSquared(from: $0.frame.center, to: point)
                < distanceSquared(from: $1.frame.center, to: point)
        }
    }

    private func showDot(
        near anchor: NSPoint,
        selectionRect: NSRect?,
        on screen: NSScreen?,
        context: SelectionContext,
        targetApp: NSRunningApplication?
    ) {
        let settings = SettingsStore.shared
        let actions = settings.resolvedQuickActions(for: context)
        let allActions = ActionCatalog.all(settings: settings)
            .filter { $0.isVisible(in: context) }
        toolbar.show(
            near: anchor,
            selectionRect: selectionRect,
            on: screen,
            actions: actions,
            allActions: allActions,
            onAction: { [weak self] reference in
                guard let self else { return }
                if reference == .ask {
                    self.toolbar.hide()
                } else if SettingsStore.shared.pointerFeedback {
                    self.toolbar.beginAction(reference)
                    FeedbackHUD.shared.attach(to: self.toolbar)
                } else {
                    self.toolbar.hide()
                }
                self.onAction?(reference, targetApp, anchor, selectionRect)
            })
    }

    private func hideDot() {
        debounceTask?.cancel()
        debounceTask = nil
        toolbar.hide()
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
