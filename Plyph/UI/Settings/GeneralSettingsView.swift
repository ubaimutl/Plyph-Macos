import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct GeneralSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var accessibilityTrusted = AXAccess.isTrusted
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginError: String?

    var body: some View {
        SettingsPage(
            title: "General",
            subtitle: "Customize Plyph’s appearance, result popover, and capture behavior."
        ) {
            if !accessibilityTrusted {
                accessibilityNotice
            }
            appearanceGroup
            resultsGroup
            captureAndStartupGroup
            diagnosticsGroup
        }
        .onAppear {
            accessibilityTrusted = AXAccess.isTrusted
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = AXAccess.isTrusted
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private var accessibilityNotice: some View {
        HStack(alignment: .center, spacing: 12) {
            PlyphIconBadge(systemName: "exclamationmark.triangle.fill", color: .orange, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("Accessibility permission required")
                    .font(.headline)
                Text(
                    "Plyph needs Accessibility to read and replace selected text. "
                        + "Grant access in Privacy & Security settings, then reopen Plyph.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open System Settings") {
                AXAccess.openSystemSettings()
            }
            .plyphGlassButton(prominent: true)
            .controlSize(.small)
        }
        .padding(16)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.55), lineWidth: 1)
        }
    }

    private var appearanceGroup: some View {
        SettingsSection("Appearance") {
            VStack(alignment: .leading, spacing: 12) {
                SettingsPickerRow(
                    title: "Theme",
                    subtitle: "Match macOS appearance or force light or dark mode."
                ) {
                    Picker("Theme", selection: $settings.appTheme) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }
                Divider()
                SettingsPickerRow(
                    title: "Popup surface",
                    subtitle: "Use translucent Liquid Glass or a solid opaque background for result popups."
                ) {
                    Picker("Popup surface", selection: $settings.resultPopupAppearance) {
                        Text("Liquid Glass").tag("system")
                        Text("Solid").tag("solid")
                    }
                    .pickerStyle(.menu)
                }
            }
        }
    }

    private var resultsGroup: some View {
        SettingsSection(
            "Result Popover & Output",
            subtitle: "Control how generated text is reviewed, compared, and formatted."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                SettingsToggleRow(
                    title: "Preview before replacing",
                    subtitle: "Review, edit, refine, discuss, or copy generated text before replacing.",
                    isOn: $settings.previewResults)
                Divider()
                SettingsPickerRow(
                    title: "Result presentation",
                    subtitle: "Show a Look Up-style popover beside selected text or open the full workspace."
                ) {
                    Picker("Presentation", selection: $settings.resultPopupMode) {
                        Text("Auto (smart sizing)").tag("auto")
                        Text("Compact popover").tag("compact")
                        Text("Full workspace window").tag("workspace")
                    }
                    .pickerStyle(.menu)
                    .disabled(!settings.previewResults)
                }
                Divider()
                SettingsToggleRow(
                    title: "Show inline changes by default",
                    subtitle: "Highlight additions and removals when reviewing transformations.",
                    isOn: $settings.previewShowChanges,
                    disabled: !settings.previewResults)
                Divider()
                SettingsToggleRow(
                    title: "Dismiss result popover on outside click",
                    subtitle: "Close unpinned result popovers when clicking in another window.",
                    isOn: $settings.resultPopupDismissOnOutsideClick)
                Divider()
                SettingsToggleRow(
                    title: "Prefer plain text output",
                    subtitle: "Ask the AI to avoid unsolicited Markdown headings, bolding, or code fences.",
                    isOn: $settings.preferPlainText)
            }
        }
    }

    private var captureAndStartupGroup: some View {
        SettingsSection("Capture & Startup") {
            VStack(alignment: .leading, spacing: 12) {
                SettingsToggleRow(
                    title: "Launch Plyph at login",
                    subtitle: "Start Plyph automatically in the menu bar when you sign in to macOS.",
                    isOn: Binding(
                        get: { launchAtLogin },
                        set: { toggleLaunchAtLogin($0) }))
                if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Divider()
                SettingsToggleRow(
                    title: "Use clipboard as a fallback",
                    subtitle: "Use previously copied text when Plyph cannot read a selection directly.",
                    isOn: $settings.clipboardFallback)
            }
        }
    }

    private var diagnosticsGroup: some View {
        SettingsSection(
            "Diagnostics",
            subtitle: "Troubleshooting logs are stored locally on this Mac."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                SettingsToggleRow(
                    title: "Enable debug logging",
                    subtitle: "Write diagnostic metadata to ~/Library/Logs/Plyph/debug.log.",
                    isOn: $settings.enableDebugLogging)
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Logs folder")
                        Text("~/Library/Logs/Plyph")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open in Finder") {
                        let logsURL = FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent("Library/Logs/Plyph", isDirectory: true)
                        try? FileManager.default.createDirectory(
                            at: logsURL, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(logsURL)
                    }
                    .plyphGlassButton(prominent: false)
                    .controlSize(.small)
                }
            }
        }
    }

    private func toggleLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLoginError = "Could not update Login Items: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

struct ShortcutSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        SettingsPage(
            title: "Shortcuts",
            subtitle: "Trigger Ask, transformations, or the searchable command palette from any app."
        ) {
            SettingsSection("Global shortcuts") {
                VStack(alignment: .leading, spacing: 10) {
                    ShortcutRow(title: "Ask AI", binding: Binding(
                        get: { settings.askShortcut },
                        set: { settings.askShortcut = $0 }))
                    Divider()
                    ShortcutRow(title: "Correct selected text", binding: Binding(
                        get: { settings.correctShortcut },
                        set: { settings.correctShortcut = $0 }))
                    Divider()
                    ShortcutRow(title: "Rewrite selected text", binding: Binding(
                        get: { settings.rewriteShortcut },
                        set: { settings.rewriteShortcut = $0 }))
                    Divider()
                    ShortcutRow(title: "Open actions palette", binding: Binding(
                        get: { settings.actionsShortcut },
                        set: { settings.actionsShortcut = $0 }))
                }
            }

            SettingsSection(
                "Action palette",
                subtitle: "Choose where the Open Actions shortcut displays its searchable menu."
            ) {
                Picker("Position", selection: $settings.actionPalettePosition) {
                    Text("Near pointer").tag("near-pointer")
                    Text("Center of active screen").tag("monitor-center")
                    Text("Open menu bar menu instead").tag("disabled")
                }
                .pickerStyle(.radioGroup)
            }
        }
    }
}

struct ApplicationsSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var showRunningPicker = false

    var body: some View {
        SettingsPage(
            title: "Applications",
            subtitle: "Control where the floating selection toolbar is allowed to appear."
        ) {
            SettingsSection(
                "Excluded applications",
                subtitle: "Plyph never shows its floating selection toolbar in these apps."
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    if settings.excludedAppIdentifierList.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "app.badge.checkmark")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("No applications excluded")
                                .fontWeight(.medium)
                            Text("The selection toolbar can appear in any supported app.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 96)
                    } else {
                        ForEach(settings.excludedAppIdentifierList, id: \.self) { identifier in
                            ExcludedAppRow(bundleIdentifier: identifier) {
                                settings.includeApp(bundleIdentifier: identifier)
                            }
                            if identifier != settings.excludedAppIdentifierList.last {
                                Divider().padding(.leading, 34)
                            }
                        }
                    }

                    Divider()
                    HStack(spacing: 10) {
                        Button {
                            showRunningPicker = true
                        } label: {
                            Label("Choose Running App…", systemImage: "macwindow")
                        }
                        .plyphGlassButton(prominent: false)

                        Button(action: chooseApplicationsToExclude) {
                            Label("Browse Applications…", systemImage: "plus")
                        }
                        .plyphGlassButton(prominent: false)
                    }
                }
            }
        }
        .sheet(isPresented: $showRunningPicker) {
            RunningAppExclusionSheet()
                .environmentObject(settings)
        }
    }

    private func chooseApplicationsToExclude() {
        let panel = NSOpenPanel()
        panel.title = "Choose Applications to Exclude"
        panel.prompt = "Exclude"
        panel.message = "Plyph will not show its selection toolbar in the selected apps."
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.begin { response in
            guard response == .OK else { return }
            for url in panel.urls {
                if let identifier = Bundle(url: url)?.bundleIdentifier {
                    settings.excludeApp(bundleIdentifier: identifier)
                }
            }
        }
    }
}

private struct RunningAppExclusionSheet: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var candidates: [NSRunningApplication] {
        let excluded = Set(settings.excludedAppIdentifierList)
        return NSWorkspace.shared.runningApplications
            .filter { app in
                guard app.activationPolicy == .regular,
                      let id = app.bundleIdentifier, !id.isEmpty,
                      app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                      !excluded.contains(id.lowercased())
                else { return false }
                if search.trimmingCharacters(in: .whitespaces).isEmpty { return true }
                return (app.localizedName ?? "").localizedCaseInsensitiveContains(search)
                    || id.localizedCaseInsensitiveContains(search)
            }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a running app")
                .font(.headline)
            TextField("Search running apps…", text: $search)
                .textFieldStyle(.roundedBorder)

            List(candidates, id: \.processIdentifier) { app in
                HStack(spacing: 10) {
                    if let icon = app.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 22, height: 22)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.localizedName ?? "App")
                        Text(app.bundleIdentifier ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Exclude") {
                        if let id = app.bundleIdentifier {
                            settings.excludeApp(bundleIdentifier: id)
                        }
                    }
                    .controlSize(.small)
                }
            }
            .frame(height: 260)

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

private struct ExcludedAppRow: View {
    let bundleIdentifier: String
    let remove: () -> Void

    private var applicationURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    private var displayName: String {
        guard let url = applicationURL else { return bundleIdentifier }
        return (Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
    }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let url = applicationURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "app.dashed")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(displayName)
                Text(bundleIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button(action: remove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove from excluded apps")
        }
        .padding(.vertical, 5)
    }
}

struct ShortcutRow: View {
    let title: String
    @Binding var binding: HotKeyCombo

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            ShortcutRecorderField(combo: $binding)
                .frame(width: 150, height: 26)
        }
    }
}
