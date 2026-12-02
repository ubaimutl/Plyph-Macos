import AppKit

@MainActor
protocol ActionFeedbackSurface: AnyObject {
    var canPresentFeedback: Bool { get }
    func presentFeedback(
        _ message: String,
        isError: Bool,
        isWorking: Bool,
        duration: TimeInterval)
    func dismissFeedback()
}

@MainActor
final class FeedbackHUD: NSObject {
    static let shared = FeedbackHUD()

    private var panel: NSPanel?
    private var glassSurface: GlassSurfaceBuilder.Surface?
    private var label: NSTextField?
    private var iconView: NSImageView?
    private var spinner: NSProgressIndicator?
    private var hideTask: Task<Void, Never>?
    private var fixedAnchor: NSPoint?
    private weak var anchoredSurface: ActionFeedbackSurface?

    private override init() {
        super.init()
    }

    var hasAnchoredSurface: Bool {
        anchoredSurface?.canPresentFeedback == true
    }

    func attach(to surface: ActionFeedbackSurface) {
        anchoredSurface = surface
        dismissPanel()
    }

    func show(_ message: String, isError: Bool, duration: TimeInterval) {
        let settings = SettingsStore.shared
        guard settings.pointerFeedback || isError else { return }
        let isWorking = duration == 0 && !isError
        if let anchoredSurface, anchoredSurface.canPresentFeedback {
            dismissPanel()
            anchoredSurface.presentFeedback(
                message,
                isError: isError,
                isWorking: isWorking,
                duration: duration)
            return
        }
        anchoredSurface = nil
        present(message: message, isError: isError, isWorking: isWorking, duration: duration)
    }

    func dismiss() {
        anchoredSurface?.dismissFeedback()
        anchoredSurface = nil
        dismissPanel()
    }

    private func dismissPanel() {
        hideTask?.cancel()
        hideTask = nil
        panel?.orderOut(nil)
        fixedAnchor = nil
    }

    private func present(message: String, isError: Bool, isWorking: Bool, duration: TimeInterval) {
        hideTask?.cancel()
        hideTask = nil

        if panel == nil {
            createPanel()
        }
        guard let panel, let label, let iconView, let spinner else { return }

        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
        ]
        let attributed = NSAttributedString(string: message, attributes: attributes)
        let maxTextWidth: CGFloat = 310
        let fitting = attributed.boundingRect(
            with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])

        let horizontalPadding: CGFloat = 16
        let iconWidth: CGFloat = 16
        let gap: CGFloat = 8
        let contentWidth = min(maxTextWidth, ceil(fitting.width))
        let width = max(124, contentWidth + horizontalPadding * 2 + iconWidth + gap)
        let height = max(36, ceil(fitting.height) + 18)
        let size = NSSize(width: width, height: height)

        panel.setFrame(NSRect(origin: panel.frame.origin, size: size), display: false)
        glassSurface?.setCornerRadius(height / 2)

        label.attributedStringValue = attributed

        if isWorking {
            iconView.isHidden = true
            spinner.isHidden = false
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            iconView.isHidden = false
            if isError {
                iconView.image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: "Error")
                iconView.contentTintColor = .systemRed
            } else {
                iconView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Done")
                iconView.contentTintColor = .systemGreen
            }
        }

        if panel.isVisible == false || fixedAnchor == nil {
            fixedAnchor = NSEvent.mouseLocation
        }
        position()

        let appearance = GlassSurfaceBuilder.resolvedAppearance()
        panel.appearance = appearance
        glassSurface?.applyAppearance(appearance)
        panel.alphaValue = 1
        panel.layoutIfNeeded()
        panel.displayIfNeeded()
        panel.orderFrontRegardless()

        if duration > 0 {
            hideTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
                guard let self, !Task.isCancelled, let panel = self.panel else { return }

                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.15
                    panel.animator().alphaValue = 0
                }
                try? await Task.sleep(nanoseconds: 170_000_000)
                guard !Task.isCancelled else { return }
                panel.orderOut(nil)
                self.fixedAnchor = nil
                self.hideTask = nil
            }
        }
    }

    private func createPanel() {
        let initialSize = NSSize(width: 180, height: 36)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true

        let surface = GlassSurfaceBuilder.makeFloatingSurface(
            frame: NSRect(origin: .zero, size: initialSize),
            cornerRadius: initialSize.height / 2,
            preferSolid: false)

        let spin = NSProgressIndicator()
        spin.style = .spinning
        spin.controlSize = .small
        spin.isDisplayedWhenStopped = false
        spin.isHidden = true
        spin.translatesAutoresizingMaskIntoConstraints = false
        spin.widthAnchor.constraint(equalToConstant: 15).isActive = true
        spin.heightAnchor.constraint(equalToConstant: 15).isActive = true

        let icon = NSImageView(frame: .zero)
        icon.imageScaling = .scaleNone
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold, scale: .medium)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 18).isActive = true

        let label = NSTextField(labelWithString: "")
        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.isBordered = false
        label.alignment = .center
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [spin, icon, label])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        surface.contentHost.addSubview(stack)
        panel.contentView = surface.container

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: surface.contentHost.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: surface.contentHost.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: surface.contentHost.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: surface.contentHost.trailingAnchor, constant: -14),
        ])

        self.panel = panel
        self.glassSurface = surface
        self.spinner = spin
        self.iconView = icon
        self.label = label
    }

    private func position() {
        guard let panel else { return }
        let anchor = fixedAnchor ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let w = panel.frame.width
        let h = panel.frame.height
        let margin: CGFloat = 20

        let placement = SettingsStore.shared.feedbackPosition
        let origin: NSPoint
        switch placement {
        case "top-left":
            origin = NSPoint(x: visible.minX + margin, y: visible.maxY - h - margin)
        case "top-center":
            origin = NSPoint(x: visible.midX - w / 2, y: visible.maxY - h - margin)
        case "top-right":
            origin = NSPoint(x: visible.maxX - w - margin, y: visible.maxY - h - margin)
        case "center-left":
            origin = NSPoint(x: visible.minX + margin, y: visible.midY - h / 2)
        case "center":
            origin = NSPoint(x: visible.midX - w / 2, y: visible.midY - h / 2)
        case "center-right":
            origin = NSPoint(x: visible.maxX - w - margin, y: visible.midY - h / 2)
        case "bottom-left":
            origin = NSPoint(x: visible.minX + margin, y: visible.minY + margin)
        case "bottom-center":
            origin = NSPoint(x: visible.midX - w / 2, y: visible.minY + margin)
        case "bottom-right":
            origin = NSPoint(x: visible.maxX - w - margin, y: visible.minY + margin)
        default: // "near-pointer"
            let x = min(max(anchor.x + 18, visible.minX + 8), visible.maxX - w - 8)
            let y = min(max(anchor.y - h - 18, visible.minY + 8), visible.maxY - h - 8)
            origin = NSPoint(x: x, y: y)
        }

        panel.setFrameOrigin(origin)
    }
}
