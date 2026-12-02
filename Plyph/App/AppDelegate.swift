import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?

    private(set) var statusItemController: StatusItemController?
    private(set) var runner: ActionRunner?
    private var menuBuilder: MenuBuilder?

    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        guard !Self.isRunningTests else { return }

        NSApp.setActivationPolicy(.accessory)
        SettingsStore.shared.applyAppAppearance()

        if let appIcon = NSImage(named: "AppBrandIcon") {
            NSApp.applicationIconImage = appIcon
        }

        let statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.squareLength)
        statusItem.isVisible = true
        let controller = StatusItemController(statusItem: statusItem)
        statusItemController = controller

        runner = ActionRunner(statusIcons: controller)

        let builder = MenuBuilder(appDelegate: self)
        menuBuilder = builder
        statusItem.menu = builder.menu

        HotkeyManager.shared.refresh()
        HotkeyManager.shared.onHotKey = { [weak self] identifier in
            guard let self else { return }
            switch identifier {
            case .ask:
                Task { await self.runner?.runAsk() }
            case .correct:
                Task { await self.runner?.run(mode: .correct) }
            case .rewrite:
                Task { await self.runner?.run(mode: .rewrite) }
            case .actions:
                self.runner?.openActionPalette()
            }
        }

        observeShortcutChanges()

        runner?.undoController.onStateChange = {}

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            _ = AXAccess.promptIfNeeded()
            self.applySelectionDotSetting()
        }
    }

    @MainActor func applySelectionDotSetting() {
        if SettingsStore.shared.selectionDotEnabled {
            SelectionDotController.shared.shouldSuppressToolbar = { [weak self] in
                guard let self else { return false }
                return self.runner?.hasActiveOverlay == true
                    || ActionPaletteController.shared.isOpen
            }
            SelectionDotController.shared.start(
                onAction: { [weak self] reference, targetApp, anchor, selectionRect in
                    self?.runner?.run(
                        action: reference,
                        targetApp: targetApp,
                        anchorPoint: anchor,
                        selectionRect: selectionRect)
                },
                onMore: { [weak self] targetApp, context, toolbarRect in
                    self?.runner?.openActionPalette(
                        forcePopup: true,
                        targetApp: targetApp,
                        context: context,
                        anchorToolbarRect: toolbarRect)
                })
        } else {
            SelectionDotController.shared.stop()
        }
    }

    private var shortcutObserver: NSObjectProtocol?
    private var hotkeyManagerRefreshDebounce: Task<Void, Never>?

    private func observeShortcutChanges() {
        guard shortcutObserver == nil else { return }
        shortcutObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.hotkeyManagerRefreshDebounce?.cancel()
            self.hotkeyManagerRefreshDebounce = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self, !Task.isCancelled else { return }
                HotkeyManager.shared.refresh()
                self.applySelectionDotSetting()
                self.hotkeyManagerRefreshDebounce = nil
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        runner?.undoController.clear()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
