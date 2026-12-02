import AppKit

enum ActionSymbol {
    struct SymbolChoice: Identifiable, Hashable {
        let name: String
        let label: String
        let keywords: String
        var id: String { name }
    }

    struct SymbolGroup: Identifiable {
        let title: String
        let symbols: [SymbolChoice]
        var id: String { title }
    }

    static func name(for mode: RunMode) -> String {
        switch mode {
        case .correct: return "wand.and.stars"
        case .rewrite: return "square.and.pencil"
        case .prompt: return "play.fill"
        case .custom(let action): return action.resolvedIconName
        }
    }

    static func isValidSymbol(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) != nil
    }

    static func image(
        for mode: RunMode,
        pointSize: CGFloat = 13.5,
        weight: NSFont.Weight = .medium,
        scale: NSImage.SymbolScale = .medium
    ) -> NSImage? {
        image(named: name(for: mode), pointSize: pointSize, weight: weight, scale: scale)
    }

    static func image(
        named name: String,
        pointSize: CGFloat = 13.5,
        weight: NSFont.Weight = .medium,
        scale: NSImage.SymbolScale = .medium
    ) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight, scale: scale)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }

    static let pickerGroups: [SymbolGroup] = [
        SymbolGroup(title: "Writing", symbols: [
            SymbolChoice(name: "sparkles", label: "Sparkles", keywords: "ai magic default polish"),
            SymbolChoice(name: "wand.and.stars", label: "Magic Wand", keywords: "correct fix enhance polish"),
            SymbolChoice(name: "pencil", label: "Pencil", keywords: "edit write draft"),
            SymbolChoice(name: "square.and.pencil", label: "Compose", keywords: "rewrite edit note"),
            SymbolChoice(name: "text.alignleft", label: "Clarity", keywords: "text paragraph align writing"),
            SymbolChoice(name: "textformat", label: "Title", keywords: "heading typography font format"),
            SymbolChoice(name: "textformat.size.smaller", label: "Simplify", keywords: "smaller simple plain text"),
            SymbolChoice(name: "text.quote", label: "Quote", keywords: "citation comment quote"),
            SymbolChoice(name: "scissors", label: "Trim", keywords: "cut shorten remove repetition"),
            SymbolChoice(name: "arrow.down.right.and.arrow.up.left", label: "Shorten", keywords: "condense compact brief"),
            SymbolChoice(name: "arrow.up.left.and.arrow.down.right", label: "Expand", keywords: "elaborate detail grow"),
            SymbolChoice(name: "slider.horizontal.3", label: "Adjust Tone", keywords: "tone style settings tune"),
        ]),
        SymbolGroup(title: "Chat", symbols: [
            SymbolChoice(name: "bubble.left", label: "Chat", keywords: "casual message talk"),
            SymbolChoice(name: "text.bubble", label: "Reply", keywords: "short response message"),
            SymbolChoice(name: "questionmark.bubble", label: "Ask", keywords: "question help query"),
            SymbolChoice(name: "arrowshape.turn.up.left", label: "Respond", keywords: "reply email answer"),
            SymbolChoice(name: "envelope", label: "Email", keywords: "mail professional letter"),
            SymbolChoice(name: "paperplane", label: "Send", keywords: "outreach message share"),
            SymbolChoice(name: "face.smiling", label: "Friendly", keywords: "warm kind happy tone"),
            SymbolChoice(name: "briefcase", label: "Professional", keywords: "work business formal"),
            SymbolChoice(name: "hand.raised", label: "Decline", keywords: "polite stop no"),
            SymbolChoice(name: "heart", label: "Kind", keywords: "apology care thank appreciation"),
            SymbolChoice(name: "hands.clap", label: "Thank You", keywords: "gratitude praise applause"),
            SymbolChoice(name: "person.2", label: "Diplomatic", keywords: "people team collaborate"),
        ]),
        SymbolGroup(title: "Reading", symbols: [
            SymbolChoice(name: "doc.plaintext", label: "Summary", keywords: "summarize document article"),
            SymbolChoice(name: "doc.richtext", label: "Document", keywords: "markdown format article"),
            SymbolChoice(name: "note.text", label: "Notes", keywords: "memo study outline"),
            SymbolChoice(name: "book", label: "Book", keywords: "read research learn"),
            SymbolChoice(name: "lightbulb", label: "Explain", keywords: "idea insight simplify"),
            SymbolChoice(name: "lightbulb.max", label: "Brainstorm", keywords: "ideas creative think"),
            SymbolChoice(name: "text.magnifyingglass", label: "Analyze", keywords: "detail inspect deep search"),
            SymbolChoice(name: "magnifyingglass", label: "Search", keywords: "find lookup research"),
            SymbolChoice(name: "questionmark.circle", label: "Questions", keywords: "faq clarify ask"),
            SymbolChoice(name: "eyeglasses", label: "Readability", keywords: "review read clear"),
            SymbolChoice(name: "bookmark", label: "Bookmark", keywords: "save highlight key"),
            SymbolChoice(name: "highlighter", label: "Highlight", keywords: "extract key points"),
        ]),
        SymbolGroup(title: "Code", symbols: [
            SymbolChoice(name: "chevron.left.forwardslash.chevron.right", label: "Code", keywords: "program developer explain"),
            SymbolChoice(name: "terminal", label: "Terminal", keywords: "cli shell command bash"),
            SymbolChoice(name: "ladybug", label: "Bugs", keywords: "debug fix issue error"),
            SymbolChoice(name: "wrench.and.screwdriver", label: "Fix Tool", keywords: "repair refactor build"),
            SymbolChoice(name: "arrow.triangle.branch", label: "Refactor", keywords: "git branch restructure"),
            SymbolChoice(name: "exclamationmark.triangle", label: "Error", keywords: "warning troubleshoot debug"),
            SymbolChoice(name: "checkmark.seal", label: "Code Review", keywords: "verify audit approve"),
            SymbolChoice(name: "curlybraces", label: "JSON / Syntax", keywords: "regex format json code"),
            SymbolChoice(name: "cylinder", label: "Database / SQL", keywords: "sql query data table"),
            SymbolChoice(name: "cpu", label: "Architecture", keywords: "system performance hardware"),
            SymbolChoice(name: "gearshape", label: "Config", keywords: "settings automation script"),
            SymbolChoice(name: "asterisk", label: "Regex", keywords: "pattern wildcard match"),
        ]),
        SymbolGroup(title: "Language", symbols: [
            SymbolChoice(name: "globe", label: "Translate", keywords: "world language international"),
            SymbolChoice(name: "character.book.closed", label: "Dictionary", keywords: "natural definition vocabulary"),
            SymbolChoice(name: "textformat.abc", label: "Literal", keywords: "spelling grammar abc"),
            SymbolChoice(name: "character.bubble", label: "Localize", keywords: "language phrase translate"),
            SymbolChoice(name: "speaker.wave.2", label: "Voice", keywords: "speak read tone audio"),
            SymbolChoice(name: "mic", label: "Transcript", keywords: "dictation speech notes"),
        ]),
        SymbolGroup(title: "Tasks", symbols: [
            SymbolChoice(name: "checklist", label: "Checklist", keywords: "todo tasks facts extract"),
            SymbolChoice(name: "checkmark.circle", label: "Check", keywords: "grammar proofread done"),
            SymbolChoice(name: "checkmark.square", label: "Action Items", keywords: "tasks todos"),
            SymbolChoice(name: "list.bullet", label: "Bullets", keywords: "points list summary"),
            SymbolChoice(name: "list.number", label: "Steps", keywords: "numbered guide procedure"),
            SymbolChoice(name: "list.bullet.clipboard", label: "Plan", keywords: "todos clipboard report"),
            SymbolChoice(name: "folder", label: "Organize", keywords: "group sort categorize"),
            SymbolChoice(name: "calendar", label: "Schedule", keywords: "meeting agenda date"),
            SymbolChoice(name: "clock.arrow.circlepath", label: "Follow Up", keywords: "history reminder timeline"),
            SymbolChoice(name: "bolt", label: "Quick", keywords: "fast direct instant"),
            SymbolChoice(name: "arrow.right.circle", label: "Direct", keywords: "concise next action"),
            SymbolChoice(name: "star", label: "Favorite", keywords: "featured top priority"),
            SymbolChoice(name: "tag", label: "Tag", keywords: "label classify category"),
            SymbolChoice(name: "flame", label: "Focus", keywords: "hot urgent creative"),
            SymbolChoice(name: "tablecells", label: "Table", keywords: "spreadsheet grid data"),
            SymbolChoice(name: "chart.bar", label: "Metrics", keywords: "analytics report numbers"),
        ]),
    ]

    static var allPickerSymbols: [SymbolChoice] {
        pickerGroups.flatMap(\.symbols)
    }
}

@MainActor
final class MenuBuilder: NSObject, NSMenuDelegate {
    private weak var appDelegate: AppDelegate?
    private var selectionTargetApp: NSRunningApplication?
    let menu = NSMenu()

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    func menuWillOpen(_ menu: NSMenu) {
        rememberSelectionTarget()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rememberSelectionTarget()
        rebuild(menu)
    }

    private func rememberSelectionTarget() {
        guard let candidate = NSWorkspace.shared.frontmostApplication else { return }
        guard candidate.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        selectionTargetApp = candidate
    }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let appDelegate else { return }
        guard let runner = appDelegate.runner else { return }
        let settings = SettingsStore.shared

        if !AXAccess.isTrusted {
            let item = NSMenuItem(
                title: "Enable Accessibility Permission…",
                action: #selector(openAccessibility(_:)),
                keyEquivalent: "")
            item.target = self
            item.isEnabled = true
            menu.addItem(item)
            menu.addItem(.separator())
        }

        let paletteItem = NSMenuItem(
            title: "Open Actions Palette…",
            action: #selector(openPaletteClicked(_:)),
            keyEquivalent: "")
        paletteItem.target = self
        paletteItem.isEnabled = true
        paletteItem.image = ActionSymbol.image(named: "magnifyingglass")
        menu.addItem(paletteItem)

        let askItem = NSMenuItem(
            title: "Ask…",
            action: #selector(askClicked(_:)),
            keyEquivalent: "")
        askItem.target = self
        askItem.isEnabled = true
        askItem.image = ActionSymbol.image(named: "questionmark.bubble")
        menu.addItem(askItem)

        menu.addItem(.separator())

        let correctItem = actionItem("Correct selected text", .correct, runner)
        correctItem.image = ActionSymbol.image(for: .correct)
        menu.addItem(correctItem)

        let rewriteItem = actionItem("Rewrite selected text", .rewrite, runner)
        rewriteItem.image = ActionSymbol.image(for: .rewrite)
        menu.addItem(rewriteItem)

        let promptItem = actionItem("Run selected prompt", .prompt, runner)
        promptItem.image = ActionSymbol.image(for: .prompt)
        menu.addItem(promptItem)

        let enabled = settings.enabledCustomActions
        if !enabled.isEmpty {
            menu.addItem(.separator())
            for action in enabled {
                let item = actionItem(action.name, .custom(action), runner)
                item.image = ActionSymbol.image(for: .custom(action))
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let undo = NSMenuItem(
            title: "Undo last replacement",
            action: #selector(undoClicked(_:)),
            keyEquivalent: "")
        undo.target = self
        undo.isEnabled = runner.undoController.pending != nil
        undo.image = ActionSymbol.image(named: "arrow.uturn.backward")
        menu.addItem(undo)

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings(_:)),
            keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.isEnabled = true
        menu.addItem(settingsItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit Plyph",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        quit.isEnabled = true
        menu.addItem(quit)
    }

    private func actionItem(_ title: String, _ mode: RunMode, _ runner: ActionRunner)
        -> NSMenuItem
    {
        let item = NSMenuItem(title: title, action: #selector(actionClicked(_:)), keyEquivalent: "")
        item.target = self
        item.isEnabled = true
        item.representedObject = ModeBox(mode: mode, runner: runner)
        return item
    }

    @objc private func openPaletteClicked(_ sender: NSMenuItem) {
        guard let runner = appDelegate?.runner else { return }
        runner.openActionPalette(forcePopup: true, targetApp: selectionTargetApp)
    }

    @objc private func askClicked(_ sender: NSMenuItem) {
        guard let runner = appDelegate?.runner else { return }
        let targetApp = selectionTargetApp
        let menuBarButton = appDelegate?.statusItemController?.button
        Task {
            await runner.runAsk(
                targetApp: targetApp,
                menuBarAnchorView: menuBarButton)
        }
    }

    @objc private func actionClicked(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? ModeBox else { return }
        let targetApp = selectionTargetApp
        Task { await box.runner.run(mode: box.mode, targetApp: targetApp) }
    }

    @objc private func undoClicked(_ sender: NSMenuItem) {
        guard let appDelegate else { return }
        guard let runner = appDelegate.runner else { return }
        Task {
            if let message = await runner.undoController.perform(
                frontmost: NSWorkspace.shared.frontmostApplication)
            {
                await MainActor.run {
                    FeedbackHUD.shared.show(message, isError: true, duration: 3.5)
                }
            } else {
                await MainActor.run {
                    FeedbackHUD.shared.show(
                        "Replacement undone", isError: false, duration: 1.5)
                }
            }
        }
    }

    @objc private func openSettings(_ sender: NSMenuItem) {
        SettingsWindowController.shared.show()
    }

    @objc private func openAccessibility(_ sender: NSMenuItem) {
        AXAccess.openSystemSettings()
    }
}

final class ModeBox {
    let mode: RunMode
    let runner: ActionRunner

    init(mode: RunMode, runner: ActionRunner) {
        self.mode = mode
        self.runner = runner
    }
}
