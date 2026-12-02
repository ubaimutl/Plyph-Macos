import AppKit
import SwiftUI

struct QuickActionsSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var editingProfile: AppActionProfile?
    @State private var showProfileEditor = false

    private static let scaleChoices: [(label: String, value: Double)] = [
        ("85%", 0.85),
        ("100% (Default)", 1.0),
        ("115%", 1.15),
        ("125%", 1.25),
        ("150%", 1.5),
    ]

    private static let feedbackPositionChoices: [(label: String, value: String)] = [
        ("Near mouse pointer", "near-pointer"),
        ("Top left", "top-left"),
        ("Top center", "top-center"),
        ("Top right", "top-right"),
        ("Center left", "center-left"),
        ("Center", "center"),
        ("Center right", "center-right"),
        ("Bottom left", "bottom-left"),
        ("Bottom center", "bottom-center"),
        ("Bottom right", "bottom-right"),
    ]

    var body: some View {
        SettingsPage(
            title: "Toolbar",
            subtitle: "Customize the floating Liquid Glass selection toolbar, pinned actions, and feedback HUD."
        ) {
            floatingToolbarSection
            pinnedActionsSection
            appProfilesSection
            feedbackSection
        }
        .sheet(isPresented: $showProfileEditor, onDismiss: { editingProfile = nil }) {
            AppProfileEditorSheet(profile: editingProfile)
                .environmentObject(settings)
        }
    }

    private var floatingToolbarSection: some View {
        SettingsSection(
            "Floating selection toolbar",
            subtitle: "Appears beside selected text without stealing focus from your app."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                SettingsToggleRow(
                    title: "Show floating selection toolbar",
                    subtitle: "Automatically appear after you select text in supported apps.",
                    isOn: $settings.selectionDotEnabled)

                Divider()

                SettingsPickerRow(
                    title: "Layout",
                    subtitle: "Start as an expandable Plyph button, a labeled bar, or an icon strip."
                ) {
                    Picker("Layout", selection: $settings.floatingToolbarLayout) {
                        Text("Expandable button").tag("button")
                        Text("Compact actions bar").tag("bar")
                        Text("Icon strip").tag("icons")
                    }
                    .pickerStyle(.menu)
                    .disabled(!settings.selectionDotEnabled)
                }

                Divider()

                SettingsPickerRow(
                    title: "Orientation",
                    subtitle: "Arrange quick actions in a horizontal row or a vertical icon strip."
                ) {
                    Picker("Orientation", selection: $settings.floatingToolbarOrientation) {
                        Text("Horizontal").tag("horizontal")
                        Text("Vertical").tag("vertical")
                    }
                    .pickerStyle(.segmented)
                    .disabled(!settings.selectionDotEnabled)
                }

                Divider()

                SettingsPickerRow(
                    title: "Placement",
                    subtitle: "Anchor beside the highlighted text or near the mouse cursor."
                ) {
                    Picker("Placement", selection: $settings.floatingToolbarPosition) {
                        Text("Beside selected text").tag("selection")
                        Text("Near mouse cursor").tag("cursor")
                    }
                    .pickerStyle(.menu)
                    .disabled(!settings.selectionDotEnabled)
                }

                Divider()

                SettingsPickerRow(
                    title: "Toolbar size",
                    subtitle: "Scale the floating toolbar and its icons."
                ) {
                    Picker("Size", selection: $settings.floatingToolbarScale) {
                        ForEach(Self.scaleChoices, id: \.value) { choice in
                            Text(choice.label).tag(choice.value)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(!settings.selectionDotEnabled)
                }
            }
        }
    }

    private var pinnedActionsSection: some View {
        SettingsSection(
            "Pinned quick actions",
            subtitle: "Up to four actions shown directly on the floating toolbar."
        ) {
            QuickActionListEditor(actions: Binding(
                get: { settings.quickActionConfiguration.actions },
                set: { settings.quickActionConfiguration = QuickActionConfiguration(actions: $0) }))
        }
    }

    private var appProfilesSection: some View {
        SettingsSection(
            "Application profiles",
            subtitle: "Give individual apps their own pinned Quick Actions arrangement."
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if settings.appActionProfiles.isEmpty {
                    Text("No app-specific profiles.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(settings.appActionProfiles) { profile in
                    HStack(spacing: 10) {
                        AppIdentityView(bundleIdentifier: profile.bundleIdentifier)
                        Spacer()
                        Text("\(profile.actions.count) actions")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button {
                            editingProfile = profile
                            showProfileEditor = true
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .help("Edit profile")
                        Button {
                            settings.removeProfile(
                                bundleIdentifier: profile.bundleIdentifier)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .help("Remove profile")
                    }
                    if profile.id != settings.appActionProfiles.last?.id {
                        Divider()
                    }
                }
                Divider()
                Button {
                    editingProfile = nil
                    showProfileEditor = true
                } label: {
                    Label("Add app profile", systemImage: "plus")
                }
                .plyphGlassButton(prominent: false)
            }
        }
    }

    private var feedbackSection: some View {
        SettingsSection(
            "Status feedback",
            subtitle: "Show working, replaced, and copied status indicators."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                SettingsToggleRow(
                    title: "Show action feedback",
                    subtitle: "Display progress in the originating toolbar or a Liquid Glass status pill.",
                    isOn: $settings.pointerFeedback)
                Divider()
                SettingsPickerRow(
                    title: "Status pill position",
                    subtitle: "Where to place the status pill when invoked from a shortcut or menu bar."
                ) {
                    Picker("Feedback position", selection: $settings.feedbackPosition) {
                        ForEach(Self.feedbackPositionChoices, id: \.value) { choice in
                            Text(choice.label).tag(choice.value)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(!settings.pointerFeedback)
                }
            }
        }
    }
}

struct QuickActionListEditor: View {
    @EnvironmentObject private var settings: SettingsStore
    @Binding var actions: [ActionReference]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, reference in
                HStack(spacing: 8) {
                    if let descriptor = ActionCatalog.descriptor(for: reference, settings: settings) {
                        Image(systemName: descriptor.iconName)
                            .foregroundStyle(.tint)
                            .frame(width: 16, height: 16)
                        Text(descriptor.name)
                    } else {
                        Image(systemName: "questionmark.square.dashed")
                        Text("Unavailable action")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { move(index, by: -1) } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(index == 0)
                    Button { move(index, by: 1) } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(index == actions.count - 1)
                    Button { actions.remove(at: index) } label: {
                        Image(systemName: "minus.circle")
                    }
                    .help("Remove from Quick Actions")
                }
                if index < actions.count - 1 { Divider() }
            }

            if actions.count < QuickActionConfiguration.maximumCount {
                Menu {
                    ForEach(availableDescriptors) { descriptor in
                        Button(descriptor.name) {
                            actions.append(descriptor.reference)
                            actions = QuickActionConfiguration.normalized(actions)
                        }
                    }
                } label: {
                    Label("Pin quick action", systemImage: "plus")
                }
                .disabled(availableDescriptors.isEmpty)
            }
            Text("Up to four actions appear on the toolbar. Everything else stays one click away in •••.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var availableDescriptors: [ActionDescriptor] {
        settings.availableActionDescriptors.filter { !actions.contains($0.reference) }
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard actions.indices.contains(index), actions.indices.contains(target) else { return }
        actions.swapAt(index, target)
    }
}

private struct AppProfileEditorSheet: View {
    let profile: AppActionProfile?
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var bundleIdentifier = ""
    @State private var actions: [ActionReference] = QuickActionConfiguration.default.actions

    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { app in
                guard let id = app.bundleIdentifier else { return false }
                return !id.isEmpty
                    && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(profile == nil ? "Add app profile" : "Edit app profile")
                .font(.headline)

            Picker("Running app", selection: $bundleIdentifier) {
                Text("Choose an app…").tag("")
                ForEach(runningApps, id: \.processIdentifier) { app in
                    Text(app.localizedName ?? app.bundleIdentifier ?? "Application")
                        .tag(app.bundleIdentifier ?? "")
                }
            }
            .pickerStyle(.menu)

            TextField("Bundle identifier", text: $bundleIdentifier)
                .textFieldStyle(.roundedBorder)

            QuickActionListEditor(actions: $actions)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(bundleIdentifier.trimmingCharacters(
                        in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 500)
        .onAppear {
            guard let profile else { return }
            bundleIdentifier = profile.bundleIdentifier
            actions = profile.actions
        }
    }

    private func save() {
        if let oldID = profile?.bundleIdentifier,
           oldID.caseInsensitiveCompare(bundleIdentifier) != .orderedSame {
            settings.removeProfile(bundleIdentifier: oldID)
        }
        settings.setProfile(AppActionProfile(
            bundleIdentifier: bundleIdentifier,
            actions: actions))
        dismiss()
    }
}

private struct AppIdentityView: View {
    let bundleIdentifier: String
    private var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let appURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
            } else {
                Image(systemName: "app.dashed")
                    .frame(width: 22, height: 22)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(appURL?.deletingPathExtension().lastPathComponent ?? bundleIdentifier)
                Text(bundleIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
