import AppKit
import QuartzCore

@MainActor
final class SelectionToolbarController {
    private var panel: NSPanel?
    private var glassSurface: GlassSurfaceBuilder.Surface?
    private var outerStack: NSStackView?
    private var stripStack: NSStackView?
    private var actionStack: NSStackView?
    private var logoView: SelectionToolbarLogo?
    private var leadingDivider: NSView?
    private var extendedDivider: NSView?
    private var extendedContainer: NSView?
    private var extendedScroll: NSScrollView?
    private var extendedListStack: NSStackView?
    private var extendedProviderLabel: NSTextField?

    private var anchor = NSPoint.zero
    private var selectionRect: NSRect?
    private var targetScreen: NSScreen?
    private var descriptors: [ActionDescriptor] = []
    private var allDescriptors: [ActionDescriptor] = []
    private var actionViews: [ActionReference: SelectionToolbarAction] = [:]
    private var moreActionView: SelectionToolbarAction?
    private var activeAction: ActionReference?
    private var feedbackTask: Task<Void, Never>?
    private var onAction: ((ActionReference) -> Void)?

    private var collapsedOrigin = NSPoint.zero
    private(set) var isExpanded = false
    private(set) var isExtendedMenuOpen = false
    private var extendedMenuBeforeStrip = false

    var isVisible: Bool { panel?.isVisible == true }
    var isShowingActionStatus: Bool { activeAction != nil }
    var frame: NSRect { panel?.frame ?? .zero }

    private var scale: CGFloat {
        let s = SettingsStore.shared.floatingToolbarScale
        return CGFloat((s >= 0.8 && s <= 2.0) ? s : 1.0)
    }

    private var layoutMode: String {
        let raw = SettingsStore.shared.floatingToolbarLayout
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return (raw == "bar" || raw == "icons" || raw == "button") ? raw : "button"
    }

    private var isVertical: Bool {
        SettingsStore.shared.floatingToolbarOrientation == "vertical"
    }

    private var baseItemHeight: CGFloat { round(30 * scale) }
    private var outerPad: CGFloat { round(4 * scale) }
    private var collapsedButtonSize: NSSize {
        let side = baseItemHeight + outerPad * 2
        return NSSize(width: side, height: side)
    }

    func show(
        near anchor: NSPoint,
        selectionRect: NSRect? = nil,
        on screen: NSScreen?,
        actions: [ActionDescriptor],
        allActions: [ActionDescriptor],
        onAction: @escaping (ActionReference) -> Void
    ) {
        self.anchor = anchor
        self.selectionRect = selectionRect
        self.targetScreen = screen
        self.descriptors = Array(actions.prefix(QuickActionConfiguration.maximumCount))
        self.allDescriptors = allActions
        self.onAction = onAction
        feedbackTask?.cancel()
        feedbackTask = nil
        activeAction = nil
        isExtendedMenuOpen = false
        extendedMenuBeforeStrip = false

        ensurePanelAndContent()

        let startExpanded = layoutMode != "button"
        isExpanded = startExpanded
        actionStack?.isHidden = !startExpanded
        actionStack?.alphaValue = startExpanded ? 1 : 0
        leadingDivider?.isHidden = !startExpanded || layoutMode == "bar"
        logoView?.isHidden = (layoutMode == "bar" && startExpanded)
        extendedDivider?.isHidden = true
        extendedContainer?.isHidden = true
        moreActionView?.isActiveHighlight = false

        let targetSize = startExpanded ? compactStripSize() : collapsedButtonSize
        updateCornerRadius(for: targetSize)
        positionInitial(size: targetSize)

        guard let panel else { return }
        let appearance = GlassSurfaceBuilder.resolvedAppearance()
        panel.appearance = appearance
        glassSurface?.applyAppearance(appearance)
        panel.alphaValue = 1
        panel.layoutIfNeeded()
        panel.displayIfNeeded()
        panel.orderFrontRegardless()
    }

    func toggleExpanded() {
        guard layoutMode == "button" else { return }
        if isExtendedMenuOpen {
            toggleExtendedMenu()
        }
        isExpanded ? collapse(animated: true) : expand()
    }

    func collapse(animated: Bool) {
        guard isExpanded || !animated else { return }
        FloatingGlassTooltipController.shared.hideImmediately()
        isExpanded = false
        isExtendedMenuOpen = false
        extendedDivider?.isHidden = true
        extendedContainer?.isHidden = true
        moreActionView?.isActiveHighlight = false
        actionStack?.alphaValue = 0
        actionStack?.isHidden = true
        leadingDivider?.isHidden = true
        let size = collapsedButtonSize
        updateCornerRadius(for: size)
        positionResized(size: size, animated: animated)
    }

    func handleEscape() {
        if isExtendedMenuOpen {
            toggleExtendedMenu()
        } else {
            hide()
        }
    }

    func hide() {
        FloatingGlassTooltipController.shared.hideImmediately()
        feedbackTask?.cancel()
        feedbackTask = nil
        activeAction = nil
        isExpanded = false
        isExtendedMenuOpen = false
        extendedDivider?.isHidden = true
        extendedContainer?.isHidden = true
        moreActionView?.isActiveHighlight = false
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    func beginAction(_ reference: ActionReference) {
        guard isVisible else { return }
        FloatingGlassTooltipController.shared.hideImmediately()
        if isExtendedMenuOpen {
            isExtendedMenuOpen = false
            extendedDivider?.isHidden = true
            extendedContainer?.isHidden = true
            moreActionView?.isActiveHighlight = false
            let stripSize = compactStripSize()
            updateCornerRadius(for: stripSize)
            positionResized(size: stripSize, animated: false)
        }
        feedbackTask?.cancel()
        feedbackTask = nil
        activeAction = reference
        if let activeView = actionViews[reference] {
            activeView.state = .working
            for (candidate, view) in actionViews where candidate != reference {
                view.state = .disabled
            }
            moreActionView?.state = .disabled
        }
    }

    // MARK: - Inline Expandable Menu

    private func toggleExtendedMenu() {
        guard let panel else { return }
        FloatingGlassTooltipController.shared.hideImmediately()
        if !isExtendedMenuOpen {
            collapsedOrigin = panel.frame.origin
            isExpanded = true
            actionStack?.isHidden = false
            actionStack?.alphaValue = 1
            leadingDivider?.isHidden = (layoutMode == "bar")
            populateExtendedMenu()
            isExtendedMenuOpen = true
        } else {
            isExtendedMenuOpen = false
        }

        moreActionView?.isActiveHighlight = isExtendedMenuOpen
        moreActionView?.glassTooltipTitle = isExtendedMenuOpen ? "Hide actions" : "More actions"

        if isExtendedMenuOpen {
            let expandedLayout = computeExtendedLayout()
            extendedMenuBeforeStrip = expandedLayout.menuBeforeStrip
            arrangeOuterStack(menuBeside: isVertical, menuBeforeStrip: expandedLayout.menuBeforeStrip)
            configureExtendedDivider(
                menuBeside: isVertical,
                spanLength: isVertical
                    ? max(24, expandedLayout.frame.height - outerPad * 2 - 12)
                    : max(24, expandedLayout.frame.width - outerPad * 2 - 12))
            extendedDivider?.isHidden = false
            extendedContainer?.isHidden = false
            applyExtendedMenuWidth(expandedLayout.menuWidth, listHeight: expandedLayout.listHeight)
            updateCornerRadius(for: expandedLayout.frame.size)
            animateFrame(to: expandedLayout.frame)
        } else {
            extendedDivider?.isHidden = true
            extendedContainer?.isHidden = true
            arrangeOuterStack(menuBeside: isVertical, menuBeforeStrip: false)
            let compactSize = compactStripSize()
            updateCornerRadius(for: compactSize)
            let target = clampedFrame(origin: collapsedOrigin, size: compactSize)
            animateFrame(to: target)
        }
    }

    private func expand() {
        isExpanded = true
        actionStack?.isHidden = false
        leadingDivider?.isHidden = false
        let size = compactStripSize()
        updateCornerRadius(for: size)
        positionResized(size: size, animated: true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            actionStack?.animator().alphaValue = 1
        }
    }

    // MARK: - Sizing & Placement

    private func compactStripSize() -> NSSize {
        let iconsOnly = (layoutMode == "icons") || isVertical
        let s = scale
        let itemH = baseItemHeight
        let pad = outerPad
        let spacing = round(2 * s)
        let showLogo = (layoutMode != "bar")
        let dividerSpan: CGFloat = 1 + spacing * 2

        if isVertical {
            var height = pad * 2
            if showLogo {
                height += itemH + dividerSpan
            }
            for idx in 0..<descriptors.count {
                height += itemH
                if idx + 1 < descriptors.count {
                    height += spacing
                }
            }
            if !descriptors.isEmpty {
                height += dividerSpan
            }
            height += itemH
            return NSSize(width: itemH + pad * 2, height: height)
        }

        var width = pad * 2
        if showLogo {
            width += itemH + dividerSpan
        }
        for (idx, descriptor) in descriptors.enumerated() {
            let label = iconsOnly ? "" : compactLabel(for: descriptor)
            width += SelectionToolbarAction.preferredWidth(
                for: label,
                scale: s,
                fixedWidth: iconsOnly ? itemH : nil)
            if idx + 1 < descriptors.count {
                width += spacing
            }
        }
        if !descriptors.isEmpty {
            width += dividerSpan
        }
        width += itemH + 2
        let availableW = max(collapsedButtonSize.width, (targetScreen?.visibleFrame.width ?? width) - 16)
        return NSSize(width: min(width, availableW), height: itemH + pad * 2)
    }

    private func computeExtendedLayout() -> (frame: NSRect, menuWidth: CGFloat, listHeight: CGFloat, menuBeforeStrip: Bool) {
        let visible = targetScreen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let s = scale
        let stripSize = compactStripSize()
        let rowHeight = round(30 * s)
        let sepHeight: CGFloat = 7
        let footerHeight = round(24 * s)

        let builtInCount = allDescriptors.filter { $0.reference.customID == nil }.count
        let customCount = allDescriptors.count - builtInCount
        let rawListHeight = CGFloat(allDescriptors.count) * rowHeight
            + (builtInCount > 0 && customCount > 0 ? sepHeight : 0)
            + 8
        let maxListHeight = min(round(270 * s), visible.height - 96)
        let listHeight = min(rawListHeight, maxListHeight)
        let desiredMenuWidth = round(246 * s)
        let dividerThickness: CGFloat = 9

        if isVertical {
            let roomRight = visible.maxX - 8 - (collapsedOrigin.x + stripSize.width)
            let roomLeft = collapsedOrigin.x - (visible.minX + 8)
            let menuBefore = desiredMenuWidth + dividerThickness > roomRight && roomLeft > roomRight
            let menuW = min(desiredMenuWidth, max(160, (menuBefore ? roomLeft : roomRight) - dividerThickness))
            let totalW = stripSize.width + dividerThickness + menuW
            let menuContentH = listHeight + footerHeight + outerPad * 2 + 4
            let totalH = max(stripSize.height, menuContentH)

            let originX = menuBefore
                ? collapsedOrigin.x - (totalW - stripSize.width)
                : collapsedOrigin.x
            let stripTopY = collapsedOrigin.y + stripSize.height
            let originY = stripTopY - totalH
            let clamped = clampedFrame(origin: NSPoint(x: originX, y: originY), size: NSSize(width: totalW, height: totalH))
            return (clamped, menuW, listHeight, menuBefore)
        } else {
            let totalW = max(stripSize.width, desiredMenuWidth + outerPad * 2)
            let menuW = totalW - outerPad * 2
            let totalH = stripSize.height + dividerThickness + listHeight + footerHeight + 6
            let roomBelow = collapsedOrigin.y - (visible.minY + 8)
            let roomAbove = visible.maxY - 8 - (collapsedOrigin.y + stripSize.height)
            let menuAbove = (totalH - stripSize.height) > roomBelow && roomAbove > roomBelow

            let originY = menuAbove
                ? collapsedOrigin.y
                : collapsedOrigin.y - (totalH - stripSize.height)
            let clamped = clampedFrame(origin: NSPoint(x: collapsedOrigin.x, y: originY), size: NSSize(width: totalW, height: totalH))
            return (clamped, menuW, listHeight, menuAbove)
        }
    }

    private func updateCornerRadius(for size: NSSize) {
        let minSide = min(size.width, size.height)
        let radius: CGFloat = isExtendedMenuOpen ? round(16 * scale) : (minSide / 2)
        glassSurface?.setCornerRadius(radius)
    }

    private func positionInitial(size: NSSize) {
        guard let panel else { return }
        let visible = targetScreen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let gap: CGFloat = 8

        var origin: NSPoint
        if let rect = selectionRect, SettingsStore.shared.floatingToolbarPosition == "selection" {
            if isVertical {
                origin = NSPoint(x: rect.maxX + gap, y: rect.maxY - size.height)
                if origin.x + size.width > visible.maxX - 8 {
                    origin.x = rect.minX - gap - size.width
                }
            } else {
                origin = NSPoint(x: rect.midX - size.width / 2, y: rect.maxY + gap)
                if origin.y + size.height > visible.maxY - 8 {
                    origin.y = rect.minY - gap - size.height
                }
            }
        } else {
            origin = NSPoint(x: anchor.x - collapsedButtonSize.width / 2, y: anchor.y + gap)
            if origin.y + size.height > visible.maxY - 8 {
                origin.y = anchor.y - gap - size.height
            }
        }

        let frame = clampedFrame(origin: origin, size: size)
        collapsedOrigin = frame.origin
        panel.setFrame(frame, display: false)
    }

    private func positionResized(size: NSSize, animated: Bool) {
        guard let panel else { return }
        let currentOrigin = panel.frame.origin
        let frame = clampedFrame(origin: currentOrigin, size: size)
        if animated {
            animateFrame(to: frame)
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    private func clampedFrame(origin: NSPoint, size: NSSize) -> NSRect {
        let visible = targetScreen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let x = max(visible.minX + 8, min(origin.x, visible.maxX - size.width - 8))
        let y = max(visible.minY + 8, min(origin.y, visible.maxY - size.height - 8))
        return NSRect(origin: NSPoint(x: x, y: y), size: size)
    }

    private func animateFrame(to frame: NSRect) {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    // MARK: - Panel Construction

    private func ensurePanelAndContent() {
        let preferSolid = SettingsStore.shared.resultPopupAppearance == "solid"
        let appearance = GlassSurfaceBuilder.resolvedAppearance()

        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(origin: .zero, size: collapsedButtonSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false)
            p.isFloatingPanel = true
            p.appearance = appearance
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .floating
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.isReleasedWhenClosed = false
            p.ignoresMouseEvents = false
            panel = p
        }
        guard let panel else { return }
        panel.appearance = appearance

        if glassSurface == nil || glassSurface?.isSolid != preferSolid {
            let surface = GlassSurfaceBuilder.makeFloatingSurface(
                frame: NSRect(origin: .zero, size: panel.frame.size),
                cornerRadius: collapsedButtonSize.height / 2,
                preferSolid: preferSolid)
            panel.contentView = surface.container
            glassSurface = surface
        } else {
            glassSurface?.applyAppearance(appearance)
            glassSurface?.contentHost.subviews.forEach { $0.removeFromSuperview() }
        }
        guard let host = glassSurface?.contentHost else { return }

        let s = scale
        let itemH = baseItemHeight
        let pad = outerPad
        let vertical = isVertical
        let iconsOnly = (layoutMode == "icons") || vertical
        let tooltipEdge: GlassTooltipEdge = vertical ? .trailing : .top

        let logo = SelectionToolbarLogo(
            size: itemH,
            iconSize: round(17 * s))
        logo.toolTip = nil
        logo.glassTooltipTitle = layoutMode == "button" ? "Plyph actions" : "All actions"
        logo.glassTooltipEdge = tooltipEdge
        logo.onClick = { [weak self] in
            guard let self else { return }
            if self.layoutMode == "button" {
                self.toggleExpanded()
            } else {
                self.toggleExtendedMenu()
            }
        }
        self.logoView = logo

        let leadDiv = makeDivider(vertical: vertical, scale: s)
        self.leadingDivider = leadDiv

        let actions = NSStackView()
        actions.orientation = vertical ? .vertical : .horizontal
        actions.alignment = vertical ? .centerX : .centerY
        actions.spacing = round(2 * s)
        actionViews.removeAll()
        moreActionView = nil

        for descriptor in descriptors {
            let label = iconsOnly ? "" : compactLabel(for: descriptor)
            let view = SelectionToolbarAction(
                title: label,
                fullName: descriptor.name,
                iconName: descriptor.iconName,
                itemHeight: itemH,
                scale: s,
                fixedWidth: iconsOnly ? itemH : nil)
            let shortcut = shortcutHint(for: descriptor.reference)
            if iconsOnly || descriptor.name != label || shortcut != nil {
                view.glassTooltipTitle = descriptor.name
                view.glassTooltipShortcut = shortcut
                view.glassTooltipEdge = tooltipEdge
            }
            view.onClick = { [weak self] in
                self?.onAction?(descriptor.reference)
            }
            actions.addArrangedSubview(view)
            actionViews[descriptor.reference] = view
        }

        if !descriptors.isEmpty {
            actions.addArrangedSubview(makeDivider(vertical: vertical, scale: s))
        }

        let more = SelectionToolbarAction(
            title: "",
            fullName: "More actions",
            iconName: "ellipsis",
            itemHeight: itemH,
            scale: s,
            fixedWidth: itemH,
            symbolWeight: .semibold)
        more.glassTooltipTitle = "More actions"
        more.glassTooltipEdge = tooltipEdge
        more.onClick = { [weak self] in
            self?.toggleExtendedMenu()
        }
        actions.addArrangedSubview(more)
        moreActionView = more
        self.actionStack = actions

        let strip = NSStackView(views: [logo, leadDiv, actions])
        strip.orientation = vertical ? .vertical : .horizontal
        strip.alignment = vertical ? .centerX : .centerY
        strip.spacing = round(2 * s)
        self.stripStack = strip

        let extDiv = DynamicSeparatorView(strength: 0.95)
        extDiv.translatesAutoresizingMaskIntoConstraints = false
        extDiv.isHidden = true
        self.extendedDivider = extDiv

        let extContainer = buildExtendedContainer(scale: s)
        extContainer.isHidden = true
        self.extendedContainer = extContainer

        let outer = NSStackView(views: [strip, extDiv, extContainer])
        outer.orientation = vertical ? .horizontal : .vertical
        outer.alignment = vertical ? .top : .leading
        outer.spacing = round(4 * s)
        outer.edgeInsets = NSEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
        outer.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(outer)
        NSLayoutConstraint.activate([
            outer.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            outer.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            outer.topAnchor.constraint(equalTo: host.topAnchor),
            outer.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        self.outerStack = outer
    }

    private var extendedWidthConstraint: NSLayoutConstraint?
    private var extendedScrollHeightConstraint: NSLayoutConstraint?
    private var extDivWidthConstraint: NSLayoutConstraint?
    private var extDivHeightConstraint: NSLayoutConstraint?

    private func buildExtendedContainer(scale s: CGFloat) -> NSView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = round(4 * s)
        container.translatesAutoresizingMaskIntoConstraints = false

        let listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 2
        listStack.edgeInsets = NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
        listStack.translatesAutoresizingMaskIntoConstraints = false
        self.extendedListStack = listStack

        let flippedClip = FlippedDocumentView()
        flippedClip.translatesAutoresizingMaskIntoConstraints = false
        flippedClip.addSubview(listStack)
        NSLayoutConstraint.activate([
            listStack.leadingAnchor.constraint(equalTo: flippedClip.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: flippedClip.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: flippedClip.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: flippedClip.bottomAnchor),
        ])

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.documentView = flippedClip
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            flippedClip.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        self.extendedScroll = scroll

        let footerDivider = DynamicSeparatorView(strength: 0.85)
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        footerDivider.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let providerLabel = NSTextField(labelWithString: "")
        providerLabel.font = .systemFont(ofSize: round(10.5 * s), weight: .medium)
        providerLabel.textColor = .secondaryLabelColor
        providerLabel.lineBreakMode = .byTruncatingTail
        providerLabel.translatesAutoresizingMaskIntoConstraints = false
        self.extendedProviderLabel = providerLabel

        let footerRow = NSStackView(views: [providerLabel])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.edgeInsets = NSEdgeInsets(top: 2, left: 8, bottom: 2, right: 8)
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        container.addArrangedSubview(scroll)
        container.addArrangedSubview(footerDivider)
        container.addArrangedSubview(footerRow)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            footerDivider.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
            footerDivider.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
            footerRow.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            footerRow.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        extendedWidthConstraint = container.widthAnchor.constraint(equalToConstant: round(240 * s))
        extendedWidthConstraint?.isActive = true
        extendedScrollHeightConstraint = scroll.heightAnchor.constraint(equalToConstant: round(180 * s))
        extendedScrollHeightConstraint?.isActive = true

        return container
    }

    private func configureExtendedDivider(menuBeside: Bool, spanLength: CGFloat) {
        guard let extDiv = extendedDivider else { return }
        extDivWidthConstraint?.isActive = false
        extDivHeightConstraint?.isActive = false
        if menuBeside {
            extDivWidthConstraint = extDiv.widthAnchor.constraint(equalToConstant: 1)
            extDivHeightConstraint = extDiv.heightAnchor.constraint(equalToConstant: spanLength)
        } else {
            extDivWidthConstraint = extDiv.widthAnchor.constraint(equalToConstant: spanLength)
            extDivHeightConstraint = extDiv.heightAnchor.constraint(equalToConstant: 1)
        }
        extDivWidthConstraint?.isActive = true
        extDivHeightConstraint?.isActive = true
    }

    private func arrangeOuterStack(menuBeside: Bool, menuBeforeStrip: Bool) {
        guard let outer = outerStack,
              let strip = stripStack,
              let div = extendedDivider,
              let ext = extendedContainer
        else { return }
        outer.orientation = menuBeside ? .horizontal : .vertical
        outer.alignment = menuBeside ? .top : .leading

        for sub in outer.arrangedSubviews {
            outer.removeArrangedSubview(sub)
        }
        if menuBeforeStrip {
            outer.addArrangedSubview(ext)
            outer.addArrangedSubview(div)
            outer.addArrangedSubview(strip)
        } else {
            outer.addArrangedSubview(strip)
            outer.addArrangedSubview(div)
            outer.addArrangedSubview(ext)
        }
    }

    private func applyExtendedMenuWidth(_ width: CGFloat, listHeight: CGFloat) {
        extendedWidthConstraint?.constant = width
        extendedScrollHeightConstraint?.constant = listHeight
    }

    private func populateExtendedMenu() {
        guard let listStack = extendedListStack else { return }
        for sub in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let settings = SettingsStore.shared
        let s = scale
        let rowHeight = round(28 * s)
        let builtIns = allDescriptors.filter { $0.reference.customID == nil }
        let customs = allDescriptors.filter { $0.reference.customID != nil }

        func addRow(for descriptor: ActionDescriptor) {
            let hint: String
            switch descriptor.reference {
            case .ask: hint = settings.askShortcut.displayString
            case .correct: hint = settings.correctShortcut.displayString
            case .rewrite: hint = settings.rewriteShortcut.displayString
            default: hint = ""
            }
            let row = ExtendedMenuRowView(
                title: descriptor.name,
                iconName: descriptor.iconName,
                shortcutHint: hint,
                rowHeight: rowHeight,
                scale: s)
            row.onClick = { [weak self] in
                self?.onAction?(descriptor.reference)
            }
            listStack.addArrangedSubview(row)
            row.leadingAnchor.constraint(equalTo: listStack.leadingAnchor, constant: 2).isActive = true
            row.trailingAnchor.constraint(equalTo: listStack.trailingAnchor, constant: -2).isActive = true
        }

        for descriptor in builtIns {
            addRow(for: descriptor)
        }
        if !builtIns.isEmpty && !customs.isEmpty {
            let sep = DynamicSeparatorView(strength: 0.85)
            sep.translatesAutoresizingMaskIntoConstraints = false
            sep.heightAnchor.constraint(equalToConstant: 1).isActive = true
            listStack.addArrangedSubview(sep)
            sep.leadingAnchor.constraint(equalTo: listStack.leadingAnchor, constant: 8).isActive = true
            sep.trailingAnchor.constraint(equalTo: listStack.trailingAnchor, constant: -8).isActive = true
        }
        for descriptor in customs {
            addRow(for: descriptor)
        }

        extendedProviderLabel?.stringValue = Providers.formatProviderBadge(settings: settings)
    }

    private func makeDivider(vertical: Bool, scale s: CGFloat) -> NSView {
        let div = DynamicSeparatorView(strength: 1.0)
        div.translatesAutoresizingMaskIntoConstraints = false
        if vertical {
            div.widthAnchor.constraint(equalToConstant: round(16 * s)).isActive = true
            div.heightAnchor.constraint(equalToConstant: 1).isActive = true
        } else {
            div.widthAnchor.constraint(equalToConstant: 1).isActive = true
            div.heightAnchor.constraint(equalToConstant: round(14 * s)).isActive = true
        }
        return div
    }

    private func compactLabel(for descriptor: ActionDescriptor) -> String {
        switch descriptor.reference {
        case .ask: return "Ask"
        case .correct: return "Correct"
        case .rewrite: return "Rewrite"
        case .prompt: return "Prompt"
        default: return descriptor.name
        }
    }

    private func shortcutHint(for reference: ActionReference) -> String? {
        let settings = SettingsStore.shared
        let raw: String
        switch reference {
        case .ask: raw = settings.askShortcut.displayString
        case .correct: raw = settings.correctShortcut.displayString
        case .rewrite: raw = settings.rewriteShortcut.displayString
        default: raw = ""
        }
        return raw.isEmpty ? nil : raw
    }
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

extension SelectionToolbarController: ActionFeedbackSurface {
    var canPresentFeedback: Bool { isVisible && activeAction != nil }

    func presentFeedback(
        _ message: String,
        isError: Bool,
        isWorking: Bool,
        duration: TimeInterval
    ) {
        guard let activeAction, let activeView = actionViews[activeAction] else { return }
        feedbackTask?.cancel()
        feedbackTask = nil

        activeView.toolTip = nil
        if isError {
            activeView.glassTooltipTitle = message
            activeView.glassTooltipShortcut = nil
        }
        activeView.state = isWorking ? .working : (isError ? .error : .success)
        for (reference, view) in actionViews where reference != activeAction {
            view.state = .disabled
        }
        moreActionView?.state = .disabled

        guard duration > 0 else { return }
        let visibleDuration = isError ? duration : min(duration, 0.9)
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(visibleDuration * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.hide()
        }
    }

    func dismissFeedback() {
        hide()
    }
}

private class SelectionToolbarHitView: NSView {
    var onClick: (() -> Void)?
    var glassTooltipTitle: String?
    var glassTooltipShortcut: String?
    var glassTooltipEdge: GlassTooltipEdge = .top
    var hovered = false {
        didSet {
            if oldValue != hovered {
                onHoverChanged()
            }
        }
    }
    var interactionEnabled = true {
        didSet {
            if !interactionEnabled { hovered = false }
            needsDisplay = true
        }
    }

    override var wantsUpdateLayer: Bool { true }
    override var allowsVibrancy: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func onHoverChanged() {
        needsDisplay = true
        if hovered, interactionEnabled,
           let title = glassTooltipTitle, !title.isEmpty,
           let window, window.isVisible
        {
            let anchorRect = window.convertToScreen(convert(bounds, to: nil))
            FloatingGlassTooltipController.shared.scheduleShow(
                text: title,
                shortcut: glassTooltipShortcut,
                anchorRect: anchorRect,
                preferredEdge: glassTooltipEdge,
                ownerID: ObjectIdentifier(self))
        } else {
            FloatingGlassTooltipController.shared.hide(for: ObjectIdentifier(self))
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            FloatingGlassTooltipController.shared.hide(for: ObjectIdentifier(self))
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        if interactionEnabled { hovered = true }
    }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) {
        FloatingGlassTooltipController.shared.hideImmediately()
        if interactionEnabled { onClick?() }
    }
    override var acceptsFirstResponder: Bool { false }
}

private final class SelectionToolbarLogo: SelectionToolbarHitView {
    private let iconView = NSImageView()

    init(size: CGFloat, iconSize: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true

        if let raw = NSImage(named: "SelectionDotIcon") ?? NSImage(named: "MenuBarIcon") {
            let targetSize = NSSize(width: iconSize, height: iconSize)
            let whiteLogo = NSImage(size: targetSize, flipped: false) { rect in
                NSGraphicsContext.current?.imageInterpolation = .high
                raw.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
                NSColor.white.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            whiteLogo.isTemplate = false
            iconView.image = whiteLogo
        }
        iconView.imageScaling = .scaleNone
        iconView.alphaValue = 1.0
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        let circleColor = hovered
            ? NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 1.0)
            : NSColor(srgbRed: 0.03, green: 0.03, blue: 0.04, alpha: 1.0)
        layer?.backgroundColor = circleColor.cgColor

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        } else {
            layer?.borderWidth = 0
            layer?.borderColor = nil
        }
    }
}

private final class SelectionToolbarAction: SelectionToolbarHitView {
    enum State {
        case normal
        case disabled
        case working
        case success
        case error
    }

    private let title: String
    private let accessibilityTitle: String
    private let iconName: String
    private let scale: CGFloat
    private let symbolWeight: NSFont.Weight
    private let symbolPointSize: CGFloat
    private let iconView = NSImageView()
    private let titleLabel: NSTextField?
    private let progress = NSProgressIndicator()

    var isActiveHighlight = false {
        didSet {
            applyVisualState()
        }
    }

    var state = State.normal {
        didSet {
            interactionEnabled = state == .normal
            applyVisualState()
        }
    }

    static func preferredWidth(for title: String, scale: CGFloat, fixedWidth: CGFloat?) -> CGFloat {
        if let fixedWidth { return fixedWidth }
        let font = NSFont.systemFont(ofSize: round(12 * scale), weight: .medium)
        let titleWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        let leadingPad = round(9 * scale)
        let iconSlot = round(16 * scale)
        let gap = round(5 * scale)
        let trailingPad = round(10 * scale)
        let raw = leadingPad + iconSlot + gap + titleWidth + trailingPad + 4
        return min(round(190 * scale), max(round(54 * scale), raw))
    }

    init(
        title: String,
        fullName: String,
        iconName: String,
        itemHeight: CGFloat,
        scale: CGFloat,
        fixedWidth: CGFloat? = nil,
        symbolWeight: NSFont.Weight = .medium
    ) {
        self.title = title
        self.accessibilityTitle = fullName
        self.iconName = iconName
        self.scale = scale
        self.symbolWeight = symbolWeight
        self.symbolPointSize = title.isEmpty ? round(14.5 * scale) : round(13 * scale)

        if title.isEmpty {
            self.titleLabel = nil
        } else {
            let label = NSTextField(labelWithString: title)
            label.font = NSFont.systemFont(ofSize: round(12 * scale), weight: .medium)
            label.textColor = .labelColor
            label.lineBreakMode = .byTruncatingTail
            label.usesSingleLineMode = true
            label.maximumNumberOfLines = 1
            label.drawsBackground = false
            label.isBordered = false
            label.isEditable = false
            label.isSelectable = false
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            self.titleLabel = label
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = nil

        let targetWidth = Self.preferredWidth(for: title, scale: scale, fixedWidth: fixedWidth)
        widthAnchor.constraint(equalToConstant: targetWidth).isActive = true
        heightAnchor.constraint(equalToConstant: itemHeight).isActive = true

        iconView.imageScaling = .scaleNone
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(
            pointSize: symbolPointSize,
            weight: symbolWeight,
            scale: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        progress.isHidden = true
        progress.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progress)

        let spinSide = round(14 * scale)
        let iconSlot = round(16 * scale)
        if let titleLabel {
            addSubview(titleLabel)
            NSLayoutConstraint.activate([
                iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: round(9 * scale)),
                iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: iconSlot),

                progress.centerXAnchor.constraint(equalTo: iconView.centerXAnchor),
                progress.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
                progress.widthAnchor.constraint(equalToConstant: spinSide),
                progress.heightAnchor.constraint(equalToConstant: spinSide),

                titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: round(5 * scale)),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -round(9 * scale)),
                titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
                iconView.centerYAnchor.constraint(equalTo: centerYAnchor),

                progress.centerXAnchor.constraint(equalTo: centerXAnchor),
                progress.centerYAnchor.constraint(equalTo: centerYAnchor),
                progress.widthAnchor.constraint(equalToConstant: spinSide),
                progress.heightAnchor.constraint(equalToConstant: spinSide),
            ])
        }

        applyVisualState()
    }

    required init?(coder: NSCoder) { nil }

    private func applyVisualState() {
        let isWorking = state == .working
        progress.isHidden = !isWorking
        if isWorking {
            progress.startAnimation(nil)
        } else {
            progress.stopAnimation(nil)
        }

        iconView.isHidden = isWorking
        switch state {
        case .working:
            iconView.image = nil
            titleLabel?.textColor = .labelColor
        case .success:
            iconView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Done")
            iconView.contentTintColor = .systemGreen
            iconView.alphaValue = 1.0
            titleLabel?.textColor = .labelColor
        case .error:
            iconView.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Error")
            iconView.contentTintColor = .systemRed
            iconView.alphaValue = 1.0
            titleLabel?.textColor = .labelColor
        case .normal:
            iconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: accessibilityTitle)
            iconView.contentTintColor = isActiveHighlight ? .controlAccentColor : .labelColor
            iconView.alphaValue = 1.0
            titleLabel?.textColor = isActiveHighlight ? .controlAccentColor : .labelColor
        case .disabled:
            iconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: accessibilityTitle)
            iconView.contentTintColor = .tertiaryLabelColor
            iconView.alphaValue = 0.45
            titleLabel?.textColor = .tertiaryLabelColor
        }
        needsDisplay = true
    }

    override func updateLayer() {
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
        layer?.cornerCurve = .continuous
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isActiveHighlight {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            } else if hovered && state == .normal {
                layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.11).cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }
}

private final class ExtendedMenuRowView: SelectionToolbarHitView {
    private let iconView = NSImageView()
    private let titleLabel: NSTextField
    private let shortcutLabel: NSTextField?

    init(title: String, iconName: String, shortcutHint: String, rowHeight: CGFloat, scale: CGFloat) {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: round(12.5 * scale), weight: .regular)
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.maximumNumberOfLines = 1
        label.drawsBackground = false
        label.isBordered = false
        label.isEditable = false
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.titleLabel = label

        if shortcutHint.isEmpty {
            self.shortcutLabel = nil
        } else {
            let hint = NSTextField(labelWithString: shortcutHint)
            hint.font = NSFont.systemFont(ofSize: round(11 * scale), weight: .medium)
            hint.usesSingleLineMode = true
            hint.drawsBackground = false
            hint.isBordered = false
            hint.isEditable = false
            hint.isSelectable = false
            hint.translatesAutoresizingMaskIntoConstraints = false
            hint.setContentHuggingPriority(.required, for: .horizontal)
            hint.setContentCompressionResistancePriority(.required, for: .horizontal)
            self.shortcutLabel = hint
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: rowHeight).isActive = true

        iconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: nil)
        iconView.imageScaling = .scaleNone
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(
            pointSize: round(13 * scale),
            weight: .medium,
            scale: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let iconColumnWidth = round(18 * scale)
        addSubview(iconView)
        addSubview(titleLabel)

        var constraints: [NSLayoutConstraint] = [
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: round(8 * scale)),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: iconColumnWidth),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: round(7 * scale)),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ]

        if let shortcutLabel {
            addSubview(shortcutLabel)
            constraints.append(contentsOf: [
                shortcutLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -round(9 * scale)),
                shortcutLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: shortcutLabel.leadingAnchor, constant: -round(8 * scale)),
            ])
        } else {
            constraints.append(
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -round(9 * scale))
            )
        }

        NSLayoutConstraint.activate(constraints)
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    override func onHoverChanged() {
        super.onHoverChanged()
        updateColors()
    }

    private func updateColors() {
        if hovered {
            iconView.contentTintColor = .white
            titleLabel.textColor = .white
            shortcutLabel?.textColor = NSColor.white.withAlphaComponent(0.85)
        } else {
            iconView.contentTintColor = .secondaryLabelColor
            titleLabel.textColor = .labelColor
            shortcutLabel?.textColor = .secondaryLabelColor
        }
    }

    override func updateLayer() {
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        if hovered {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            }
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}
