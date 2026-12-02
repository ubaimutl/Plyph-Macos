import AppKit
import SwiftUI

@MainActor
final class ActionPaletteController: NSObject, NSWindowDelegate {
    static let shared = ActionPaletteController()

    private var panel: ActionPalettePanel?
    private let viewModel = ActionPaletteViewModel()
    private var modeHandler: ((RunMode) -> Void)?
    private var askHandler: (() -> Void)?
    private var globalMonitor: Any?
    private var localKeyMonitor: Any?
    private var nonActivating = false

    struct PaletteEntry: Identifiable {
        let id: String
        let name: String
        let iconName: String
        let mode: RunMode
        let isAsk: Bool
        let isSeparatorBefore: Bool
        let shortcutHint: String
        let searchPrompt: String
    }

    override private init() {
        super.init()
    }

    var isOpen: Bool { panel != nil }

    func contains(screenPoint: NSPoint) -> Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.frame.insetBy(dx: -4, dy: -4).contains(screenPoint)
    }

    func show(
        context: SelectionContext? = nil,
        anchorToolbarRect: NSRect? = nil,
        modeHandler: @escaping (RunMode) -> Void,
        askHandler: @escaping () -> Void
    ) {
        if isOpen { close() }
        self.modeHandler = modeHandler
        self.askHandler = askHandler
        self.nonActivating = anchorToolbarRect != nil

        let entries = buildEntries(context: context)
        viewModel.allEntries = entries
        viewModel.query = ""
        viewModel.selectedIndex = entries.isEmpty ? -1 : 0
        viewModel.showSearch = !nonActivating
        viewModel.providerBadge = Providers.formatProviderBadge(settings: SettingsStore.shared)

        let paletteWidth: CGFloat = nonActivating ? 256 : 292
        let estimatedHeight = computeHeight(for: viewModel.filteredEntries.count)
        let panel = ActionPalettePanel(
            contentRect: NSRect(x: 0, y: 0, width: paletteWidth, height: estimatedHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isFloatingPanel = true
        panel.allowsBecomingKey = !nonActivating
        GlassSurfaceBuilder.applyAppearance(to: panel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.delegate = self

        let preferSolid = SettingsStore.shared.resultPopupAppearance == "solid"
        let surface = GlassSurfaceBuilder.makeFloatingSurface(
            frame: NSRect(x: 0, y: 0, width: paletteWidth, height: estimatedHeight),
            cornerRadius: 14,
            preferSolid: preferSolid)

        let rootView = ActionPaletteView(
            viewModel: viewModel,
            onActivate: { [weak self] entry in self?.activate(entry) },
            onClose: { [weak self] in self?.close() },
            onFilterChanged: { [weak self] in self?.resizeToFitFiltered() })
            .preferredColorScheme(GlassSurfaceBuilder.resolvedColorScheme())
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = surface.contentHost.bounds
        hosting.autoresizingMask = [.width, .height]
        hosting.appearance = GlassSurfaceBuilder.resolvedAppearance()
        surface.contentHost.addSubview(hosting)

        panel.contentView = surface.container
        self.panel = panel
        positionPanel(panel, anchorToolbarRect: anchorToolbarRect)
        panel.layoutIfNeeded()
        panel.displayIfNeeded()

        if nonActivating {
            panel.orderFrontRegardless()
        } else {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        installMonitors()
    }

    func close() {
        if let m = globalMonitor {
            NSEvent.removeMonitor(m)
            globalMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
        guard let panel else { return }
        self.panel = nil
        panel.allowsBecomingKey = false
        panel.delegate = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    private func buildEntries(context: SelectionContext?) -> [PaletteEntry] {
        let settings = SettingsStore.shared
        let descriptors = ActionCatalog.all(settings: settings)
            .filter { $0.isVisible(in: context) }
        let builtIns = descriptors.filter { $0.reference.customID == nil }
        let custom = descriptors.filter { $0.reference.customID != nil }

        var list: [PaletteEntry] = builtIns.map { d in
            PaletteEntry(
                id: d.id,
                name: d.name,
                iconName: d.iconName,
                mode: d.mode ?? .prompt,
                isAsk: d.isAsk,
                isSeparatorBefore: false,
                shortcutHint: shortcutHint(for: d.reference, settings: settings),
                searchPrompt: "")
        }

        for (idx, d) in custom.enumerated() {
            guard let mode = d.mode else { continue }
            let promptText: String
            if case .custom(let act) = mode { promptText = act.prompt } else { promptText = "" }
            list.append(PaletteEntry(
                id: d.id,
                name: d.name,
                iconName: d.iconName,
                mode: mode,
                isAsk: false,
                isSeparatorBefore: idx == 0,
                shortcutHint: "",
                searchPrompt: promptText))
        }
        return list
    }

    private func shortcutHint(for ref: ActionReference, settings: SettingsStore) -> String {
        switch ref {
        case .ask: return settings.askShortcut.displayString
        case .correct: return settings.correctShortcut.displayString
        case .rewrite: return settings.rewriteShortcut.displayString
        default: return ""
        }
    }

    private func computeHeight(for itemCount: Int) -> CGFloat {
        let searchH: CGFloat = viewModel.showSearch ? 42 : 0
        let footerH: CGFloat = 28
        let rowsH = max(36, CGFloat(itemCount) * 30 + 10)
        let maxH = min(420, (NSScreen.main?.visibleFrame.height ?? 800) * 0.58)
        return min(maxH, searchH + rowsH + footerH + 16)
    }

    private func resizeToFitFiltered() {
        guard let panel else { return }
        let nextH = computeHeight(for: viewModel.filteredEntries.count)
        guard abs(panel.frame.height - nextH) > 2 else { return }
        let topY = panel.frame.maxY
        var nextFrame = panel.frame
        nextFrame.size.height = nextH
        nextFrame.origin.y = topY - nextH
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(panel.frame.origin) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            nextFrame.origin.y = max(visible.minY + 8, min(nextFrame.origin.y, visible.maxY - nextH - 8))
        }
        panel.setFrame(nextFrame, display: true)
    }

    private func positionPanel(_ panel: NSPanel, anchorToolbarRect: NSRect?) {
        let mouse = NSEvent.mouseLocation
        let refPoint = anchorToolbarRect.map { NSPoint(x: $0.midX, y: $0.midY) } ?? mouse
        let screen = NSScreen.screens.first { $0.frame.contains(refPoint) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            panel.center()
            return
        }

        let w = panel.frame.width
        let h = panel.frame.height
        var origin: NSPoint

        if let anchor = anchorToolbarRect {
            let x = anchor.maxX - w >= visible.minX + 8 ? anchor.maxX - w : anchor.minX
            var y = anchor.minY - h - 6
            if y < visible.minY + 8 && anchor.maxY + h + 6 <= visible.maxY - 8 {
                y = anchor.maxY + 6
            }
            origin = NSPoint(x: x, y: y)
        } else if SettingsStore.shared.actionPalettePosition == "monitor-center" {
            origin = NSPoint(x: visible.midX - w / 2, y: visible.midY - h / 2)
        } else {
            origin = NSPoint(x: mouse.x - w / 2, y: mouse.y - h - 12)
        }

        origin.x = max(visible.minX + 8, min(origin.x, visible.maxX - w - 8))
        origin.y = max(visible.minY + 8, min(origin.y, visible.maxY - h - 8))
        panel.setFrameOrigin(origin)
    }

    private func installMonitors() {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel else { return }
                if event.type == .leftMouseDown || event.type == .rightMouseDown {
                    if !panel.frame.contains(NSEvent.mouseLocation) {
                        self.close()
                    }
                } else if event.type == .keyDown, self.nonActivating {
                    self.handleNavigationKey(event)
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel else { return event }
            if self.handleNavigationKey(event) {
                return nil
            }
            return event
        }
    }

    @discardableResult
    private func handleNavigationKey(_ event: NSEvent) -> Bool {
        let count = viewModel.filteredEntries.count
        switch Int(event.keyCode) {
        case 53: // Escape
            close()
            return true
        case 126: // Up
            guard count > 0 else { return true }
            viewModel.selectedIndex = (viewModel.selectedIndex - 1 + count) % count
            return true
        case 125: // Down
            guard count > 0 else { return true }
            viewModel.selectedIndex = (viewModel.selectedIndex + 1) % count
            return true
        case 36, 76: // Return
            let list = viewModel.filteredEntries
            if viewModel.selectedIndex >= 0 && viewModel.selectedIndex < list.count {
                activate(list[viewModel.selectedIndex])
                return true
            }
            return false
        default:
            return false
        }
    }

    private func activate(_ entry: PaletteEntry) {
        close()
        SelectionDotController.shared.hideToolbar()
        if entry.isAsk {
            askHandler?()
        } else {
            modeHandler?(entry.mode)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if !nonActivating {
            close()
        }
    }
}

@MainActor
private final class ActionPaletteViewModel: ObservableObject {
    @Published var allEntries: [ActionPaletteController.PaletteEntry] = []
    @Published var query: String = ""
    @Published var selectedIndex: Int = 0
    @Published var showSearch: Bool = true
    @Published var providerBadge: String = ""

    var filteredEntries: [ActionPaletteController.PaletteEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return allEntries }
        return allEntries.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.searchPrompt.localizedCaseInsensitiveContains(q)
        }
    }
}

private struct ActionPaletteView: View {
    @ObservedObject var viewModel: ActionPaletteViewModel
    let onActivate: (ActionPaletteController.PaletteEntry) -> Void
    let onClose: () -> Void
    let onFilterChanged: () -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.showSearch {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Search actions…", text: $viewModel.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($searchFocused)
                    if !viewModel.query.isEmpty {
                        Button {
                            viewModel.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Divider().opacity(0.45)
            }

            let items = viewModel.filteredEntries
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if items.isEmpty {
                            Text("No matching actions")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 14)
                        } else {
                            let showSeparators = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, entry in
                                if showSeparators && entry.isSeparatorBefore && index > 0 {
                                    Divider()
                                        .opacity(0.45)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                }
                                ActionPaletteRow(
                                    entry: entry,
                                    isSelected: index == viewModel.selectedIndex
                                ) {
                                    onActivate(entry)
                                }
                                .id(index)
                                .onHover { hovering in
                                    if hovering { viewModel.selectedIndex = index }
                                }
                            }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: viewModel.selectedIndex) { idx in
                    if idx >= 0 && idx < items.count {
                        proxy.scrollTo(idx, anchor: .center)
                    }
                }
            }

            Divider().opacity(0.45)

            HStack(spacing: 6) {
                PlyphMarkView(size: 11, useAccent: false)
                    .opacity(0.7)
                Text(viewModel.providerBadge)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .onAppear {
            if viewModel.showSearch {
                DispatchQueue.main.async { searchFocused = true }
            }
        }
        .onChange(of: viewModel.query) { _ in
            viewModel.selectedIndex = viewModel.filteredEntries.isEmpty ? -1 : 0
            onFilterChanged()
        }
    }
}

private struct ActionPaletteRow: View {
    let entry: ActionPaletteController.PaletteEntry
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: entry.iconName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                    .frame(width: 16)

                Text(entry.name)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if !entry.shortcutHint.isEmpty {
                    Text(entry.shortcutHint)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

final class ActionPalettePanel: NSPanel {
    var allowsBecomingKey: Bool = false

    override var canBecomeKey: Bool { allowsBecomingKey }
    override var canBecomeMain: Bool { false }
}
