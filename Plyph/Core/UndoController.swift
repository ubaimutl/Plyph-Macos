import AppKit
import Foundation

@MainActor
final class UndoController: ObservableObject {
    struct Replacement {
        let appName: String
        let bundleIdentifier: String?
        let processIdentifier: pid_t
    }

    @Published private(set) var pending: Replacement?

    private var clearTask: Task<Void, Never>?
    var onStateChange: (() -> Void)?

    func remember(app: NSRunningApplication?) {
        clearTask?.cancel()
        pending = Replacement(
            appName: app?.localizedName ?? "the original app",
            bundleIdentifier: app?.bundleIdentifier,
            processIdentifier: app?.processIdentifier ?? 0)
        onStateChange?()
        clearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.clear()
        }
    }

    func perform(frontmost: NSRunningApplication?) async -> String? {
        guard let pending else { return nil }
        if let bundleIdentifier = pending.bundleIdentifier,
            frontmost?.bundleIdentifier != bundleIdentifier
        {
            return PromptError.returnToOriginalApp.localizedDescription
        }
        clear()
        await TextReplacer.sendUndo(to: frontmost)
        return nil
    }

    func clear() {
        guard pending != nil else { return }
        clearTask?.cancel()
        clearTask = nil
        pending = nil
        onStateChange?()
    }
}
