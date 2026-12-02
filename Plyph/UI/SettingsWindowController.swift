import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?

    func show() {
        NSApp.setActivationPolicy(.regular)

        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
                styleMask: [.titled, .closable, .miniaturizable, .resizable,
                            .unifiedTitleAndToolbar, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "Plyph Settings"
            window.subtitle = ""
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.minSize = NSSize(width: 800, height: 560)
            window.isReleasedWhenClosed = false
            window.delegate = self
            let restoredFrame = window.setFrameUsingName("PlyphSettingsWindow")
            window.setFrameAutosaveName("PlyphSettingsWindow")
            if !restoredFrame { window.center() }
            window.contentView = NSHostingView(
                rootView: SettingsRootView().environmentObject(SettingsStore.shared))
            self.window = window
        }

        guard let window else { return }
        SettingsStore.shared.applyAppAppearance()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async {
            let hasVisibleRegularWindow = NSApp.windows.contains { candidate in
                candidate.isVisible
                    && !(candidate is NSPanel)
                    && candidate.styleMask.contains(.titled)
            }
            if !hasVisibleRegularWindow {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

private enum SettingsDestination: String, CaseIterable, Hashable, Identifiable {
    case general
    case toolbar
    case providers
    case shortcuts
    case myActions
    case library
    case personalization
    case applications

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .toolbar: return "Toolbar"
        case .providers: return "AI Providers"
        case .shortcuts: return "Shortcuts"
        case .myActions: return "My Actions"
        case .library: return "Action Library"
        case .personalization: return "Personalization"
        case .applications: return "Applications"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .toolbar: return "menubar.dock.rectangle"
        case .providers: return "cpu.fill"
        case .shortcuts: return "command"
        case .myActions: return "slider.horizontal.3"
        case .library: return "square.grid.2x2.fill"
        case .personalization: return "person.text.rectangle.fill"
        case .applications: return "app.badge.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .general: return .gray
        case .toolbar: return .blue
        case .providers: return .purple
        case .shortcuts: return .orange
        case .myActions: return .indigo
        case .library: return .teal
        case .personalization: return .pink
        case .applications: return .green
        }
    }
}

struct SettingsRootView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var selection: SettingsDestination? = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                HStack(spacing: 10) {
                    PlyphMarkView(size: 20, useAccent: true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Plyph")
                            .font(.system(size: 14, weight: .bold))
                        Text(Providers.formatProviderBadge(settings: settings))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 6)
                .listRowSeparator(.hidden)

                Section("Workspace") {
                    destinationRow(.general)
                    destinationRow(.toolbar)
                    destinationRow(.providers)
                    destinationRow(.shortcuts)
                }
                Section("Actions") {
                    destinationRow(.myActions)
                    destinationRow(.library)
                }
                Section("Intelligence") {
                    destinationRow(.personalization)
                    destinationRow(.applications)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 224, max: 256)
        } detail: {
            detailView
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 800, minHeight: 560)
    }

    private func destinationRow(_ destination: SettingsDestination) -> some View {
        HStack(spacing: 9) {
            PlyphIconBadge(systemName: destination.icon, color: destination.badgeColor, size: 22)
            Text(destination.title)
                .font(.system(size: 13))
        }
        .tag(destination)
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection ?? .general {
        case .general:
            GeneralSettingsView()
        case .toolbar:
            QuickActionsSettingsView()
        case .providers:
            ProviderSettingsView()
        case .shortcuts:
            ShortcutSettingsView()
        case .myActions:
            ActionsSettingsView(page: .myActions)
        case .library:
            ActionsSettingsView(page: .library)
        case .personalization:
            PromptsSettingsView()
        case .applications:
            ApplicationsSettingsView()
        }
    }
}
