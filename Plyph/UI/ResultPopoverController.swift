import AppKit
import Combine
import QuartzCore
import SwiftUI

@MainActor
final class ResultPopoverController: NSObject, NSWindowDelegate {
    enum Mode {
        case askInput(
            providerBadge: String,
            selectedText: String,
            onSubmit: (String, Bool) async -> Void,
            onCancel: () -> Void)
        case working(
            title: String,
            status: String,
            providerBadge: String,
            onCancel: () -> Void)
        case result(
            session: ResultSession,
            onOpenWorkspace: (ResultSession) -> Void)
        case error(
            message: String,
            onOpenSettings: (() -> Void)?,
            onCopyError: (String) -> Void)
    }

    private let viewModel = ResultPopoverViewModel()
    private var panel: ResultPopoverPanel?
    private var containerView: LookUpPopoverContainerView?
    private var anchorScreenRect: NSRect = .zero
    private var arrowEdge: LookUpPopoverContainerView.ArrowEdge = .bottom
    private var anchoredToStatusBar = false
    private weak var anchoredView: NSView?
    private var outsideClickMonitor: Any?
    private var localOutsideClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var isClosing = false
    private var isTransferringToWorkspace = false

    var isShown: Bool { panel?.isVisible == true }

    var isIdleOverlay: Bool {
        guard isShown else { return false }
        switch viewModel.mode {
        case .askInput, .error:
            return true
        case .working, .result:
            return false
        }
    }

    var activeSession: ResultSession? {
        if case .result(let session, _) = viewModel.mode { return session }
        return nil
    }

    func show(
        mode: Mode,
        anchorPoint: NSPoint,
        selectionRect: NSRect? = nil,
        anchorView: NSView? = nil,
        startEnlarged: Bool = false
    ) {
        isClosing = false
        isTransferringToWorkspace = false
        FloatingGlassTooltipController.shared.hideImmediately()
        SelectionDotController.shared.hideToolbar()
        viewModel.mode = mode
        viewModel.enlarged = startEnlarged
        viewModel.customResultHeight = nil
        viewModel.activeFollowUpMode = nil
        viewModel.askPrompt = ""
        viewModel.copiedError = false
        if case .askInput(_, let selectedText, _, _) = mode {
            viewModel.includeSelection = !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        let usingStatusBarView = anchorView != nil && anchorView?.window != nil
        self.anchoredToStatusBar = usingStatusBarView
        self.anchoredView = usingStatusBarView ? anchorView : nil
        self.anchorScreenRect = resolveAnchorScreenRect(
            anchorPoint: anchorPoint,
            selectionRect: selectionRect,
            anchorView: usingStatusBarView ? anchorView : nil)
        self.arrowEdge = usingStatusBarView ? .top : chooseArrowEdge(for: anchorScreenRect)

        let appearance = GlassSurfaceBuilder.resolvedAppearance()
        let preferSolid = SettingsStore.shared.resultPopupAppearance == "solid"

        if let panel, let containerView, panel.isVisible, containerView.isSolid == preferSolid {
            panel.appearance = appearance
            containerView.applyAppearance(appearance)
            updatePanelFrame(enlarged: startEnlarged, animated: true)
            focusForCurrentMode()
            return
        }

        if panel != nil {
            close(notifyCancel: false)
            isClosing = false
        }

        let contentSize = preferredSize(enlarged: startEnlarged)
        let layout = computePanelLayout(contentSize: contentSize)

        let p = ResultPopoverPanel(
            contentRect: layout.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        p.isFloatingPanel = true
        p.worksWhenModal = true
        p.becomesKeyOnlyIfNeeded = false
        p.appearance = appearance
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = usingStatusBarView ? .popUpMenu : .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.delegate = self
        p.onEscape = { [weak self] in self?.cancelAndClose() }

        let container = LookUpPopoverContainerView(
            frame: NSRect(origin: .zero, size: layout.frame.size),
            arrowEdge: arrowEdge,
            arrowCenterX: layout.arrowCenterX,
            preferSolid: preferSolid,
            initialAppearance: appearance)
        container.autoresizingMask = [.width, .height]

        let rootView = ResultPopoverRootView(
            viewModel: viewModel,
            onClose: { [weak self] in self?.cancelAndClose() },
            onReplace: { [weak self] session in
                self?.close(notifyCancel: false)
                session.completeReplace()
            },
            onCopy: { [weak self] session in
                self?.close(notifyCancel: false)
                session.completeCopy()
            },
            onActivateForTyping: { [weak self] in
                self?.panel?.makeKeyAndOrderFront(nil)
            },
            onTransferWorkspace: { [weak self] session, openWorkspace in
                self?.isTransferringToWorkspace = true
                self?.close(notifyCancel: false)
                openWorkspace(session)
            },
            onToggleEnlarge: { [weak self] in
                guard let self else { return }
                let nextEnlarged = !self.viewModel.enlarged
                self.viewModel.enlarged = nextEnlarged
                self.viewModel.customResultHeight = nil
                self.updatePanelFrame(enlarged: nextEnlarged, animated: true)
            },
            onSizeInvalidated: { [weak self] in
                guard let self else { return }
                self.updatePanelFrame(enlarged: self.viewModel.enlarged, animated: false)
            })
            .environmentObject(SettingsStore.shared)

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = container.contentHost.bounds
        hosting.autoresizingMask = [.width, .height]
        hosting.appearance = appearance
        container.contentHost.addSubview(hosting)

        p.contentView = container
        self.panel = p
        self.containerView = container

        p.layoutIfNeeded()
        p.displayIfNeeded()
        p.invalidateShadow()

        focusForCurrentMode()
        installMonitors()
    }

    func transition(to mode: Mode, startEnlarged: Bool? = nil) {
        FloatingGlassTooltipController.shared.hideImmediately()
        viewModel.mode = mode
        if let startEnlarged {
            viewModel.enlarged = startEnlarged
        }
        viewModel.customResultHeight = nil
        viewModel.activeFollowUpMode = nil
        let appearance = GlassSurfaceBuilder.resolvedAppearance()
        panel?.appearance = appearance
        containerView?.applyAppearance(appearance)
        updatePanelFrame(enlarged: viewModel.enlarged, animated: true)
        focusForCurrentMode()
    }

    func close(notifyCancel: Bool = false) {
        guard !isClosing else { return }
        isClosing = true
        FloatingGlassTooltipController.shared.hideImmediately()
        removeMonitors()

        if notifyCancel && !isTransferringToWorkspace {
            switch viewModel.mode {
            case .askInput(_, _, _, let onCancel):
                onCancel()
            case .working(_, _, _, let onCancel):
                onCancel()
            case .result(let session, _):
                session.completeCancel()
            case .error:
                break
            }
        }

        // Order out without close() so AppKit does not shift focus to another window.
        if let panel {
            panel.allowKey = false
            panel.delegate = nil
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panel = nil
        containerView = nil
        anchoredView = nil
        isClosing = false
    }

    func cancelAndClose() {
        close(notifyCancel: true)
    }

    private func focusForCurrentMode() {
        guard let panel else { return }
        panel.makeKeyAndOrderFront(nil)
        switch viewModel.mode {
        case .result, .error, .working:
            panel.makeFirstResponder(nil)
        case .askInput:
            break
        }
    }

    // MARK: - Sizing & Placement

    private func currentScreen() -> NSScreen? {
        if let screen = anchoredView?.window?.screen {
            return screen
        }
        let center = NSPoint(x: anchorScreenRect.midX, y: anchorScreenRect.midY)
        return NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
    }

    private func preferredSize(enlarged: Bool) -> NSSize {
        let visible = currentScreen()?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        switch viewModel.mode {
        case .askInput(_, let selectedText, _, _):
            let hasSel = !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return NSSize(width: min(444, visible.width - 36), height: hasSel ? 218 : 182)
        case .working:
            return NSSize(width: 344, height: 96)
        case .error:
            return NSSize(width: min(416, visible.width - 36), height: 158)
        case .result(let session, _):
            let width: CGFloat = enlarged
                ? min(680, visible.width - 40)
                : min(440, visible.width - 40)
            var height: CGFloat
            if session.discussion.isEmpty {
                let baseBody: CGFloat = enlarged ? 300 : Self.estimateBodyHeight(session.currentText)
                height = baseBody + 118
            } else {
                let splitBudget: CGFloat = enlarged
                    ? 460
                    : max(276, min(334, Self.estimateBodyHeight(session.currentText, compactForSplit: true) + 196))
                height = splitBudget + 116
            }
            if !session.canReplace && !(session.replaceDisabledReason ?? "").isEmpty {
                height += 36
            }
            if viewModel.activeFollowUpMode != nil {
                height += 46
            }
            if session.statusError != nil {
                height += 36
            }
            let maxH = enlarged
                ? min(720, visible.height - 64)
                : min(560, visible.height - 80)
            return NSSize(width: width, height: min(max(height, 174), maxH))
        }
    }

    static func estimateBodyHeight(_ text: String, compactForSplit: Bool = false) -> CGFloat {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { total, line in
            total + max(1, Int(ceil(Double(max(1, line.count)) / 50.0)))
        }
        let minH: CGFloat = compactForSplit ? 56 : 72
        let pad: CGFloat = compactForSplit ? 28 : 22
        return min(220, max(minH, CGFloat(lines) * 19 + pad))
    }

    private func updatePanelFrame(enlarged: Bool, animated: Bool) {
        guard let panel, let containerView, panel.isVisible else { return }
        let nextContentSize = preferredSize(enlarged: enlarged)
        let layout = computePanelLayout(contentSize: nextContentSize)
        guard abs(panel.frame.width - layout.frame.width) > 1
            || abs(panel.frame.height - layout.frame.height) > 1
            || abs(panel.frame.origin.x - layout.frame.origin.x) > 1
            || abs(panel.frame.origin.y - layout.frame.origin.y) > 1 else { return }

        containerView.updateArrow(edge: arrowEdge, centerX: layout.arrowCenterX)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(layout.frame, display: true)
            } completionHandler: {
                Task { @MainActor [weak panel] in
                    panel?.invalidateShadow()
                }
            }
        } else {
            panel.setFrame(layout.frame, display: true)
            panel.invalidateShadow()
        }
    }

    private func resolveAnchorScreenRect(
        anchorPoint: NSPoint,
        selectionRect: NSRect?,
        anchorView: NSView?
    ) -> NSRect {
        if let anchorView, let win = anchorView.window {
            let rectInWindow = anchorView.convert(anchorView.bounds, to: nil)
            return win.convertToScreen(rectInWindow)
        }

        let screen = NSScreen.screens.first { $0.frame.contains(anchorPoint) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        if let rect = selectionRect, rect.width > 1, rect.height > 1, rect.width < visible.width * 0.85 {
            let clampedX = min(max(rect.midX - 1, visible.minX + 16), visible.maxX - 18)
            let clampedY = min(max(rect.minY, visible.minY + 16), visible.maxY - 20)
            let clampedH = min(max(rect.height, 16), 44)
            return NSRect(x: clampedX, y: clampedY, width: 2, height: clampedH)
        }

        let x = min(max(anchorPoint.x - 1, visible.minX + 16), visible.maxX - 18)
        let y = min(max(anchorPoint.y - 10, visible.minY + 16), visible.maxY - 24)
        return NSRect(x: x, y: y, width: 2, height: 18)
    }

    private func chooseArrowEdge(for anchorRect: NSRect) -> LookUpPopoverContainerView.ArrowEdge {
        let center = NSPoint(x: anchorRect.midX, y: anchorRect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return .bottom }
        let roomAbove = visible.maxY - anchorRect.maxY
        let roomBelow = anchorRect.minY - visible.minY
        if roomAbove >= 240 || roomAbove >= roomBelow {
            return .bottom
        }
        return .top
    }

    private func computePanelLayout(contentSize: NSSize) -> (frame: NSRect, arrowCenterX: CGFloat) {
        let arrowH = LookUpPopoverContainerView.arrowHeight
        let totalW = contentSize.width
        let totalH = contentSize.height + arrowH
        let visible = currentScreen()?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let margin: CGFloat = 10
        let gap: CGFloat = anchoredToStatusBar ? 2 : 4

        let rawX = anchorScreenRect.midX - totalW / 2
        let x = max(visible.minX + margin, min(rawX, visible.maxX - totalW - margin))

        let rawY: CGFloat
        if arrowEdge == .bottom {
            rawY = anchorScreenRect.maxY + gap
        } else {
            rawY = anchorScreenRect.minY - totalH - gap
        }
        let maxAllowedY = anchoredToStatusBar
            ? (anchorScreenRect.minY - totalH - gap)
            : (visible.maxY - totalH - margin)
        let y = max(visible.minY + margin, min(rawY, max(visible.minY + margin, maxAllowedY)))

        let arrowCenterX = anchorScreenRect.midX - x
        return (NSRect(x: x, y: y, width: totalW, height: totalH), arrowCenterX)
    }

    // MARK: - Outside click & Keyboard monitors

    private func handleOutsideClickIfEligible() {
        guard isShown else { return }
        switch viewModel.mode {
        case .askInput:
            cancelAndClose()
        case .result(let session, _):
            if !session.pinned && SettingsStore.shared.resultPopupDismissOnOutsideClick {
                cancelAndClose()
            }
        case .error:
            if SettingsStore.shared.resultPopupDismissOnOutsideClick {
                cancelAndClose()
            }
        case .working:
            break
        }
    }

    private func installMonitors() {
        removeMonitors()

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isShown else { return }
                let loc = NSEvent.mouseLocation
                if let panel = self.panel, panel.frame.contains(loc) {
                    return
                }
                self.handleOutsideClickIfEligible()
            }
        }

        localOutsideClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self, self.isShown, let panel = self.panel else { return event }
            if event.window === panel || event.window?.parent === panel {
                return event
            }
            if let win = event.window, win.level.rawValue >= NSWindow.Level.popUpMenu.rawValue {
                return event
            }
            let loc = NSEvent.mouseLocation
            if panel.frame.contains(loc) {
                return event
            }
            Task { @MainActor [weak self] in
                self?.handleOutsideClickIfEligible()
            }
            return event
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.isShown, let panel = self.panel else { return event }
            guard event.window === panel else { return event }

            if event.keyCode == 53 { // Escape
                self.cancelAndClose()
                return nil
            }

            if event.keyCode == 36 || event.keyCode == 76 { // Return / Numpad Enter
                switch self.viewModel.mode {
                case .result(let session, _):
                    let isEditingText = (panel.firstResponder as? NSTextView)?.isEditable == true
                    let isCommandReturn = event.modifierFlags.contains(.command)
                    let isPlainReturn = !isEditingText && !event.modifierFlags.contains(.shift)
                    if isCommandReturn || isPlainReturn {
                        guard !session.isFollowUpBusy else { return nil }
                        self.close(notifyCancel: false)
                        if session.canReplace {
                            session.completeReplace()
                        } else {
                            session.completeCopy()
                        }
                        return nil
                    }
                case .error:
                    self.cancelAndClose()
                    return nil
                case .askInput, .working:
                    break
                }
            }
            return event
        }
    }

    private func removeMonitors() {
        if let m = outsideClickMonitor {
            NSEvent.removeMonitor(m)
            outsideClickMonitor = nil
        }
        if let m = localOutsideClickMonitor {
            NSEvent.removeMonitor(m)
            localOutsideClickMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
    }

    func windowWillClose(_ notification: Notification) {
        removeMonitors()
        FloatingGlassTooltipController.shared.hideImmediately()
        if !isClosing && !isTransferringToWorkspace {
            if case .result(let session, _) = viewModel.mode {
                session.completeCancel()
            }
        }
        panel = nil
        containerView = nil
        anchoredView = nil
    }
}

private final class ResultPopoverPanel: NSPanel {
    var onEscape: (() -> Void)?
    var allowKey = true

    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

private final class LookUpPopoverContainerView: NSView {
    enum ArrowEdge {
        case bottom
        case top
    }

    static let arrowHeight: CGFloat = 9
    static let arrowWidth: CGFloat = 18
    static let cornerRadius: CGFloat = 15

    let isSolid: Bool
    let contentHost: NSView

    private var arrowEdge: ArrowEdge
    private var arrowCenterX: CGFloat
    private let effectView: NSVisualEffectView?
    private let glazeView: NSView
    private let maskLayer = CAShapeLayer()
    private let rimView: NonInteractiveOverlayView
    private let rimLayer = CAShapeLayer()

    init(
        frame: NSRect,
        arrowEdge: ArrowEdge,
        arrowCenterX: CGFloat,
        preferSolid: Bool,
        initialAppearance: NSAppearance?
    ) {
        self.isSolid = preferSolid
        self.arrowEdge = arrowEdge
        self.arrowCenterX = arrowCenterX
        self.glazeView = NSView(frame: NSRect(origin: .zero, size: frame.size))
        self.contentHost = NSView(frame: .zero)
        self.rimView = NonInteractiveOverlayView(frame: NSRect(origin: .zero, size: frame.size))

        if preferSolid {
            self.effectView = nil
        } else {
            let vfx = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
            vfx.blendingMode = .behindWindow
            vfx.state = .active
            vfx.autoresizingMask = [.width, .height]
            vfx.wantsLayer = true
            self.effectView = vfx
        }

        super.init(frame: frame)
        self.appearance = initialAppearance
        wantsLayer = true

        glazeView.autoresizingMask = [.width, .height]
        glazeView.wantsLayer = true

        if let effectView {
            effectView.appearance = initialAppearance
            addSubview(effectView)
            effectView.addSubview(glazeView)
            effectView.layer?.mask = maskLayer
        } else {
            addSubview(glazeView)
            glazeView.layer?.mask = maskLayer
        }

        contentHost.appearance = initialAppearance
        addSubview(contentHost)

        rimView.autoresizingMask = [.width, .height]
        rimView.wantsLayer = true
        rimLayer.fillColor = nil
        rimLayer.lineWidth = 1.0
        rimView.layer?.addSublayer(rimLayer)
        addSubview(rimView)

        updateAppearanceChrome()
        layoutSubviewsAndShape()
    }

    required init?(coder: NSCoder) { nil }

    func applyAppearance(_ newAppearance: NSAppearance?) {
        appearance = newAppearance
        effectView?.appearance = newAppearance
        contentHost.appearance = newAppearance
        updateAppearanceChrome()
    }

    func updateArrow(edge: ArrowEdge, centerX: CGFloat) {
        arrowEdge = edge
        arrowCenterX = centerX
        layoutSubviewsAndShape()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearanceChrome()
    }

    override func layout() {
        super.layout()
        layoutSubviewsAndShape()
    }

    private func updateAppearanceChrome() {
        let resolved = appearance ?? effectiveAppearance
        let isDark = resolved.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        if let effectView {
            effectView.material = isDark ? .hudWindow : .popover
            effectView.state = .active
            effectView.blendingMode = .behindWindow
            let glaze: NSColor = isDark
                ? NSColor(white: 0.07, alpha: 0.36)
                : NSColor(white: 0.98, alpha: 0.34)
            glazeView.layer?.backgroundColor = glaze.cgColor
        } else {
            resolved.performAsCurrentDrawingAppearance {
                glazeView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            }
        }

        rimLayer.strokeColor = (isDark
            ? NSColor.white.withAlphaComponent(0.20)
            : NSColor.black.withAlphaComponent(0.13)).cgColor
    }

    private func layoutSubviewsAndShape() {
        let b = bounds
        guard b.width > 4, b.height > Self.arrowHeight + 4 else { return }

        let ah = Self.arrowHeight
        if arrowEdge == .bottom {
            contentHost.frame = NSRect(x: 0, y: ah, width: b.width, height: b.height - ah)
        } else {
            contentHost.frame = NSRect(x: 0, y: 0, width: b.width, height: b.height - ah)
        }

        let path = makePopoverPath(in: b)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = b
        maskLayer.path = path
        rimLayer.frame = b
        rimLayer.path = path
        CATransaction.commit()
    }

    private func makePopoverPath(in rect: CGRect) -> CGPath {
        let w = rect.width
        let h = rect.height
        let ah = Self.arrowHeight
        let halfW = Self.arrowWidth / 2
        let r = min(Self.cornerRadius, (h - ah) / 2, w / 2)
        let minAX = r + halfW + 4
        let maxAX = max(minAX, w - r - halfW - 4)
        let ax = min(max(arrowCenterX, minAX), maxAX)

        let p = CGMutablePath()
        if arrowEdge == .bottom {
            p.move(to: CGPoint(x: ax + halfW, y: ah))
            p.addLine(to: CGPoint(x: w - r, y: ah))
            p.addArc(center: CGPoint(x: w - r, y: ah + r), radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
            p.addLine(to: CGPoint(x: w, y: h - r))
            p.addArc(center: CGPoint(x: w - r, y: h - r), radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: false)
            p.addLine(to: CGPoint(x: r, y: h))
            p.addArc(center: CGPoint(x: r, y: h - r), radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
            p.addLine(to: CGPoint(x: 0, y: ah + r))
            p.addArc(center: CGPoint(x: r, y: ah + r), radius: r, startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
            p.addLine(to: CGPoint(x: ax - halfW, y: ah))
            p.addCurve(
                to: CGPoint(x: ax, y: 0.5),
                control1: CGPoint(x: ax - halfW * 0.45, y: ah),
                control2: CGPoint(x: ax - 2.2, y: 0.5))
            p.addCurve(
                to: CGPoint(x: ax + halfW, y: ah),
                control1: CGPoint(x: ax + 2.2, y: 0.5),
                control2: CGPoint(x: ax + halfW * 0.45, y: ah))
            p.closeSubpath()
        } else {
            let topY = h - ah
            p.move(to: CGPoint(x: ax - halfW, y: topY))
            p.addLine(to: CGPoint(x: r, y: topY))
            p.addArc(center: CGPoint(x: r, y: topY - r), radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
            p.addLine(to: CGPoint(x: 0, y: r))
            p.addArc(center: CGPoint(x: r, y: r), radius: r, startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
            p.addLine(to: CGPoint(x: w - r, y: 0))
            p.addArc(center: CGPoint(x: w - r, y: r), radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
            p.addLine(to: CGPoint(x: w, y: topY - r))
            p.addArc(center: CGPoint(x: w - r, y: topY - r), radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: false)
            p.addLine(to: CGPoint(x: ax + halfW, y: topY))
            p.addCurve(
                to: CGPoint(x: ax, y: h - 0.5),
                control1: CGPoint(x: ax + halfW * 0.45, y: topY),
                control2: CGPoint(x: ax + 2.2, y: h - 0.5))
            p.addCurve(
                to: CGPoint(x: ax - halfW, y: topY),
                control1: CGPoint(x: ax - 2.2, y: h - 0.5),
                control2: CGPoint(x: ax - halfW * 0.45, y: topY))
            p.closeSubpath()
        }
        return p
    }
}

private final class NonInteractiveOverlayView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - ViewModel

@MainActor
final class ResultPopoverViewModel: ObservableObject {
    enum FollowUpKind {
        case refine
        case discuss
    }

    @Published var mode: ResultPopoverController.Mode = .working(
        title: "Plyph", status: "Working…", providerBadge: "", onCancel: {})
    @Published var enlarged: Bool = false
    @Published var customResultHeight: CGFloat? = nil
    @Published var askPrompt: String = ""
    @Published var includeSelection: Bool = true
    @Published var activeFollowUpMode: FollowUpKind? = nil
    @Published var copiedError: Bool = false
}

// MARK: - SwiftUI Popover Content

private struct ResultPopoverRootView: View {
    @ObservedObject var viewModel: ResultPopoverViewModel
    @EnvironmentObject private var settings: SettingsStore
    let onClose: () -> Void
    let onReplace: (ResultSession) -> Void
    let onCopy: (ResultSession) -> Void
    let onActivateForTyping: () -> Void
    let onTransferWorkspace: (ResultSession, (ResultSession) -> Void) -> Void
    let onToggleEnlarge: () -> Void
    let onSizeInvalidated: () -> Void

    private var preferSolid: Bool {
        settings.resultPopupAppearance == "solid"
    }

    var body: some View {
        Group {
            switch viewModel.mode {
            case .askInput(let badge, let selectedText, let onSubmit, _):
                AskPopoverContent(
                    viewModel: viewModel,
                    providerBadge: badge,
                    selectedText: selectedText,
                    onSubmit: onSubmit,
                    onClose: onClose)
            case .working(let title, let status, let badge, let onCancel):
                WorkingPopoverContent(
                    title: title,
                    status: status,
                    providerBadge: badge,
                    onCancel: onCancel)
            case .result(let session, let onOpenWorkspace):
                ResultPopoverBodyView(
                    session: session,
                    viewModel: viewModel,
                    onClose: onClose,
                    onReplace: { onReplace(session) },
                    onCopy: { onCopy(session) },
                    onActivateForTyping: onActivateForTyping,
                    onOpenWorkspace: { onTransferWorkspace(session, onOpenWorkspace) },
                    onToggleEnlarge: onToggleEnlarge,
                    onSizeInvalidated: onSizeInvalidated)
            case .error(let message, let onOpenSettings, let onCopyError):
                ErrorPopoverContent(
                    viewModel: viewModel,
                    message: message,
                    onOpenSettings: onOpenSettings,
                    onCopyError: onCopyError,
                    onClose: onClose)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(preferSolid ? Color(nsColor: .windowBackgroundColor) : Color.clear)
        .preferredColorScheme(GlassSurfaceBuilder.resolvedColorScheme())
    }
}

// MARK: - Ask Mode

private struct AskPopoverContent: View {
    @ObservedObject var viewModel: ResultPopoverViewModel
    let providerBadge: String
    let selectedText: String
    let onSubmit: (String, Bool) async -> Void
    let onClose: () -> Void

    @State private var validationMessage: String?

    private var hasSelection: Bool {
        !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var selectionSnippet: String {
        let collapsed = selectedText
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard collapsed.count > 120 else { return collapsed }
        return String(collapsed.prefix(117)) + "…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.tint)
                Text("Ask AI")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer(minLength: 6)
                Text(providerBadge)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .plyphTooltip("Dismiss", shortcut: "Esc", edge: .top)
            }

            HStack(alignment: .bottom, spacing: 8) {
                MacTextEditor(
                    text: $viewModel.askPrompt,
                    placeholder: hasSelection
                        ? "Ask a question or request a change…"
                        : "Ask anything…",
                    fontSize: 13,
                    isEditable: true,
                    wrapLines: true,
                    focusOnAppear: true,
                    submitOnEnter: true,
                    onSubmit: submit)
                    .frame(minHeight: 54, maxHeight: 82)
                    .padding(5)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.055))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
                    }

                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 26, height: 26)
                }
                .plyphGlassButton(prominent: true)
                .clipShape(Circle())
                .disabled(viewModel.askPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .plyphTooltip("Ask AI", shortcut: "↩", edge: .top)
            }

            if hasSelection {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Include selected text", isOn: $viewModel.includeSelection)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12, weight: .medium))
                    if viewModel.includeSelection {
                        Text("“\(selectionSnippet)”")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            if let validationMessage {
                Text(validationMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
            }

            Text("Return to send · Shift+Return for new line · Esc to cancel")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    private func submit() {
        let trimmed = viewModel.askPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            validationMessage = "Enter a question or request."
            return
        }
        validationMessage = nil
        let includeSel = hasSelection && viewModel.includeSelection
        Task { await onSubmit(trimmed, includeSel) }
    }
}

// MARK: - Working Mode

private struct WorkingPopoverContent: View {
    let title: String
    let status: String
    let providerBadge: String
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                PlyphMarkView(size: 15, useAccent: true)
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if !providerBadge.isEmpty {
                    Text(providerBadge)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(status)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Cancel", action: onCancel)
                    .plyphGlassButton(prominent: false)
                    .controlSize(.small)
            }
        }
    }
}

// MARK: - Error Mode

private struct ErrorPopoverContent: View {
    @ObservedObject var viewModel: ResultPopoverViewModel
    let message: String
    let onOpenSettings: (() -> Void)?
    let onCopyError: (String) -> Void
    let onClose: () -> Void

    private var shouldOfferSettings: Bool {
        guard onOpenSettings != nil else { return false }
        let lower = message.lowercased()
        return lower.contains("api key")
            || lower.contains("api token")
            || lower.contains("provider")
            || lower.contains("settings")
            || lower.contains("chatgpt")
            || lower.contains("sign in")
            || lower.contains("account id")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.orange)
                Text("Couldn’t complete action")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .plyphTooltip("Dismiss", shortcut: "Esc", edge: .top)
            }

            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                if shouldOfferSettings, let onOpenSettings {
                    Button("Open Settings") {
                        onClose()
                        onOpenSettings()
                    }
                    .plyphGlassButton(prominent: false)
                    .controlSize(.small)
                }
                Button(viewModel.copiedError ? "Copied" : "Copy Error") {
                    onCopyError(message)
                    viewModel.copiedError = true
                }
                .plyphGlassButton(prominent: false)
                .controlSize(.small)

                Button("Close", action: onClose)
                    .plyphGlassButton(prominent: true)
                    .controlSize(.small)
            }
        }
    }
}

// MARK: - Result Mode

private struct ResultPopoverBodyView: View {
    @ObservedObject var session: ResultSession
    @ObservedObject var viewModel: ResultPopoverViewModel
    @EnvironmentObject private var settings: SettingsStore
    let onClose: () -> Void
    let onReplace: () -> Void
    let onCopy: () -> Void
    let onActivateForTyping: () -> Void
    let onOpenWorkspace: () -> Void
    let onToggleEnlarge: () -> Void
    let onSizeInvalidated: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            if session.discussion.isEmpty {
                resultBody(fixedHeight: nil)
            } else {
                splitResultAndDiscussion
            }
            if !session.canReplace, let warning = session.replaceDisabledReason, !warning.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.system(size: 12))
                    Text(warning)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            if let followUp = viewModel.activeFollowUpMode {
                followUpComposer(for: followUp)
            }
            if let err = session.statusError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                    Text(err)
                        .font(.system(size: 11.5))
                        .lineLimit(2)
                    Spacer()
                    Button {
                        session.statusError = nil
                        onSizeInvalidated()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Divider().opacity(0.55)
            footerBar
        }
        .onChange(of: session.discussion.count) { _ in onSizeInvalidated() }
        .onChange(of: viewModel.activeFollowUpMode) { _ in onSizeInvalidated() }
        .onChange(of: session.statusError) { _ in onSizeInvalidated() }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Image(systemName: session.actionIconName)
                .font(.system(size: 14, weight: .semibold))
                .imageScale(.medium)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
            Text(session.actionTitle)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)

            if session.revisions.count > 1 {
                HStack(spacing: 2) {
                    Button { session.switchRevision(by: -1) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                            .imageScale(.small)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.borderless)
                    .disabled(!session.canGoPreviousRevision)
                    .plyphTooltip("Previous revision", edge: .top)

                    Text("\(session.revisionIndex + 1)/\(session.revisions.count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)

                    Button { session.switchRevision(by: 1) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .imageScale(.small)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.borderless)
                    .disabled(!session.canGoNextRevision)
                    .plyphTooltip("Next revision", edge: .top)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }

            Spacer(minLength: 4)

            Text(session.providerBadge)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)

            if settings.resultPopupDismissOnOutsideClick {
                Button {
                    session.pinned.toggle()
                } label: {
                    Image(systemName: session.pinned ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .medium))
                        .imageScale(.medium)
                        .foregroundStyle(session.pinned ? Color.accentColor : Color.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .plyphTooltip(session.pinned ? "Unpin popup" : "Pin popup open", edge: .top)
            }

            Button(action: onOpenWorkspace) {
                Image(systemName: "macwindow.badge.plus")
                    .font(.system(size: 12.5, weight: .medium))
                    .imageScale(.medium)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .plyphTooltip("Open full workspace", edge: .top)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .imageScale(.medium)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .plyphTooltip("Dismiss", shortcut: "Esc", edge: .top)
        }
    }

    private var splitResultAndDiscussion: some View {
        GeometryReader { geo in
            let totalH = max(146, geo.size.height)
            let handleH: CGFloat = 14
            let contentBudget = max(132, totalH - handleH)
            let minResultH: CGFloat = 56
            let minDiscussH: CGFloat = 76
            let maxResultH = max(minResultH, contentBudget - minDiscussH)

            let defaultResultH = min(
                maxResultH,
                max(
                    minResultH,
                    min(
                        ResultPopoverController.estimateBodyHeight(
                            session.currentText, compactForSplit: true),
                        contentBudget * 0.48
                    )
                )
            )
            let resolvedResultH = min(
                maxResultH,
                max(minResultH, viewModel.customResultHeight ?? defaultResultH)
            )
            let resolvedDiscussH = max(minDiscussH, contentBudget - resolvedResultH)

            VStack(spacing: 0) {
                resultBody(fixedHeight: resolvedResultH)
                ResultDiscussionSplitter(
                    currentResultHeight: resolvedResultH,
                    minResultHeight: minResultH,
                    maxResultHeight: maxResultH,
                    coordinateSpaceName: "plyphResultDiscussSplit",
                    onChangeHeight: { newHeight in
                        viewModel.customResultHeight = newHeight
                    },
                    onResetHeight: {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                            viewModel.customResultHeight = nil
                        }
                    }
                )
                .frame(height: handleH)
                discussionPane(fixedHeight: resolvedDiscussH)
            }
        }
        .coordinateSpace(name: "plyphResultDiscussSplit")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func resultBody(fixedHeight: CGFloat?) -> some View {
        let maxUnboundedHeight: CGFloat = viewModel.enlarged ? 300 : 196
        Group {
            if session.showChanges, let original = session.originalText {
                ScrollView {
                    Text(DiffEngine.attributedDiff(original: original, result: session.currentText, fontSize: 13.5))
                        .lineSpacing(2.5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .modifier(OptionalSplitHeight(fixedHeight: fixedHeight, minHeight: 72, maxHeight: maxUnboundedHeight))
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            } else if session.renderMarkdownPreview {
                ScrollView {
                    Text(MarkdownParser.attributedString(from: session.currentText, fontSize: 13.5))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .modifier(OptionalSplitHeight(fixedHeight: fixedHeight, minHeight: 72, maxHeight: maxUnboundedHeight))
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            } else {
                MacTextEditor(
                    text: Binding(
                        get: { session.currentText },
                        set: { session.currentText = $0 }),
                    fontSize: 13.5,
                    isEditable: !session.isFollowUpBusy,
                    wrapLines: session.wrapText,
                    focusOnAppear: false,
                    submitOnEnter: false,
                    onSubmit: {
                        if session.canReplace {
                            onReplace()
                        }
                    })
                    .padding(4)
                    .modifier(OptionalSplitHeight(fixedHeight: fixedHeight, minHeight: 72, maxHeight: maxUnboundedHeight))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
            }
        }
    }

    private func discussionPane(fixedHeight: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(session.discussion) { turn in
                        DiscussionBubbleView(turn: turn, compact: true)
                            .id(turn.id)
                    }
                }
                .padding(8)
            }
            .frame(height: fixedHeight)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .onChange(of: session.discussion.count) { _ in
                if let last = session.discussion.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private func followUpComposer(for kind: ResultPopoverViewModel.FollowUpKind) -> some View {
        let draftBinding = Binding<String>(
            get: { kind == .discuss ? session.discussDraft : session.refineDraft },
            set: {
                if kind == .discuss { session.discussDraft = $0 }
                else { session.refineDraft = $0 }
            })
        return HStack(spacing: 6) {
            TextField(
                kind == .discuss
                    ? "Ask a follow-up question…"
                    : "Refine (e.g. shorter, more formal)…",
                text: draftBinding
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
            }
            .disabled(session.isFollowUpBusy)
            .onSubmit {
                submitFollowUp(kind)
            }

            Button {
                submitFollowUp(kind)
            } label: {
                if session.isFollowUpBusy {
                    ProgressView().controlSize(.small).frame(width: 20, height: 20)
                } else {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11.5, weight: .bold))
                        .frame(width: 20, height: 20)
                }
            }
            .plyphGlassButton(prominent: true)
            .clipShape(Circle())
            .disabled(
                session.isFollowUpBusy
                    || draftBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func submitFollowUp(_ kind: ResultPopoverViewModel.FollowUpKind) {
        Task {
            switch kind {
            case .refine:
                await session.submitRefine(session.refineDraft)
            case .discuss:
                await session.submitDiscuss(session.discussDraft)
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 4) {
            PlyphGlassGroup(spacing: 3) {
                HStack(spacing: 2) {
                    if session.canReplace {
                        popoverIconButton(systemName: "doc.on.doc", active: false, help: "Copy to clipboard") {
                            onCopy()
                        }
                    }

                    if session.hasMarkdownFormatting || session.renderMarkdownPreview {
                        popoverIconButton(
                            systemName: session.renderMarkdownPreview ? "pencil" : "doc.richtext",
                            active: session.renderMarkdownPreview,
                            help: session.renderMarkdownPreview ? "Edit raw text" : "Preview formatted Markdown"
                        ) {
                            session.setMarkdownPreview(!session.renderMarkdownPreview)
                        }
                        .disabled(session.isFollowUpBusy)
                    }

                    popoverIconButton(
                        systemName: "text.badge.minus",
                        active: false,
                        help: "Remove Markdown formatting"
                    ) {
                        session.removeMarkdownInCurrentText()
                    }
                    .disabled(session.isFollowUpBusy)

                    if session.onRefine != nil {
                        popoverIconButton(
                            systemName: "wand.and.stars",
                            active: viewModel.activeFollowUpMode == .refine,
                            help: "Refine result"
                        ) {
                            let next: ResultPopoverViewModel.FollowUpKind? =
                                (viewModel.activeFollowUpMode == .refine) ? nil : .refine
                            viewModel.activeFollowUpMode = next
                            if next != nil { onActivateForTyping() }
                        }
                        .disabled(session.isFollowUpBusy)
                    }

                    if session.originalText != nil {
                        popoverIconButton(
                            systemName: "plus.forwardslash.minus",
                            active: session.showChanges,
                            help: "Show inline changes"
                        ) {
                            session.showChanges.toggle()
                        }
                        .disabled(!session.hasOriginalDiff || session.isFollowUpBusy)
                    }

                    if session.onDiscuss != nil {
                        popoverIconButton(
                            systemName: "bubble.left.and.bubble.right",
                            active: viewModel.activeFollowUpMode == .discuss,
                            help: "Discuss result"
                        ) {
                            let next: ResultPopoverViewModel.FollowUpKind? =
                                (viewModel.activeFollowUpMode == .discuss) ? nil : .discuss
                            viewModel.activeFollowUpMode = next
                            if next != nil { onActivateForTyping() }
                        }
                        .disabled(session.isFollowUpBusy)
                    }

                    popoverIconButton(
                        systemName: viewModel.enlarged
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right",
                        active: false,
                        help: viewModel.enlarged ? "Compact popup" : "Enlarge popup",
                        action: onToggleEnlarge
                    )
                }
            }

            Spacer(minLength: 6)

            if session.canReplace {
                Button(action: onReplace) {
                    Text("Replace")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 6)
                }
                .plyphGlassButton(prominent: true)
                .controlSize(.regular)
                .fixedSize()
                .disabled(session.isFollowUpBusy)
                .plyphTooltip("Replace selection", shortcut: "↩", edge: .bottom)
            } else {
                Button(action: onCopy) {
                    Text("Copy")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 8)
                }
                .plyphGlassButton(prominent: true)
                .controlSize(.regular)
                .fixedSize()
                .disabled(session.isFollowUpBusy)
                .plyphTooltip("Copy result", shortcut: "↩", edge: .bottom)
            }
        }
    }

    private func popoverIconButton(
        systemName: String,
        active: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .medium))
                .imageScale(.medium)
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(0.16) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .plyphTooltip(help, edge: .bottom)
    }
}

private struct OptionalSplitHeight: ViewModifier {
    let fixedHeight: CGFloat?
    let minHeight: CGFloat
    let maxHeight: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if let fixedHeight {
            content.frame(height: fixedHeight)
        } else {
            content.frame(minHeight: minHeight, maxHeight: maxHeight)
        }
    }
}

private struct ResultDiscussionSplitter: View {
    let currentResultHeight: CGFloat
    let minResultHeight: CGFloat
    let maxResultHeight: CGFloat
    let coordinateSpaceName: String
    let onChangeHeight: (CGFloat) -> Void
    let onResetHeight: () -> Void

    @State private var isHovered = false
    @State private var dragStartHeight: CGFloat? = nil

    private var isDragging: Bool { dragStartHeight != nil }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.primary.opacity(isDragging ? 0.16 : (isHovered ? 0.11 : 0.06)))
                .frame(height: 0.75)

            Capsule(style: .continuous)
                .fill(Color.primary.opacity(isDragging ? 0.52 : (isHovered ? 0.36 : 0.22)))
                .frame(width: isDragging ? 44 : (isHovered ? 38 : 34), height: 3.5)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .animation(.easeOut(duration: 0.14), value: isDragging)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .background(ResizeCursorOverlay())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(count: 2) {
            onResetHeight()
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(coordinateSpaceName))
                .onChanged { value in
                    if dragStartHeight == nil {
                        dragStartHeight = currentResultHeight
                        FloatingGlassTooltipController.shared.hideImmediately()
                    }
                    let base = dragStartHeight ?? currentResultHeight
                    let clamped = min(max(base + value.translation.height, minResultHeight), maxResultHeight)
                    onChangeHeight(clamped)
                }
                .onEnded { _ in
                    dragStartHeight = nil
                }
        )
    }
}

private struct ResizeCursorOverlay: NSViewRepresentable {
    func makeNSView(context: Context) -> ResizeCursorNSView { ResizeCursorNSView() }
    func updateNSView(_ nsView: ResizeCursorNSView, context: Context) {}
}

private final class ResizeCursorNSView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .resizeUpDown)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.cursorUpdate, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.resizeUpDown.set()
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.resizeUpDown.set()
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }
}

struct DiscussionBubbleView: View {
    let turn: DiscussionTurn
    let compact: Bool
    @State private var copied = false

    private var isUser: Bool { turn.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: compact ? 36 : 72) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(isUser ? "You" : "AI")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if !isUser {
                        Spacer(minLength: 8)
                        Button {
                            ClipboardStore.write(turn.content)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                copied = false
                            }
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .plyphTooltip(copied ? "Copied" : "Copy reply", edge: .top)
                    }
                }
                Text(MarkdownParser.attributedString(from: turn.content, fontSize: compact ? 12.5 : 13.5))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 6 : 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isUser ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.065))
            )
            if !isUser { Spacer(minLength: compact ? 24 : 56) }
        }
    }
}
