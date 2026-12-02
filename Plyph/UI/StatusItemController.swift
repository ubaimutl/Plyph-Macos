import AppKit

@MainActor
final class StatusItemController {
    let item: NSStatusItem

    private var resetTask: Task<Void, Never>?

    private let defaultIcon: NSImage? = {
        guard let source = NSImage(named: "MenuBarIcon") else { return nil }
        let image = source.copy() as? NSImage ?? source
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()

    private let workingIcon: NSImage? = {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium, scale: .medium)
        guard let image = NSImage(systemSymbolName: "hourglass", accessibilityDescription: "Working")?
            .withSymbolConfiguration(config)
        else {
            return nil
        }
        image.isTemplate = true
        return image
    }()

    private let successIcon: NSImage? = {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium, scale: .medium)
        guard let image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Done")?
            .withSymbolConfiguration(config)
        else {
            return nil
        }
        image.isTemplate = true
        return image
    }()

    init(statusItem: NSStatusItem) {
        self.item = statusItem
        self.item.isVisible = true
        if let button = self.item.button {
            button.imageScaling = .scaleNone
            button.imagePosition = .imageOnly
            button.toolTip = "Plyph"
        }
        restoreDefault()
    }

    var button: NSStatusBarButton? { item.button }

    func showWorking() {
        cancelReset()
        setIcon(workingIcon)
    }

    func showSuccess() {
        cancelReset()
        setIcon(successIcon)
        resetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, !Task.isCancelled else { return }
            self.restoreDefault()
        }
    }

    func restoreDefault() {
        cancelReset()
        setIcon(defaultIcon)
        button?.toolTip = "Plyph"
    }

    func openMenu() {
        button?.performClick(nil)
    }

    private func setIcon(_ image: NSImage?) {
        if let image {
            button?.image = image
            button?.title = ""
            button?.imagePosition = .imageOnly
        } else {
            useTextFallback()
        }
    }

    private func useTextFallback() {
        button?.image = nil
        button?.imagePosition = .noImage
        button?.title = "P"
        button?.font = .systemFont(ofSize: 13, weight: .semibold)
    }

    private func cancelReset() {
        resetTask?.cancel()
        resetTask = nil
    }
}
