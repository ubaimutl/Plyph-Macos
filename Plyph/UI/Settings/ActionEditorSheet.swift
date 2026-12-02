import SwiftUI

struct ActionEditorSheet: View {
    let action: CustomAction?

    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var icon = ""
    @State private var showIconPicker = false
    @State private var inputMode: InputMode = .transform
    @State private var prompt = ""
    @State private var provider = ""
    @State private var model = ""
    @State private var usePersonalPreferences = true
    @State private var inputLimit = 0
    @State private var outputLimit = 0
    @State private var outputBehavior = ActionOutputBehavior.preview
    @State private var visibilityConditions: [ActionVisibilityCondition] = []
    @State private var enabled = true
    @State private var showDeleteConfirm = false
    @State private var hasEdited = false

    private var previewIconName: String {
        let trimmed = CustomAction.sanitizeIcon(icon)
        if !trimmed.isEmpty, ActionSymbol.isValidSymbol(trimmed) {
            return trimmed
        }
        if let action {
            var copy = action
            copy.icon = ""
            return copy.resolvedIconName
        }
        return "sparkles"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                PlyphIconBadge(systemName: previewIconName, color: .accentColor, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(action == nil ? "New Action" : "Edit Action")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Customize icon, prompt, model override, and visibility rules.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            Form {
                Section("Basics") {
                    TextField("Name", text: $name, prompt: Text("e.g. Make concise"))

                    LabeledContent("Icon") {
                        HStack(spacing: 10) {
                            Button {
                                showIconPicker.toggle()
                            } label: {
                                HStack(spacing: 8) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(Color.accentColor.opacity(0.14))
                                        Image(systemName: previewIconName)
                                            .font(.system(size: 13.5, weight: .medium))
                                            .imageScale(.medium)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    .frame(width: 24, height: 24)

                                    Text(icon.isEmpty ? "Choose Icon…" : icon)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                .padding(.trailing, 4)
                            }
                            .buttonStyle(.bordered)
                            .popover(isPresented: $showIconPicker, arrowEdge: .bottom) {
                                ActionIconPickerPopover(
                                    selectedIcon: $icon,
                                    defaultIconName: previewIconName,
                                    onDismiss: { showIconPicker = false })
                            }

                            if !icon.isEmpty {
                                Button("Reset") {
                                    icon = ""
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Picker("Input mode", selection: $inputMode) {
                        Text("Transform selected text").tag(InputMode.transform)
                        Text("Use selected text as prompt").tag(InputMode.prompt)
                    }
                    .pickerStyle(.menu)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(inputMode == .prompt
                                ? "System guidance (optional)"
                                : "Transformation prompt")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(inputMode == .prompt
                                ? "Selection is sent as the user instruction."
                                : "Selection is transformed using this prompt.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        TextEditor(text: $prompt)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(minHeight: 88, maxHeight: 150)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.04))
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.13), lineWidth: 0.75)
                            }
                    }

                    Toggle("Include personal context", isOn: $usePersonalPreferences)
                }

                Section("Model & Limits") {
                    Picker("Provider override", selection: $provider) {
                        Text("Use active provider").tag("")
                        ForEach(settings.allProviderChoices) { choice in
                            Text(choice.name).tag(choice.id)
                        }
                    }
                    .pickerStyle(.menu)

                    TextField("Model override", text: $model, prompt: Text("Optional"))
                        .disabled(provider.isEmpty)

                    TokenLimitPicker(
                        title: "Input limit",
                        subtitle:
                            "Stops before sending when the selected text is over this estimate.",
                        presets: TokenLimitPicker.inputPresets,
                        binding: $inputLimit)
                    TokenLimitPicker(
                        title: "Output limit",
                        subtitle: "Sets the maximum response length for this action.",
                        presets: TokenLimitPicker.outputPresets,
                        binding: $outputLimit)
                }

                Section("Output & Visibility") {
                    Picker("Output", selection: $outputBehavior) {
                        ForEach(ActionOutputBehavior.allCases, id: \.self) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    .pickerStyle(.menu)

                    VisibilityConditionsEditor(conditions: $visibilityConditions)

                    Toggle("Show in panel menu", isOn: $enabled)
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack(spacing: 10) {
                if action != nil {
                    Button("Delete", role: .destructive) {
                        showDeleteConfirm = true
                    }
                }

                if let message = validationMessage {
                    let isErrorState = hasEdited || action != nil
                    Label {
                        Text(message)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } icon: {
                        Image(systemName: isErrorState ? "exclamationmark.circle.fill" : "info.circle")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(isErrorState ? Color.red : Color.secondary)
                }

                Spacer(minLength: 8)

                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .plyphGlassButton(prominent: false)

                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .plyphGlassButton(prominent: true)
                    .disabled(validationMessage != nil)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 550, height: 620)
        .onAppear(perform: load)
        .onChange(of: name) { _ in hasEdited = true }
        .onChange(of: prompt) { _ in hasEdited = true }
        .confirmationDialog(
            "Delete this action?", isPresented: $showDeleteConfirm, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let action {
                    settings.customActions.removeAll { $0.id == action.id }
                }
                dismiss()
            }
        }
    }

    private var validationMessage: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            return "A name is required."
        }
        if inputMode == .transform
            && prompt.trimmingCharacters(in: .whitespaces).isEmpty
        {
            return "A transformation prompt is required."
        }
        if inputLimit < 0 || outputLimit < 0 {
            return "Limits must be positive numbers."
        }
        return nil
    }

    private func load() {
        guard let action else { return }
        name = action.name
        icon = action.icon
        inputMode = action.inputMode
        prompt = action.prompt
        provider = action.provider
        model = action.model
        usePersonalPreferences = action.usePersonalPreferences
        inputLimit = action.inputLimit
        outputLimit = action.outputLimit
        outputBehavior = action.outputBehavior
        visibilityConditions = action.visibilityConditions
        enabled = action.enabled
    }

    private func save() {
        var next = action ?? CustomAction(name: name, prompt: prompt, icon: icon)
        next.name = name.trimmingCharacters(in: .whitespaces)
        next.icon = CustomAction.sanitizeIcon(icon)
        next.prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        next.inputMode = inputMode
        next.provider = provider
        next.model = provider.isEmpty ? "" : model.trimmingCharacters(in: .whitespaces)
        next.usePersonalPreferences = usePersonalPreferences
        next.inputLimit = CustomAction.sanitizeLimit(inputLimit)
        next.outputLimit = CustomAction.sanitizeLimit(outputLimit)
        next.outputBehavior = outputBehavior
        next.visibilityConditions = visibilityConditions.filter { $0 != .always }
        next.enabled = enabled

        if let index = settings.customActions.firstIndex(where: { $0.id == next.id }) {
            settings.customActions[index] = next
        } else {
            settings.customActions.append(next)
        }
        dismiss()
    }
}

private struct ActionIconPickerPopover: View {
    @Binding var selectedIcon: String
    let defaultIconName: String
    let onDismiss: () -> Void

    @State private var searchText = ""
    @State private var selectedGroup: String? = nil

    private let columns = Array(repeating: GridItem(.fixed(38), spacing: 6), count: 7)

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var customTypedSymbol: String? {
        guard !trimmedSearch.isEmpty else { return nil }
        let candidate = trimmedSearch
        guard ActionSymbol.isValidSymbol(candidate) else { return nil }
        let alreadyListed = filteredSymbols.contains { $0.name == candidate }
        return alreadyListed ? nil : candidate
    }

    private var filteredSymbols: [ActionSymbol.SymbolChoice] {
        let source: [ActionSymbol.SymbolChoice]
        if let selectedGroup,
           let group = ActionSymbol.pickerGroups.first(where: { $0.title == selectedGroup })
        {
            source = group.symbols
        } else {
            source = ActionSymbol.allPickerSymbols
        }
        guard !trimmedSearch.isEmpty else { return source }
        let query = trimmedSearch.lowercased()
        return source.filter { choice in
            choice.name.lowercased().contains(query)
                || choice.label.lowercased().contains(query)
                || choice.keywords.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search or type SF Symbol name…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    categoryChip(title: "All", active: selectedGroup == nil) {
                        selectedGroup = nil
                    }
                    ForEach(ActionSymbol.pickerGroups) { group in
                        categoryChip(title: group.title, active: selectedGroup == group.title) {
                            selectedGroup = group.title
                        }
                    }
                }
            }

            if let customSymbol = customTypedSymbol {
                Button {
                    selectedIcon = customSymbol
                    onDismiss()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: customSymbol)
                            .font(.system(size: 15, weight: .medium))
                            .imageScale(.medium)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 24)
                        Text("Use macOS SF Symbol “\(customSymbol)”")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                    )
                }
                .buttonStyle(.plain)
            }

            ScrollView {
                if filteredSymbols.isEmpty && customTypedSymbol == nil {
                    VStack(spacing: 5) {
                        Image(systemName: "sparkle.magnifyingglass")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary)
                        Text("No matching macOS SF Symbols")
                            .font(.system(size: 12, weight: .medium))
                        Text("Try a keyword like “code” or an exact SF Symbol name.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 140)
                } else {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(filteredSymbols) { choice in
                            let isSelected = (selectedIcon.isEmpty ? defaultIconName : selectedIcon) == choice.name
                            Button {
                                selectedIcon = choice.name
                                onDismiss()
                            } label: {
                                Image(systemName: choice.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .imageScale(.medium)
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                    .frame(width: 36, height: 34)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.055))
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .plyphTooltip(choice.label, edge: .top)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .frame(height: 214)

            Divider()

            HStack {
                Button("Default Icon") {
                    selectedIcon = ""
                    onDismiss()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)

                Spacer()

                Button("Done", action: onDismiss)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 332)
    }

    private func categoryChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : Color.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(active ? Color.accentColor : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
    }
}
