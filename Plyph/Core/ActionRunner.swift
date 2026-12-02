import AppKit
import ApplicationServices
import Foundation

@MainActor
final class ActionRunner: ObservableObject {
    @Published private(set) var isBusy = false

    private let settings: SettingsStore
    private let hud: FeedbackHUD
    private let statusIcons: StatusItemController?
    let undoController: UndoController

    private let resultPopover = ResultPopoverController()
    private var resultWorkspace: ResultWorkspaceController?
    private var activeTask: Task<Void, Never>?
    private var workingFeedbackActive = false

    var hasActiveOverlay: Bool {
        resultPopover.isShown
            || resultWorkspace?.isVisible == true
            || ActionPaletteController.shared.isOpen
    }

    init(
        settings: SettingsStore? = nil,
        hud: FeedbackHUD? = nil,
        statusIcons: StatusItemController? = nil
    ) {
        self.settings = settings ?? SettingsStore.shared
        self.hud = hud ?? FeedbackHUD.shared
        self.statusIcons = statusIcons
        self.undoController = UndoController()
    }

    // MARK: Entry points

    func run(
        mode: RunMode,
        targetApp: NSRunningApplication? = nil,
        anchorPoint: NSPoint? = nil,
        selectionRect: NSRect? = nil
    ) async {
        if isBusy, resultPopover.isIdleOverlay {
            resultPopover.cancelAndClose()
        }
        guard !isBusy else { return }

        let frontApp = targetApp ?? NSWorkspace.shared.frontmostApplication
        let effectiveAnchor = anchorPoint ?? NSEvent.mouseLocation
        let effectiveRect = selectionRect
            ?? SelectionDotController.shared.currentSelectionScreenRect(for: frontApp)

        closeResultSurfaces()

        isBusy = true
        var keepsInteractionOpen = false
        defer {
            clearWorkingFeedback()
            if !keepsInteractionOpen { isBusy = false }
        }
        statusIcons?.showWorking()
        beginWorkingFeedback()

        do {
            let selection = try await SelectionReader.read(settings: settings, frontApp: frontApp)
            let text = selection.text
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PromptError.noSelection
            }

            let options = buildRunOptions(for: mode)
            let customPrompt: String?
            let actionTitle: String
            let actionIconName: String
            let isPromptMode: Bool
            let usePersonal: Bool

            switch mode {
            case .correct:
                customPrompt = nil
                actionTitle = "Correct"
                actionIconName = ActionSymbol.name(for: .correct)
                isPromptMode = false
                usePersonal = settings.correctUsePersonalPreferences
            case .rewrite:
                customPrompt = nil
                actionTitle = "Rewrite"
                actionIconName = ActionSymbol.name(for: .rewrite)
                isPromptMode = false
                usePersonal = settings.rewriteUsePersonalPreferences
            case .prompt:
                customPrompt = nil
                actionTitle = "Run Prompt"
                actionIconName = ActionSymbol.name(for: .prompt)
                isPromptMode = true
                usePersonal = settings.promptUsePersonalPreferences
            case .custom(let action):
                customPrompt = action.prompt
                actionTitle = action.name
                actionIconName = ActionSymbol.name(for: .custom(action))
                isPromptMode = action.inputMode == .prompt
                usePersonal = action.usePersonalPreferences
            }

            let config = AiConfig.from(settings)
            let output = try await AiClient.shared.transform(
                text: text,
                mode: mode,
                customPrompt: customPrompt,
                options: options,
                config: config)

            if case .custom(let action) = mode {
                keepsInteractionOpen = try await routeCustomOutput(
                    output,
                    action: action,
                    selection: selection,
                    targetApp: frontApp,
                    anchorPoint: effectiveAnchor,
                    selectionRect: effectiveRect)
            } else if settings.previewResults || isPromptMode {
                await transitionToPreview()
                let prefersRawMarkdown = MarkdownParser.shouldPreferRawMarkdown(
                    userInstruction: isPromptMode ? selection.text : nil,
                    actionPrompt: customPrompt,
                    sourceText: selection.text)
                let session = buildResultSession(
                    initialResult: output,
                    actionTitle: actionTitle,
                    actionIconName: actionIconName,
                    originalSelection: selection,
                    showDiffEligible: !isPromptMode,
                    prefersRawMarkdown: prefersRawMarkdown,
                    canReplace: frontApp != nil,
                    replaceDisabledReason: frontApp == nil
                        ? "Original target app is unavailable — Copy is ready."
                        : nil,
                    targetApp: frontApp,
                    anchorPoint: effectiveAnchor,
                    selectionRect: effectiveRect,
                    followUpProvider: options.provider,
                    followUpModel: options.model,
                    followUpIsPrompt: isPromptMode,
                    followUpUsePersonal: usePersonal,
                    mode: mode,
                    actionName: actionTitle)
                presentResultSession(session)
                keepsInteractionOpen = true
            } else {
                let message = replaceMessage(mode: mode, actionName: nil)
                try await replace(
                    output,
                    snapshot: selection.clipboardSnapshot,
                    targetApp: frontApp,
                    sourceElement: selection.focusedElement,
                    message: message)
            }
        } catch is CancellationError {
            statusIcons?.restoreDefault()
        } catch {
            handleError(error, anchorPoint: effectiveAnchor, selectionRect: effectiveRect)
        }
    }

    func runAsk(
        targetApp: NSRunningApplication? = nil,
        anchorPoint: NSPoint? = nil,
        selectionRect: NSRect? = nil,
        menuBarAnchorView: NSView? = nil
    ) async {
        if isBusy, resultPopover.isIdleOverlay {
            resultPopover.cancelAndClose()
        }
        guard !isBusy else { return }

        let frontApp = targetApp ?? NSWorkspace.shared.frontmostApplication

        closeResultSurfaces()
        SelectionDotController.shared.hideToolbar()
        clearWorkingFeedback()
        hud.dismiss()

        let capturedSelection: Selection? = await captureOptionalAskSelection(frontApp: frontApp)
        let selectedText = capturedSelection?.text ?? ""
        let hasSelectedText = !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let effectiveAnchorView: NSView?
        let effectiveRect: NSRect?
        let effectiveAnchor: NSPoint

        if hasSelectedText {
            effectiveAnchorView = nil
            effectiveRect = selectionRect
                ?? SelectionDotController.shared.currentSelectionScreenRect(for: frontApp)
            effectiveAnchor = anchorPoint
                ?? SelectionDotController.shared.lastSelectionAnchor
                ?? NSEvent.mouseLocation
        } else if let menuBarAnchorView {
            effectiveAnchorView = menuBarAnchorView
            effectiveRect = nil
            if let win = menuBarAnchorView.window {
                let frameInScreen = win.convertToScreen(
                    menuBarAnchorView.convert(menuBarAnchorView.bounds, to: nil))
                effectiveAnchor = NSPoint(x: frameInScreen.midX, y: frameInScreen.minY)
            } else {
                effectiveAnchor = anchorPoint ?? NSEvent.mouseLocation
            }
        } else {
            effectiveAnchorView = nil
            effectiveRect = nil
            effectiveAnchor = anchorPoint ?? NSEvent.mouseLocation
        }

        let badge = Providers.formatProviderBadge(
            settings: settings,
            providerOverride: settings.promptRunProvider.isEmpty ? nil : settings.promptRunProvider,
            modelOverride: settings.promptRunModel.isEmpty ? nil : settings.promptRunModel)

        isBusy = true

        resultPopover.show(
            mode: .askInput(
                providerBadge: badge,
                selectedText: selectedText,
                onSubmit: { [weak self] instruction, includeSelection in
                    await self?.submitAsk(
                        instruction: instruction,
                        includeSelection: includeSelection,
                        capturedSelection: capturedSelection,
                        targetApp: frontApp,
                        anchorPoint: effectiveAnchor,
                        selectionRect: effectiveRect,
                        providerBadge: badge)
                },
                onCancel: { [weak self] in
                    self?.activeTask?.cancel()
                    self?.activeTask = nil
                    self?.statusIcons?.restoreDefault()
                    self?.isBusy = false
                }),
            anchorPoint: effectiveAnchor,
            selectionRect: effectiveRect,
            anchorView: effectiveAnchorView,
            startEnlarged: false)
    }

    private func captureOptionalAskSelection(frontApp: NSRunningApplication?) async -> Selection? {
        var sawExplicitEmptyAXSelection = false

        if let frontApp {
            let appEl = AXUIElementCreateApplication(frontApp.processIdentifier)
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
               let ref
            {
                let el = unsafeBitCast(ref, to: AXUIElement.self)
                if let text = AXElement.selectedText(of: el) {
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return Selection(text: text, clipboardSnapshot: nil, focusedElement: el)
                    }
                    sawExplicitEmptyAXSelection = true
                }
            }
        }
        if let el = AXElement.focusedElement(),
           let text = AXElement.selectedText(of: el)
        {
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return Selection(text: text, clipboardSnapshot: nil, focusedElement: el)
            }
            sawExplicitEmptyAXSelection = true
        }
        if sawExplicitEmptyAXSelection {
            return nil
        }
        if let frontApp, AXMenuAction.isCopyEnabled(in: frontApp) {
            return try? await SelectionReader.readViaExplicitCopy(
                settings: settings,
                frontApp: frontApp,
                allowClipboardFallback: false,
                timeout: 0.6)
        }
        return nil
    }

    private func submitAsk(
        instruction: String,
        includeSelection: Bool,
        capturedSelection: Selection?,
        targetApp: NSRunningApplication?,
        anchorPoint: NSPoint,
        selectionRect: NSRect?,
        providerBadge: String
    ) async {
        statusIcons?.showWorking()
        resultPopover.transition(to: .working(
            title: "Ask AI",
            status: "Asking \(providerBadge)…",
            providerBadge: providerBadge,
            onCancel: { [weak self] in
                self?.activeTask?.cancel()
                self?.activeTask = nil
                self?.statusIcons?.restoreDefault()
                self?.isBusy = false
            }))

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let effectiveText = includeSelection ? (capturedSelection?.text ?? "") : ""
                let hasContext = !effectiveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let options = RunOptions(
                    provider: settings.promptRunProvider,
                    model: settings.promptRunModel,
                    inputMode: .prompt,
                    usePersonalPreferences: settings.askUsePersonalPreferences,
                    inputLimit: settings.promptRunInputLimit,
                    outputLimit: settings.promptRunOutputLimit)

                let userMessage = hasContext
                    ? AskRequest.userMessage(context: effectiveText, instruction: instruction)
                    : instruction

                let output = try await AiClient.shared.transform(
                    text: userMessage,
                    mode: .prompt,
                    customPrompt: AskRequest.systemPrompt,
                    options: options,
                    config: AiConfig.from(settings))

                guard !Task.isCancelled else { return }
                self.statusIcons?.restoreDefault()

                let selectionForSession = Selection(
                    text: effectiveText,
                    clipboardSnapshot: includeSelection ? capturedSelection?.clipboardSnapshot : nil,
                    focusedElement: includeSelection ? capturedSelection?.focusedElement : nil)

                let canReplace = hasContext && targetApp != nil
                let prefersRawMarkdown = MarkdownParser.shouldPreferRawMarkdown(
                    userInstruction: instruction,
                    actionPrompt: nil,
                    sourceText: effectiveText)
                let session = self.buildResultSession(
                    initialResult: output,
                    actionTitle: "Ask AI",
                    actionIconName: "questionmark.bubble.fill",
                    originalSelection: selectionForSession,
                    showDiffEligible: false,
                    prefersRawMarkdown: prefersRawMarkdown,
                    canReplace: canReplace,
                    replaceDisabledReason: nil,
                    targetApp: targetApp,
                    anchorPoint: anchorPoint,
                    selectionRect: selectionRect,
                    followUpProvider: options.provider,
                    followUpModel: options.model,
                    followUpIsPrompt: true,
                    followUpUsePersonal: settings.askUsePersonalPreferences,
                    mode: .prompt,
                    actionName: "Ask AI")

                if self.settings.resultPopupMode == "workspace" {
                    self.resultPopover.close(notifyCancel: false)
                    self.openWorkspace(for: session)
                } else {
                    let enlarge = ResultSession.shouldAutoEnlarge(
                        session.currentText, modePreference: self.settings.resultPopupMode)
                    self.resultPopover.transition(
                        to: .result(
                            session: session,
                            onOpenWorkspace: { [weak self] s in self?.openWorkspace(for: s) }),
                        startEnlarged: enlarge)
                }
            } catch is CancellationError {
                self.statusIcons?.restoreDefault()
                self.isBusy = false
            } catch {
                self.statusIcons?.restoreDefault()
                self.resultPopover.transition(to: .error(
                    message: error.localizedDescription,
                    onOpenSettings: { SettingsWindowController.shared.show() },
                    onCopyError: { [weak self] msg in
                        ClipboardStore.write(msg)
                        self?.hud.show("Error copied", isError: false, duration: 1.4)
                    }))
                self.isBusy = false
            }
        }
        activeTask = task
        await task.value
    }

    func run(
        action reference: ActionReference,
        targetApp: NSRunningApplication? = nil,
        anchorPoint: NSPoint? = nil,
        selectionRect: NSRect? = nil
    ) {
        guard !isBusy else {
            hud.show("Finish the current action first", isError: true, duration: 2.5)
            return
        }
        guard let descriptor = ActionCatalog.descriptor(for: reference, settings: settings) else {
            hud.show("This action is no longer available", isError: true, duration: 2.5)
            return
        }
        if descriptor.isAsk {
            Task {
                await runAsk(
                    targetApp: targetApp,
                    anchorPoint: anchorPoint,
                    selectionRect: selectionRect)
            }
        } else if let mode = descriptor.mode {
            Task {
                await run(
                    mode: mode,
                    targetApp: targetApp,
                    anchorPoint: anchorPoint,
                    selectionRect: selectionRect)
            }
        }
    }

    func openActionPalette(
        forcePopup: Bool = false,
        targetApp explicitTarget: NSRunningApplication? = nil,
        context: SelectionContext? = nil,
        anchorToolbarRect: NSRect? = nil
    ) {
        if isBusy, resultPopover.isIdleOverlay {
            resultPopover.cancelAndClose()
        }
        guard !isBusy else { return }
        let targetApp = explicitTarget ?? NSWorkspace.shared.frontmostApplication
        let anchor = SelectionDotController.shared.lastSelectionAnchor ?? NSEvent.mouseLocation
        let selRect = SelectionDotController.shared.currentSelectionScreenRect(for: targetApp)
        if forcePopup || settings.actionPalettePosition != "disabled" {
            ActionPaletteController.shared.show(
                context: context,
                anchorToolbarRect: anchorToolbarRect,
                modeHandler: { [weak self] mode in
                    Task {
                        await self?.run(
                            mode: mode,
                            targetApp: targetApp,
                            anchorPoint: anchor,
                            selectionRect: selRect)
                    }
                },
                askHandler: { [weak self] in
                    Task {
                        await self?.runAsk(
                            targetApp: targetApp,
                            anchorPoint: anchor,
                            selectionRect: selRect)
                    }
                })
        } else {
            AppDelegate.shared?.statusItemController?.openMenu()
        }
    }

    // MARK: Custom action routing

    private func buildRunOptions(for mode: RunMode) -> RunOptions {
        switch mode {
        case .correct:
            return RunOptions(usePersonalPreferences: settings.correctUsePersonalPreferences)
        case .rewrite:
            return RunOptions(usePersonalPreferences: settings.rewriteUsePersonalPreferences)
        case .prompt:
            return RunOptions(
                provider: settings.promptRunProvider,
                model: settings.promptRunModel,
                inputMode: .prompt,
                usePersonalPreferences: settings.promptUsePersonalPreferences,
                inputLimit: settings.promptRunInputLimit,
                outputLimit: settings.promptRunOutputLimit)
        case .custom(let action):
            return RunOptions(
                provider: action.provider,
                model: action.model,
                inputMode: action.inputMode,
                usePersonalPreferences: action.usePersonalPreferences,
                inputLimit: action.inputLimit,
                outputLimit: action.outputLimit)
        }
    }

    private func routeCustomOutput(
        _ output: String,
        action: CustomAction,
        selection: Selection,
        targetApp: NSRunningApplication?,
        anchorPoint: NSPoint,
        selectionRect: NSRect?
    ) async throws -> Bool {
        switch action.outputBehavior {
        case .preview:
            await transitionToPreview()
            let prefersRawMarkdown = MarkdownParser.shouldPreferRawMarkdown(
                userInstruction: action.inputMode == .prompt ? selection.text : nil,
                actionPrompt: action.prompt,
                sourceText: selection.text)
            let session = buildResultSession(
                initialResult: output,
                actionTitle: action.name,
                actionIconName: ActionSymbol.name(for: .custom(action)),
                originalSelection: selection,
                showDiffEligible: action.inputMode != .prompt,
                prefersRawMarkdown: prefersRawMarkdown,
                canReplace: targetApp != nil,
                replaceDisabledReason: targetApp == nil
                    ? "Original target app is unavailable — Copy is ready."
                    : nil,
                targetApp: targetApp,
                anchorPoint: anchorPoint,
                selectionRect: selectionRect,
                followUpProvider: action.provider,
                followUpModel: action.model,
                followUpIsPrompt: action.inputMode == .prompt,
                followUpUsePersonal: action.usePersonalPreferences,
                mode: .custom(action),
                actionName: action.name)
            presentResultSession(session)
            return true
        case .replaceSelection:
            try await replace(
                output,
                snapshot: selection.clipboardSnapshot,
                targetApp: targetApp,
                sourceElement: selection.focusedElement,
                message: action.name)
        case .copyToClipboard:
            ClipboardStore.write(output)
            statusIcons?.showSuccess()
            feedback("Copied", error: false, duration: 1.5)
        case .insertBeforeSelection:
            try await replace(
                output + selection.text,
                snapshot: selection.clipboardSnapshot,
                targetApp: targetApp,
                sourceElement: selection.focusedElement,
                message: action.name)
        case .insertAfterSelection:
            try await replace(
                selection.text + output,
                snapshot: selection.clipboardSnapshot,
                targetApp: targetApp,
                sourceElement: selection.focusedElement,
                message: action.name)
        case .openInAsk:
            let badge = Providers.formatProviderBadge(
                settings: settings,
                providerOverride: action.provider.isEmpty ? nil : action.provider,
                modelOverride: action.model.isEmpty ? nil : action.model)
            let wrappedSelection = Selection(
                text: output,
                clipboardSnapshot: selection.clipboardSnapshot,
                focusedElement: selection.focusedElement)
            resultPopover.show(
                mode: .askInput(
                    providerBadge: badge,
                    selectedText: output,
                    onSubmit: { [weak self] instruction, includeSel in
                        await self?.submitAsk(
                            instruction: instruction,
                            includeSelection: includeSel,
                            capturedSelection: wrappedSelection,
                            targetApp: targetApp,
                            anchorPoint: anchorPoint,
                            selectionRect: selectionRect,
                            providerBadge: badge)
                    },
                    onCancel: { [weak self] in
                        self?.statusIcons?.restoreDefault()
                        self?.isBusy = false
                    }),
                anchorPoint: anchorPoint,
                selectionRect: selectionRect)
            return true
        }
        return false
    }

    // MARK: Result Session & Presentation

    private func buildResultSession(
        initialResult: String,
        actionTitle: String,
        actionIconName: String,
        originalSelection: Selection,
        showDiffEligible: Bool,
        prefersRawMarkdown: Bool = false,
        canReplace: Bool,
        replaceDisabledReason: String?,
        targetApp: NSRunningApplication?,
        anchorPoint: NSPoint,
        selectionRect: NSRect?,
        followUpProvider: String,
        followUpModel: String,
        followUpIsPrompt: Bool,
        followUpUsePersonal: Bool,
        mode: RunMode,
        actionName: String?
    ) -> ResultSession {
        let badge = Providers.formatProviderBadge(
            settings: settings,
            providerOverride: followUpProvider.isEmpty ? nil : followUpProvider,
            modelOverride: followUpModel.isEmpty ? nil : followUpModel)
        let originalText = showDiffEligible ? originalSelection.text : nil
        let showDiff = showDiffEligible && settings.previewShowChanges
        let originalForDiscuss = originalSelection.text

        return ResultSession(
            initialResult: initialResult,
            actionTitle: actionTitle,
            actionIconName: actionIconName,
            providerBadge: badge,
            originalText: originalText,
            showChanges: showDiff,
            prefersRawMarkdown: prefersRawMarkdown,
            canReplace: canReplace,
            replaceDisabledReason: replaceDisabledReason,
            anchorPoint: anchorPoint,
            selectionRect: selectionRect,
            onRefine: { [weak self] currentText, instruction in
                guard let self else { return currentText }
                let opts = RunOptions(
                    provider: followUpProvider,
                    model: followUpModel,
                    inputMode: followUpIsPrompt ? .prompt : .transform,
                    usePersonalPreferences: followUpUsePersonal)
                let promptText = "Refine the provided text according to this instruction.\n\nInstruction: \(instruction)"
                return try await AiClient.shared.transform(
                    text: currentText,
                    mode: followUpIsPrompt ? .prompt : .correct,
                    customPrompt: promptText,
                    options: opts,
                    config: AiConfig.from(self.settings))
            },
            onDiscuss: { [weak self] history in
                guard let self else { return "" }
                var transcript = ""
                if !originalForDiscuss.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    transcript += "Original selection:\n\(originalForDiscuss)\n\n"
                }
                for turn in history {
                    if let current = turn.currentResult, !current.isEmpty {
                        transcript += "Current result (revision \(turn.revision ?? 1)):\n\(current)\n\n"
                    }
                    transcript += (turn.role == .user ? "User: " : "Assistant: ") + turn.content + "\n"
                }
                let opts = RunOptions(
                    provider: followUpProvider,
                    model: followUpModel,
                    inputMode: .prompt,
                    usePersonalPreferences: followUpUsePersonal)
                return try await AiClient.shared.transform(
                    text: transcript,
                    mode: .prompt,
                    customPrompt: "Answer the latest user question about the selection and generated result concisely and helpfully.",
                    options: opts,
                    config: AiConfig.from(self.settings))
            },
            onReplace: { [weak self] finalText in
                guard let self else { return }
                self.resultWorkspace = nil
                Task { @MainActor in
                    do {
                        let message = self.replaceMessage(mode: mode, actionName: actionName)
                        try await self.replace(
                            finalText,
                            snapshot: originalSelection.clipboardSnapshot,
                            targetApp: targetApp,
                            sourceElement: originalSelection.focusedElement,
                            message: message)
                    } catch {
                        self.handleError(
                            error,
                            anchorPoint: anchorPoint,
                            selectionRect: selectionRect)
                    }
                    self.isBusy = false
                }
            },
            onCopy: { [weak self] finalText in
                guard let self else { return }
                ClipboardStore.write(finalText)
                self.resultWorkspace = nil
                self.statusIcons?.showSuccess()
                self.feedback("Copied to clipboard", error: false, duration: 1.5)
                self.isBusy = false
            },
            onCancel: { [weak self] in
                guard let self else { return }
                self.resultWorkspace = nil
                self.statusIcons?.restoreDefault()
                self.isBusy = false
            })
    }

    private func presentResultSession(_ session: ResultSession) {
        SelectionDotController.shared.hideToolbar()
        if settings.resultPopupMode == "workspace" {
            openWorkspace(for: session)
        } else {
            openCompactPopover(for: session)
        }
    }

    private func openCompactPopover(for session: ResultSession) {
        resultWorkspace?.closeSilently()
        resultWorkspace = nil
        let enlarge = ResultSession.shouldAutoEnlarge(
            session.currentText, modePreference: settings.resultPopupMode)
        resultPopover.show(
            mode: .result(
                session: session,
                onOpenWorkspace: { [weak self] s in self?.openWorkspace(for: s) }),
            anchorPoint: session.anchorPoint,
            selectionRect: session.selectionRect,
            startEnlarged: enlarge)
    }

    private func openWorkspace(for session: ResultSession) {
        resultPopover.close(notifyCancel: false)
        resultWorkspace?.closeSilently()
        let workspace = ResultWorkspaceController(
            session: session,
            onSwitchToCompact: { [weak self] s in
                self?.openCompactPopover(for: s)
            })
        resultWorkspace = workspace
        workspace.show()
    }

    private func closeResultSurfaces() {
        activeTask?.cancel()
        activeTask = nil
        resultPopover.close(notifyCancel: false)
        resultWorkspace?.closeSilently()
        resultWorkspace = nil
    }

    // MARK: Replacement

    private func replace(
        _ output: String,
        snapshot: ClipboardSnapshot?,
        targetApp: NSRunningApplication?,
        sourceElement: AXUIElement?,
        message: String
    ) async throws {
        _ = try await TextReplacer.replace(
            output,
            snapshot: snapshot,
            targetApp: targetApp,
            sourceElement: sourceElement)
        undoController.remember(app: NSWorkspace.shared.frontmostApplication ?? targetApp)
        statusIcons?.showSuccess()
        feedback(message, error: false, duration: 1.5)
    }

    private func replaceMessage(mode: RunMode, actionName: String?) -> String {
        if let actionName { return actionName }
        switch mode {
        case .rewrite: return "Rewritten"
        case .prompt: return "Generated"
        default: return "Corrected"
        }
    }

    // MARK: Errors & Feedback

    private func handleError(
        _ error: Error,
        anchorPoint: NSPoint,
        selectionRect: NSRect?
    ) {
        statusIcons?.restoreDefault()
        clearWorkingFeedback()
        SelectionDotController.shared.hideToolbar()
        let message: String
        switch error {
        case PromptError.noSelection:
            message = PromptError.noSelection.localizedDescription
        default:
            message = error.localizedDescription
        }
        resultPopover.show(
            mode: .error(
                message: message,
                onOpenSettings: { SettingsWindowController.shared.show() },
                onCopyError: { [weak self] txt in
                    ClipboardStore.write(txt)
                    self?.hud.show("Error copied", isError: false, duration: 1.4)
                }),
            anchorPoint: anchorPoint,
            selectionRect: selectionRect)
        isBusy = false
    }

    private func feedback(_ message: String, error: Bool, duration: TimeInterval) {
        workingFeedbackActive = false
        hud.show(message, isError: error, duration: duration)
    }

    private func beginWorkingFeedback() {
        workingFeedbackActive = true
        hud.show("Working…", isError: false, duration: 0)
    }

    private func transitionToPreview() async {
        statusIcons?.restoreDefault()
        guard hud.hasAnchoredSurface else {
            clearWorkingFeedback()
            return
        }
        feedback("Ready to review", error: false, duration: 0.5)
        try? await Task.sleep(nanoseconds: 200_000_000)
        clearWorkingFeedback()
    }

    private func clearWorkingFeedback() {
        guard workingFeedbackActive else { return }
        workingFeedbackActive = false
        hud.dismiss()
    }
}
