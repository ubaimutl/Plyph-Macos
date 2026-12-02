import AppKit
import QuartzCore
import SwiftUI

enum GlassSurfaceBuilder {
    struct Surface {
        let container: NSView
        let contentHost: NSView
        let isSolid: Bool
        private let updateRadius: (CGFloat) -> Void
        private let updateAppearance: (NSAppearance?) -> Void

        init(
            container: NSView,
            contentHost: NSView,
            isSolid: Bool,
            updateRadius: @escaping (CGFloat) -> Void,
            updateAppearance: @escaping (NSAppearance?) -> Void
        ) {
            self.container = container
            self.contentHost = contentHost
            self.isSolid = isSolid
            self.updateRadius = updateRadius
            self.updateAppearance = updateAppearance
        }

        func setCornerRadius(_ radius: CGFloat) {
            updateRadius(radius)
        }

        func applyAppearance(_ appearance: NSAppearance?) {
            updateAppearance(appearance)
        }
    }

    @MainActor
    static func resolvedAppearance() -> NSAppearance? {
        switch SettingsStore.shared.appTheme {
        case "dark":
            return NSAppearance(named: .darkAqua)
        case "light":
            return NSAppearance(named: .aqua)
        default:
            let isDarkSystem = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
            return NSAppearance(named: isDarkSystem ? .darkAqua : .aqua)
        }
    }

    @MainActor
    static func resolvedColorScheme() -> ColorScheme? {
        switch SettingsStore.shared.appTheme {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    @MainActor
    static func applyAppearance(to window: NSWindow) {
        window.appearance = resolvedAppearance()
    }

    @MainActor
    static func applyAppearance(to popover: NSPopover) {
        popover.appearance = resolvedAppearance()
    }

    @MainActor
    static func makeFloatingSurface(
        frame: NSRect,
        cornerRadius: CGFloat,
        preferSolid: Bool = false,
        tintColor: NSColor? = nil
    ) -> Surface {
        let appearance = resolvedAppearance()

        if preferSolid {
            let host = SolidSurfaceView(frame: frame, cornerRadius: cornerRadius)
            host.autoresizingMask = [.width, .height]
            host.appearance = appearance
            return Surface(
                container: host,
                contentHost: host,
                isSolid: true,
                updateRadius: { host.updateCornerRadius($0) },
                updateAppearance: { newAppearance in
                    host.appearance = newAppearance
                    host.needsDisplay = true
                })
        }

        let effect = VibrancySurfaceView(
            frame: frame,
            cornerRadius: cornerRadius,
            customTint: tintColor,
            initialAppearance: appearance)
        effect.autoresizingMask = [.width, .height]
        return Surface(
            container: effect,
            contentHost: effect.contentHost,
            isSolid: false,
            updateRadius: { effect.updateCornerRadius($0) },
            updateAppearance: { effect.applyAppearance($0) })
    }
}

final class DynamicSeparatorView: NSView {
    private let strength: CGFloat

    init(strength: CGFloat = 1.0) {
        self.strength = strength
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color: NSColor = isDark
            ? NSColor.white.withAlphaComponent(0.15 * strength)
            : NSColor.black.withAlphaComponent(0.11 * strength)
        layer?.backgroundColor = color.cgColor
    }
}

private final class PassiveOverlayView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class SolidSurfaceView: NSView {
    private var radius: CGFloat

    init(frame: NSRect, cornerRadius: CGFloat) {
        self.radius = cornerRadius
        super.init(frame: frame)
        wantsLayer = true
        updateLayer()
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    func updateCornerRadius(_ newRadius: CGFloat) {
        radius = newRadius
        layer?.cornerRadius = newRadius
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75
        layer?.borderColor = (isDark
            ? NSColor.white.withAlphaComponent(0.16)
            : NSColor.black.withAlphaComponent(0.11)).cgColor
    }
}

private final class VibrancySurfaceView: NSVisualEffectView {
    let contentHost: NSView
    private let tintView: PassiveOverlayView
    private let rimView: PassiveOverlayView
    private let customTint: NSColor?
    private var radius: CGFloat

    init(
        frame: NSRect,
        cornerRadius: CGFloat,
        customTint: NSColor? = nil,
        initialAppearance: NSAppearance? = nil
    ) {
        self.radius = cornerRadius
        self.customTint = customTint
        self.tintView = PassiveOverlayView(frame: NSRect(origin: .zero, size: frame.size))
        self.contentHost = NSView(frame: NSRect(origin: .zero, size: frame.size))
        self.rimView = PassiveOverlayView(frame: NSRect(origin: .zero, size: frame.size))
        super.init(frame: frame)

        self.appearance = initialAppearance
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true

        tintView.autoresizingMask = [.width, .height]
        tintView.wantsLayer = true
        addSubview(tintView)

        contentHost.autoresizingMask = [.width, .height]
        contentHost.appearance = initialAppearance
        addSubview(contentHost)

        rimView.autoresizingMask = [.width, .height]
        rimView.wantsLayer = true
        addSubview(rimView)

        updateChrome()
    }

    required init?(coder: NSCoder) { nil }

    func updateCornerRadius(_ newRadius: CGFloat) {
        radius = newRadius
        layer?.cornerRadius = newRadius
        rimView.layer?.cornerRadius = newRadius
    }

    func applyAppearance(_ newAppearance: NSAppearance?) {
        appearance = newAppearance
        contentHost.appearance = newAppearance
        updateChrome()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateChrome()
    }

    private func updateChrome() {
        let resolved = appearance ?? effectiveAppearance
        let isDark = resolved.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        material = isDark ? .hudWindow : .popover
        state = .active
        blendingMode = .behindWindow

        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        let glaze: NSColor
        if let customTint {
            glaze = customTint
        } else if isDark {
            glaze = NSColor(white: 0.07, alpha: 0.38)
        } else {
            glaze = NSColor(white: 0.98, alpha: 0.34)
        }
        tintView.layer?.backgroundColor = glaze.cgColor

        rimView.layer?.cornerRadius = radius
        rimView.layer?.cornerCurve = .continuous
        rimView.layer?.masksToBounds = true
        rimView.layer?.borderWidth = 0.75
        rimView.layer?.borderColor = (isDark
            ? NSColor.white.withAlphaComponent(0.20)
            : NSColor.black.withAlphaComponent(0.12)).cgColor
    }
}

// MARK: - SwiftUI Helpers

extension View {
    @ViewBuilder
    func plyphGlassControl<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = {
                var g: Glass = .regular
                if let tint { g = g.tint(tint) }
                if interactive { g = g.interactive() }
                return g
            }()
            self.glassEffect(base, in: shape)
        } else {
            self
                .background {
                    if let tint {
                        shape.fill(tint.opacity(0.18))
                            .background(.thinMaterial, in: shape)
                    } else {
                        shape.fill(.thinMaterial)
                    }
                }
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
                }
        }
    }

    @ViewBuilder
    func plyphGlassCapsule(tint: Color? = nil, interactive: Bool = true) -> some View {
        self.plyphGlassControl(in: Capsule(), tint: tint, interactive: interactive)
    }

    @ViewBuilder
    func plyphGlassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}

struct PlyphGlassGroup<Content: View>: View {
    let spacing: CGFloat
    let content: Content

    init(spacing: CGFloat = 6, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

struct PlyphIconBadge: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(color.gradient)
            Image(systemName: systemName)
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: color.opacity(0.25), radius: 2, y: 1)
    }
}

struct PlyphMarkView: View {
    var size: CGFloat = 15
    var useAccent: Bool = false

    var body: some View {
        Group {
            if let nsImage = NSImage(named: "SelectionDotIcon") ?? NSImage(named: "MenuBarIcon") {
                Image(nsImage: nsImage)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "sparkles")
                    .resizable()
                    .scaledToFit()
            }
        }
        .foregroundStyle(useAccent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
        .frame(width: size, height: size)
    }
}

// MARK: - Floating Tooltips

enum GlassTooltipEdge {
    case top
    case bottom
    case leading
    case trailing
}

@MainActor
final class FloatingGlassTooltipController {
    static let shared = FloatingGlassTooltipController()

    private var panel: NSPanel?
    private var glassSurface: GlassSurfaceBuilder.Surface?
    private var contentContainer: TooltipContentView?
    private var showTask: Task<Void, Never>?
    private var currentOwnerID: ObjectIdentifier?
    private var lastHiddenAt: Date = .distantPast
    private var localDismissMonitor: Any?
    private var globalDismissMonitor: Any?

    private init() {}

    var isVisible: Bool { panel?.isVisible == true }

    func scheduleShow(
        text: String,
        shortcut: String? = nil,
        anchorRect: NSRect,
        preferredEdge: GlassTooltipEdge = .bottom,
        ownerID: ObjectIdentifier,
        delay: TimeInterval = 0.26
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hide(for: ownerID)
            return
        }

        let cleanShortcut = shortcut?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveShortcut = (cleanShortcut?.isEmpty == false) ? cleanShortcut : nil

        showTask?.cancel()
        currentOwnerID = ownerID
        installDismissMonitorsIfNeeded()

        let recentlyActive = isVisible || Date().timeIntervalSince(lastHiddenAt) < 0.30
        let effectiveDelay = recentlyActive ? 0.04 : max(0, delay)

        showTask = Task { @MainActor [weak self] in
            if effectiveDelay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(effectiveDelay * 1_000_000_000))
            }
            guard let self, !Task.isCancelled, self.currentOwnerID == ownerID else { return }
            self.present(
                text: trimmed,
                shortcut: effectiveShortcut,
                anchorRect: anchorRect,
                preferredEdge: preferredEdge)
        }
    }

    func updateIfVisible(
        text: String,
        shortcut: String? = nil,
        anchorRect: NSRect,
        preferredEdge: GlassTooltipEdge = .bottom,
        ownerID: ObjectIdentifier
    ) {
        guard currentOwnerID == ownerID, isVisible else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hide(for: ownerID)
            return
        }
        let cleanShortcut = shortcut?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveShortcut = (cleanShortcut?.isEmpty == false) ? cleanShortcut : nil
        present(
            text: trimmed,
            shortcut: effectiveShortcut,
            anchorRect: anchorRect,
            preferredEdge: preferredEdge)
    }

    func hide(for ownerID: ObjectIdentifier) {
        guard currentOwnerID == ownerID else { return }
        showTask?.cancel()
        showTask = nil
        currentOwnerID = nil
        removeDismissMonitors()
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            lastHiddenAt = Date()
        }
    }

    func hideImmediately() {
        showTask?.cancel()
        showTask = nil
        currentOwnerID = nil
        lastHiddenAt = .distantPast
        removeDismissMonitors()
        panel?.orderOut(nil)
    }

    private func present(
        text: String,
        shortcut: String?,
        anchorRect: NSRect,
        preferredEdge: GlassTooltipEdge
    ) {
        let appearance = GlassSurfaceBuilder.resolvedAppearance()
        let preferSolid = SettingsStore.shared.resultPopupAppearance == "solid"

        ensurePanel(appearance: appearance, preferSolid: preferSolid)
        guard let panel, let contentContainer else { return }

        panel.appearance = appearance
        glassSurface?.applyAppearance(appearance)
        contentContainer.appearance = appearance
        let size = contentContainer.configure(text: text, shortcut: shortcut)
        let frame = computeFrame(size: size, anchorRect: anchorRect, preferredEdge: preferredEdge)

        glassSurface?.setCornerRadius(size.height / 2)
        let wasVisible = panel.isVisible
        panel.setFrame(frame, display: true)
        panel.layoutIfNeeded()
        panel.displayIfNeeded()
        panel.invalidateShadow()

        if !wasVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    private func ensurePanel(appearance: NSAppearance?, preferSolid: Bool) {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 120, height: 24),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false)
            p.isFloatingPanel = true
            p.ignoresMouseEvents = true
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 2)
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.appearance = appearance
            panel = p
        }

        guard let panel else { return }
        if glassSurface == nil || glassSurface?.isSolid != preferSolid {
            let surface = GlassSurfaceBuilder.makeFloatingSurface(
                frame: NSRect(origin: .zero, size: panel.frame.size),
                cornerRadius: 12,
                preferSolid: preferSolid)
            panel.contentView = surface.container
            glassSurface = surface

            let content = TooltipContentView(frame: surface.contentHost.bounds)
            content.autoresizingMask = [.width, .height]
            surface.contentHost.addSubview(content)
            contentContainer = content
        }
    }

    private func computeFrame(
        size: NSSize,
        anchorRect: NSRect,
        preferredEdge: GlassTooltipEdge
    ) -> NSRect {
        let center = NSPoint(x: anchorRect.midX, y: anchorRect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        let visible = (screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800))
            .insetBy(dx: 8, dy: 8)
        let gap: CGFloat = 7

        func origin(for edge: GlassTooltipEdge) -> NSPoint {
            switch edge {
            case .top:
                return NSPoint(x: anchorRect.midX - size.width / 2, y: anchorRect.maxY + gap)
            case .bottom:
                return NSPoint(x: anchorRect.midX - size.width / 2, y: anchorRect.minY - gap - size.height)
            case .trailing:
                return NSPoint(x: anchorRect.maxX + gap, y: anchorRect.midY - size.height / 2)
            case .leading:
                return NSPoint(x: anchorRect.minX - gap - size.width, y: anchorRect.midY - size.height / 2)
            }
        }

        var chosenOrigin = origin(for: preferredEdge)
        switch preferredEdge {
        case .top:
            if chosenOrigin.y + size.height > visible.maxY {
                let flipped = origin(for: .bottom)
                if flipped.y >= visible.minY { chosenOrigin = flipped }
            }
        case .bottom:
            if chosenOrigin.y < visible.minY {
                let flipped = origin(for: .top)
                if flipped.y + size.height <= visible.maxY { chosenOrigin = flipped }
            }
        case .trailing:
            if chosenOrigin.x + size.width > visible.maxX {
                let flipped = origin(for: .leading)
                if flipped.x >= visible.minX { chosenOrigin = flipped }
            }
        case .leading:
            if chosenOrigin.x < visible.minX {
                let flipped = origin(for: .trailing)
                if flipped.x + size.width <= visible.maxX { chosenOrigin = flipped }
            }
        }

        let clampedX = max(visible.minX, min(chosenOrigin.x, visible.maxX - size.width))
        let clampedY = max(visible.minY, min(chosenOrigin.y, visible.maxY - size.height))
        return NSRect(origin: NSPoint(x: round(clampedX), y: round(clampedY)), size: size)
    }

    private func installDismissMonitorsIfNeeded() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if localDismissMonitor == nil {
            localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.hideImmediately()
                }
                return event
            }
        }
        if globalDismissMonitor == nil {
            globalDismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.hideImmediately()
                }
            }
        }
    }

    private func removeDismissMonitors() {
        if let m = localDismissMonitor {
            NSEvent.removeMonitor(m)
            localDismissMonitor = nil
        }
        if let m = globalDismissMonitor {
            NSEvent.removeMonitor(m)
            globalDismissMonitor = nil
        }
    }
}

private final class TooltipContentView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let shortcutBadge = NSView()
    private let shortcutLabel = NSTextField(labelWithString: "")

    override var allowsVibrancy: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.maximumNumberOfLines = 1
        titleLabel.drawsBackground = false
        titleLabel.isBordered = false
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        addSubview(titleLabel)

        shortcutBadge.wantsLayer = true
        shortcutBadge.layer?.cornerRadius = 5
        shortcutBadge.layer?.cornerCurve = .continuous
        addSubview(shortcutBadge)

        shortcutLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        shortcutLabel.textColor = .secondaryLabelColor
        shortcutLabel.usesSingleLineMode = true
        shortcutLabel.maximumNumberOfLines = 1
        shortcutLabel.drawsBackground = false
        shortcutLabel.isBordered = false
        shortcutLabel.isEditable = false
        shortcutLabel.isSelectable = false
        shortcutBadge.addSubview(shortcutLabel)
    }

    required init?(coder: NSCoder) { nil }

    func configure(text: String, shortcut: String?) -> NSSize {
        titleLabel.stringValue = text

        let rawTitleSize = titleLabel.fittingSize
        let maxTitleW: CGFloat = 260
        let titleW = min(maxTitleW, ceil(rawTitleSize.width))
        let titleH = ceil(rawTitleSize.height)

        let padLeading: CGFloat = 10
        let padTrailing: CGFloat = (shortcut != nil) ? 7 : 10
        let height: CGFloat = max(25, titleH + 10)

        var totalW = padLeading + titleW + padTrailing

        if let shortcut, !shortcut.isEmpty {
            shortcutLabel.stringValue = shortcut
            let keySize = shortcutLabel.fittingSize
            let labelW = ceil(keySize.width)
            let labelH = ceil(keySize.height)
            let badgeW = max(18, labelW + 9)
            let badgeH: CGFloat = max(16, labelH + 2)
            let gap: CGFloat = 6

            totalW = padLeading + titleW + gap + badgeW + padTrailing

            titleLabel.frame = NSRect(
                x: padLeading,
                y: round((height - titleH) / 2),
                width: titleW,
                height: titleH)

            shortcutBadge.isHidden = false
            shortcutBadge.frame = NSRect(
                x: padLeading + titleW + gap,
                y: round((height - badgeH) / 2),
                width: badgeW,
                height: badgeH)
            shortcutLabel.frame = NSRect(
                x: round((badgeW - labelW) / 2),
                y: round((badgeH - labelH) / 2),
                width: labelW,
                height: labelH)

            updateBadgeColors()
        } else {
            shortcutBadge.isHidden = true
            titleLabel.frame = NSRect(
                x: padLeading,
                y: round((height - titleH) / 2),
                width: titleW,
                height: titleH)
        }

        return NSSize(width: ceil(totalW), height: height)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBadgeColors()
    }

    private func updateBadgeColors() {
        let resolved = appearance ?? effectiveAppearance
        let isDark = resolved.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        shortcutBadge.layer?.backgroundColor = (isDark
            ? NSColor.white.withAlphaComponent(0.11)
            : NSColor.black.withAlphaComponent(0.075)).cgColor
        shortcutBadge.layer?.borderWidth = 0.5
        shortcutBadge.layer?.borderColor = (isDark
            ? NSColor.white.withAlphaComponent(0.14)
            : NSColor.black.withAlphaComponent(0.09)).cgColor
    }
}

private struct GlassTooltipTrackerView: NSViewRepresentable {
    let text: String
    let shortcut: String?
    let edge: GlassTooltipEdge

    func makeNSView(context: Context) -> GlassTooltipHoverNSView {
        let view = GlassTooltipHoverNSView()
        view.tooltipText = text
        view.tooltipShortcut = shortcut
        view.tooltipEdge = edge
        return view
    }

    func updateNSView(_ nsView: GlassTooltipHoverNSView, context: Context) {
        let changed = nsView.tooltipText != text
            || nsView.tooltipShortcut != shortcut
            || nsView.tooltipEdge != edge
        nsView.tooltipText = text
        nsView.tooltipShortcut = shortcut
        nsView.tooltipEdge = edge
        if changed {
            nsView.refreshLiveTooltipIfHovered()
        }
    }
}

private final class GlassTooltipHoverNSView: NSView {
    var tooltipText: String = ""
    var tooltipShortcut: String?
    var tooltipEdge: GlassTooltipEdge = .bottom
    private var isHovered = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        guard !tooltipText.isEmpty, let rect = screenAnchorRect() else { return }
        FloatingGlassTooltipController.shared.scheduleShow(
            text: tooltipText,
            shortcut: tooltipShortcut,
            anchorRect: rect,
            preferredEdge: tooltipEdge,
            ownerID: ObjectIdentifier(self))
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        FloatingGlassTooltipController.shared.hide(for: ObjectIdentifier(self))
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            isHovered = false
            FloatingGlassTooltipController.shared.hide(for: ObjectIdentifier(self))
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func refreshLiveTooltipIfHovered() {
        guard isHovered, let rect = screenAnchorRect() else { return }
        FloatingGlassTooltipController.shared.updateIfVisible(
            text: tooltipText,
            shortcut: tooltipShortcut,
            anchorRect: rect,
            preferredEdge: tooltipEdge,
            ownerID: ObjectIdentifier(self))
    }

    private func screenAnchorRect() -> NSRect? {
        guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor, bounds.width > 1, bounds.height > 1 else {
            return nil
        }
        let inWindow = convert(bounds, to: nil)
        return window.convertToScreen(inWindow)
    }
}

extension View {
    func plyphTooltip(
        _ text: String,
        shortcut: String? = nil,
        edge: GlassTooltipEdge = .bottom
    ) -> some View {
        background(
            GlassTooltipTrackerView(text: text, shortcut: shortcut, edge: edge)
        )
    }
}
