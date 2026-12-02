import AppKit
import Combine
import SwiftUI

@MainActor
final class ResultWorkspaceController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let session: ResultSession
    private let onSwitchToCompact: ((ResultSession) -> Void)?
    private var isTransferring = false
    private var isExpanded = false
    private var defaultFrame = NSRect(x: 0, y: 0, width: 800, height: 540)
    private var cancellables: Set<AnyCancellable> = []

    var isVisible: Bool { window?.isVisible == true }

    init(
        session: ResultSession,
        onSwitchToCompact: ((ResultSession) -> Void)? = nil
    ) {
        self.session = session
        self.onSwitchToCompact = onSwitchToCompact
        super.init()
    }

    func show() {
        SelectionDotController.shared.hideToolbar()
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let panel = ResultWorkspacePanel(
            contentRect: defaultFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable,
                        .nonactivatingPanel, .unifiedTitleAndToolbar, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        panel.title = "Plyph — \(session.actionTitle)"
        GlassSurfaceBuilder.applyAppearance(to: panel)
        let toolbar = NSToolbar(identifier: "PlyphResultWorkspaceToolbar")
        toolbar.showsBaselineSeparator = false
        panel.toolbar = toolbar
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.toolbarStyle = .unified
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.minSize = NSSize(width: 700, height: 440)
        panel.isReleasedWhenClosed = false
        panel.level = session.pinned ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.cancelAndClose() }
        panel.onReturn = { [weak self] in
            guard let self, !self.session.isFollowUpBusy else { return }
            self.closeSilently()
            if self.session.canReplace {
                self.session.completeReplace()
            } else {
                self.session.completeCopy()
            }
        }

        let root = ResultWorkspaceView(
            session: session,
            canSwitchToCompact: onSwitchToCompact != nil,
            isExpanded: false,
            onToggleExpand: { [weak self] in self?.toggleExpand() },
            onSwitchToCompact: { [weak self] in self?.switchToCompact() },
            onReplace: { [weak self] in
                guard let self else { return }
                self.closeSilently()
                self.session.completeReplace()
            },
            onCopy: { [weak self] in
                guard let self else { return }
                self.closeSilently()
                self.session.completeCopy()
            },
            onCancel: { [weak self] in self?.cancelAndClose() })

        let hosting = NSHostingView(rootView: root)
        hosting.translatesAutoresizingMaskIntoConstraints = false

        let backdrop = NSVisualEffectView(frame: NSRect(origin: .zero, size: defaultFrame.size))
        backdrop.appearance = GlassSurfaceBuilder.resolvedAppearance()
        backdrop.material = .underWindowBackground
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: backdrop.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
        ])
        panel.contentView = backdrop
        panel.center()
        defaultFrame = panel.frame
        self.window = panel

        session.$pinned
            .sink { [weak panel] pinned in
                panel?.level = pinned ? .floating : .normal
            }
            .store(in: &cancellables)

        panel.makeKeyAndOrderFront(nil)
    }

    func closeSilently() {
        isTransferring = true
        FloatingGlassTooltipController.shared.hideImmediately()
        cancellables.removeAll()
        if let win = window {
            (win as? ResultWorkspacePanel)?.allowKey = false
            win.delegate = nil
            win.orderOut(nil)
            win.contentView = nil
        }
        window = nil
    }

    private func cancelAndClose() {
        session.completeCancel()
        closeSilently()
    }

    private func switchToCompact() {
        guard let onSwitchToCompact else { return }
        isTransferring = true
        FloatingGlassTooltipController.shared.hideImmediately()
        cancellables.removeAll()
        if let win = window {
            (win as? ResultWorkspacePanel)?.allowKey = false
            win.delegate = nil
            win.orderOut(nil)
            win.contentView = nil
        }
        window = nil
        onSwitchToCompact(session)
    }

    private func toggleExpand() {
        guard let window else { return }
        isExpanded.toggle()
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let target: NSRect
        if isExpanded {
            let w = min(visible.width - 64, visible.width * 0.86)
            let h = min(visible.height - 64, visible.height * 0.86)
            target = NSRect(
                x: visible.midX - w / 2,
                y: visible.midY - h / 2,
                width: w,
                height: h)
        } else {
            target = NSRect(
                x: visible.midX - defaultFrame.width / 2,
                y: visible.midY - defaultFrame.height / 2,
                width: defaultFrame.width,
                height: defaultFrame.height)
        }
        window.setFrame(target, display: true, animate: true)
    }

    func windowWillClose(_ notification: Notification) {
        cancellables.removeAll()
        if !isTransferring {
            session.completeCancel()
        }
        window = nil
    }
}

private final class ResultWorkspacePanel: NSPanel {
    var onEscape: (() -> Void)?
    var onReturn: (() -> Void)?
    var allowKey = true
    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            let isEditing = (firstResponder as? NSTextView)?.isEditable == true
            if event.modifierFlags.contains(.command) || (!isEditing && !event.modifierFlags.contains(.shift)) {
                onReturn?()
                return
            }
        }
        super.keyDown(with: event)
    }
}

// MARK: - SwiftUI Workspace View

private struct ResultWorkspaceView: View {
    @ObservedObject var session: ResultSession
    let canSwitchToCompact: Bool
    @State var isExpanded: Bool
    let onToggleExpand: () -> Void
    let onSwitchToCompact: () -> Void
    let onReplace: () -> Void
    let onCopy: () -> Void
    let onCancel: () -> Void

    @State private var followUpMode: ResultPopoverViewModel.FollowUpKind? = nil

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar
                .frame(height: 52)
                .padding(.leading, 82)
                .padding(.trailing, 16)

            VStack(spacing: 10) {
                if !session.canReplace, let warning = session.replaceDisabledReason, !warning.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(warning)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                mainContentArea

                if !session.discussion.isEmpty || followUpMode == .discuss {
                    discussionSection
                }

                if let mode = followUpMode {
                    followUpBar(for: mode)
                }

                if let err = session.statusError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                        Text(err)
                            .font(.system(size: 12))
                        Spacer()
                        Button { session.statusError = nil } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(.horizontal, 16)

            bottomActionBar
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 14)
        }
        .preferredColorScheme(GlassSurfaceBuilder.resolvedColorScheme())
    }

    private enum ViewMode: Hashable {
        case preview, edit, diff, compare
    }

    private var showsMarkdownPreviewTab: Bool {
        session.hasMarkdownFormatting || session.renderMarkdownPreview
    }

    private var viewModeBinding: Binding<ViewMode> {
        Binding(
            get: {
                if session.sideBySideCompare { return .compare }
                if session.showChanges { return .diff }
                if session.renderMarkdownPreview { return .preview }
                return .edit
            },
            set: { mode in
                switch mode {
                case .preview:
                    session.setMarkdownPreview(true)
                case .edit:
                    session.showChanges = false
                    session.sideBySideCompare = false
                    session.setMarkdownPreview(false)
                case .diff:
                    session.sideBySideCompare = false
                    session.setMarkdownPreview(false)
                    session.showChanges = true
                case .compare:
                    session.showChanges = false
                    session.setMarkdownPreview(false)
                    session.sideBySideCompare = true
                }
            })
    }

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            PlyphMarkView(size: 16, useAccent: true)
            Text(session.actionTitle)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
            Text(session.providerBadge)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(Color.primary.opacity(0.07), in: Capsule())
                .layoutPriority(-1)

            if session.revisions.count > 1 {
                HStack(spacing: 2) {
                    Button { session.switchRevision(by: -1) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .disabled(!session.canGoPreviousRevision)
                    .plyphTooltip("Previous revision", edge: .bottom)

                    Text("\(session.revisionIndex + 1) of \(session.revisions.count)")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)

                    Button { session.switchRevision(by: 1) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .disabled(!session.canGoNextRevision)
                    .plyphTooltip("Next revision", edge: .bottom)
                }
                .padding(.horizontal, 5)
                .frame(height: 22)
                .background(Color.primary.opacity(0.07), in: Capsule())
            }

            Spacer(minLength: 8)

            if session.originalText != nil || showsMarkdownPreviewTab {
                Picker("View", selection: viewModeBinding) {
                    if showsMarkdownPreviewTab {
                        Text("Preview").tag(ViewMode.preview)
                    }
                    Text("Edit").tag(ViewMode.edit)
                    if session.originalText != nil {
                        Text("Diff").tag(ViewMode.diff)
                        Text("Compare").tag(ViewMode.compare)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: {
                    let count = 1 + (showsMarkdownPreviewTab ? 1 : 0) + (session.originalText != nil ? 2 : 0)
                    return CGFloat(count) * 66
                }())
                .disabled(session.isFollowUpBusy)
            }

            PlyphGlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    iconButton(
                        "text.word.spacing", active: session.wrapText,
                        help: session.wrapText ? "Wrap lines: on" : "Wrap lines: off"
                    ) { session.wrapText.toggle() }

                    iconButton("text.badge.minus", active: false, help: "Remove Markdown formatting") {
                        session.removeMarkdownInCurrentText()
                    }
                    .disabled(session.isFollowUpBusy)

                    iconButton(
                        session.pinned ? "pin.fill" : "pin", active: session.pinned,
                        help: session.pinned ? "Unpin window" : "Keep window on top"
                    ) { session.pinned.toggle() }

                    if canSwitchToCompact {
                        iconButton(
                            "rectangle.compress.vertical", active: false,
                            help: "Switch to compact popover beside text",
                            action: onSwitchToCompact)
                    }

                    iconButton(
                        isExpanded
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right",
                        active: false,
                        help: isExpanded ? "Default size" : "Enlarge window"
                    ) {
                        isExpanded.toggle()
                        onToggleExpand()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var mainContentArea: some View {
        if session.sideBySideCompare, let original = session.originalText {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Original")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                    MacTextEditor(
                        text: .constant(original),
                        fontSize: 13.5,
                        isEditable: false,
                        wrapLines: session.wrapText)
                        .padding(8)
                        .background(editorCardBackground)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Generated")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tint)
                        .padding(.leading, 4)
                    MacTextEditor(
                        text: Binding(
                            get: { session.currentText },
                            set: { session.currentText = $0 }),
                        fontSize: 13.5,
                        isEditable: !session.isFollowUpBusy,
                        wrapLines: session.wrapText)
                        .padding(8)
                        .background(editorCardBackground)
                }
            }
            .frame(maxHeight: .infinity)
        } else if session.showChanges, let original = session.originalText {
            ScrollView([session.wrapText ? .vertical : [.vertical, .horizontal]]) {
                Text(DiffEngine.attributedDiff(original: original, result: session.currentText, fontSize: 14))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(editorCardBackground)
        } else if session.renderMarkdownPreview {
            ScrollView([session.wrapText ? .vertical : [.vertical, .horizontal]]) {
                Text(MarkdownParser.attributedString(from: session.currentText, fontSize: 14))
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(editorCardBackground)
        } else {
            MacTextEditor(
                text: Binding(
                    get: { session.currentText },
                    set: { session.currentText = $0 }),
                fontSize: 14,
                isEditable: !session.isFollowUpBusy,
                wrapLines: session.wrapText,
                focusOnAppear: true)
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(editorCardBackground)
        }
    }

    private var editorCardBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.primary.opacity(0.055))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
            }
    }

    private var discussionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Discussion")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if session.discussion.isEmpty {
                            Text("Ask a question about the selection or generated result below.")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .padding(8)
                        } else {
                            ForEach(session.discussion) { turn in
                                DiscussionBubbleView(turn: turn, compact: false)
                                    .id(turn.id)
                            }
                        }
                    }
                    .padding(10)
                }
                .frame(minHeight: 110, maxHeight: 200)
                .background(editorCardBackground)
                .onChange(of: session.discussion.count) { _ in
                    if let last = session.discussion.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
        }
    }

    private func followUpBar(for kind: ResultPopoverViewModel.FollowUpKind) -> some View {
        let binding = Binding<String>(
            get: { kind == .discuss ? session.discussDraft : session.refineDraft },
            set: {
                if kind == .discuss { session.discussDraft = $0 }
                else { session.refineDraft = $0 }
            })
        let canSend = !session.isFollowUpBusy
            && !binding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            TextField(
                kind == .discuss
                    ? "Ask a follow-up question about this result…"
                    : "Refine this result (e.g. shorter, friendlier)…",
                text: binding
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75) }
            .disabled(session.isFollowUpBusy)
            .onSubmit { submitFollowUp(kind) }

            Button {
                submitFollowUp(kind)
            } label: {
                Group {
                    if session.isFollowUpBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 32, height: 32)
                .plyphGlassControl(in: Circle(), tint: .accentColor)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(canSend || session.isFollowUpBusy ? 1 : 0.45)
            .disabled(!canSend)
        }
    }

    private var bottomActionBar: some View {
        HStack(spacing: 8) {
            if session.hasFollowUp {
                PlyphGlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        if session.onRefine != nil {
                            pillButton(
                                "Refine", systemName: "wand.and.stars",
                                active: followUpMode == .refine
                            ) {
                                followUpMode = (followUpMode == .refine) ? nil : .refine
                            }
                            .disabled(session.isFollowUpBusy)
                        }
                        if session.onDiscuss != nil {
                            pillButton(
                                "Discuss", systemName: "bubble.left.and.bubble.right",
                                active: followUpMode == .discuss
                            ) {
                                followUpMode = (followUpMode == .discuss) ? nil : .discuss
                            }
                            .disabled(session.isFollowUpBusy)
                        }
                    }
                }
            }

            Spacer()

            PlyphGlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    pillButton("Cancel", systemName: nil, active: false, action: onCancel)

                    pillButton(
                        "Copy", systemName: "doc.on.doc", active: false,
                        prominent: !session.canReplace, action: onCopy
                    )
                    .disabled(session.isFollowUpBusy)

                    if session.canReplace {
                        pillButton(
                            "Replace", systemName: "arrow.turn.down.left", active: false,
                            prominent: true, action: onReplace
                        )
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(session.isFollowUpBusy)
                    }
                }
            }
        }
    }

    private func iconButton(
        _ systemName: String,
        active: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .medium))
                .imageScale(.medium)
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(width: 30, height: 30)
                .plyphGlassControl(
                    in: Circle(), tint: active ? Color.accentColor.opacity(0.35) : nil)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .plyphTooltip(help, edge: .bottom)
    }

    private func pillButton(
        _ title: String,
        systemName: String?,
        active: Bool,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: 12, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: prominent ? .semibold : .medium))
            }
            .foregroundStyle(
                prominent ? Color.white : (active ? Color.accentColor : Color.primary)
            )
            .padding(.horizontal, 14)
            .frame(height: 30)
            .plyphGlassControl(
                in: Capsule(),
                tint: prominent
                    ? Color.accentColor
                    : (active ? Color.accentColor.opacity(0.35) : nil))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
}
