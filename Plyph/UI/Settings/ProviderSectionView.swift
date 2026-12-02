import AppKit
import SwiftUI

struct ProviderSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var editingCustomProvider: CustomProviderProfile?
    @State private var presetDraft: (name: String, url: String, defaultModel: String)?
    @State private var showProviderEditor = false
    @State private var deleteError: String?

    var body: some View {
        SettingsPage(
            title: "AI Providers",
            subtitle: "Connect a cloud API, sign in with your ChatGPT account, or run a local model."
        ) {
            SettingsSection("Active provider") {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsPickerRow(title: "Default AI provider") {
                        Picker("Provider", selection: $settings.provider) {
                            ForEach(settings.allProviderChoices) { choice in
                                Text(choice.name).tag(choice.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    Divider()
                    ProviderSectionView(
                        providerID: settings.provider,
                        onEditCustomProvider: { profile in
                            presetDraft = nil
                            editingCustomProvider = profile
                            showProviderEditor = true
                        })
                }
            }

            savedCustomProvidersSection
        }
        .sheet(isPresented: $showProviderEditor, onDismiss: {
            editingCustomProvider = nil
            presetDraft = nil
        }) {
            CustomProviderEditorSheet(
                existing: editingCustomProvider,
                preset: presetDraft)
                .environmentObject(settings)
        }
    }

    private var savedCustomProvidersSection: some View {
        SettingsSection(
            "Saved OpenAI-Compatible Providers",
            subtitle: "Add LM Studio, Mistral, DeepSeek, or any custom OpenAI-compatible endpoint."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if settings.customProviders.isEmpty {
                    Text("No custom endpoints saved yet. Add a preset or enter your own base URL.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(settings.customProviders) { profile in
                        HStack(spacing: 10) {
                            Image(systemName: "server.rack")
                                .foregroundStyle(.tint)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .fontWeight(.medium)
                                Text("\(profile.url) · \(profile.model.isEmpty ? "No default model" : profile.model)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button {
                                presetDraft = nil
                                editingCustomProvider = profile
                                showProviderEditor = true
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .help("Edit connection")

                            Button {
                                do {
                                    deleteError = nil
                                    try settings.removeCustomProvider(id: profile.id)
                                } catch {
                                    deleteError = error.localizedDescription
                                }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .help("Remove provider")
                        }
                        if profile.id != settings.customProviders.last?.id {
                            Divider()
                        }
                    }
                }

                if let deleteError {
                    Text(deleteError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Divider()

                HStack(spacing: 10) {
                    Menu {
                        ForEach(CustomProviderProfile.presets, id: \.name) { preset in
                            Button(preset.name) {
                                editingCustomProvider = nil
                                presetDraft = preset
                                showProviderEditor = true
                            }
                        }
                        Divider()
                        Button("Custom OpenAI-Compatible Endpoint…") {
                            editingCustomProvider = nil
                            presetDraft = nil
                            showProviderEditor = true
                        }
                    } label: {
                        Label("Add Provider", systemImage: "plus")
                    }
                }
            }
        }
    }
}

struct ProviderSectionView: View {
    let providerID: String
    var onEditCustomProvider: ((CustomProviderProfile) -> Void)? = nil

    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let custom = settings.customProvider(for: providerID) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(custom.name)
                            .fontWeight(.medium)
                        Text("Endpoint: \(custom.url)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let onEditCustomProvider {
                        Button("Edit Connection") {
                            onEditCustomProvider(custom)
                        }
                        .plyphGlassButton(prominent: false)
                        .controlSize(.small)
                    }
                }
                ModelPickerView(providerID: providerID)
            } else {
                let info = Providers.info(for: providerID) ?? Providers.all[0]
                if providerID == ProviderID.chatgpt.rawValue {
                    ChatGptAccountSection()
                } else if providerID == ProviderID.ollama.rawValue {
                    OllamaSection()
                } else if providerID == ProviderID.cloudflare.rawValue {
                    CloudflareSection()
                } else if info.requiresKey {
                    CredentialField(providerID: providerID, label: info.credentialLabel)
                }

                if let note = info.freeUsageNote {
                    Label(note, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ModelPickerView(providerID: providerID)

                if providerID == ProviderID.chatgpt.rawValue {
                    Divider()
                    SettingsPickerRow(
                        title: "Thinking effort",
                        subtitle: "Optional reasoning depth for ChatGPT models."
                    ) {
                        Picker("Thinking effort", selection: $settings.chatGptThinkingEffort) {
                            Text("Auto").tag("auto")
                            Text("Low").tag("low")
                            Text("Medium").tag("medium")
                            Text("High").tag("high")
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Label(
                    "Larger models may use provider allowances faster or incur charges, depending on your account.",
                    systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - ChatGPT Account OAuth Section

private struct ChatGptAccountSection: View {
    @EnvironmentObject private var settings: SettingsStore
    @State private var accounts: [ChatGptAccountSummary] = []
    @State private var isBusy = false
    @State private var statusMessage: String?
    @State private var isError = false

    private var selectedAccount: ChatGptAccountSummary? {
        accounts.first { $0.id == settings.chatGptAccountID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !accounts.isEmpty {
                SettingsPickerRow(title: "Connected account") {
                    Picker("Account", selection: $settings.chatGptAccountID) {
                        ForEach(accounts) { account in
                            Text(account.label).tag(account.id)
                        }
                    }
                    .pickerStyle(.menu)
                }

                if let account = selectedAccount {
                    HStack(spacing: 6) {
                        Image(systemName: account.connected && account.authorized
                            ? "checkmark.circle.fill"
                            : "exclamationmark.triangle.fill")
                            .foregroundStyle(account.connected && account.authorized ? .green : .orange)
                        Text(account.connected && account.authorized
                            ? "Connected and authorized for plan usage"
                            : "Reconnect and approve plan usage to send requests")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    signIn(reconnectingID: selectedAccount?.connected == false ? selectedAccount?.id : nil)
                } label: {
                    if isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(
                            accounts.isEmpty ? "Continue with ChatGPT" : "Add Account",
                            systemImage: "person.badge.key.fill")
                    }
                }
                .plyphGlassButton(prominent: accounts.isEmpty)
                .disabled(isBusy)

                if let account = selectedAccount {
                    Button("Manage Usage") {
                        NSWorkspace.shared.open(ChatGptClient.usageSettingsURL)
                    }
                    .plyphGlassButton(prominent: false)

                    Button("Sign Out", role: .destructive) {
                        signOut(accountID: account.id)
                    }
                    .plyphGlassButton(prominent: false)
                    .disabled(isBusy)
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(isError ? .red : .secondary)
            }
        }
        .task { await reloadAccounts() }
    }

    private func reloadAccounts() async {
        do {
            let list = try await ChatGptClient.shared.accounts()
            await MainActor.run {
                accounts = list
                if settings.chatGptAccountID.isEmpty || !list.contains(where: { $0.id == settings.chatGptAccountID }) {
                    settings.chatGptAccountID = list.first?.id ?? ""
                }
            }
        } catch {
            await MainActor.run {
                statusMessage = error.localizedDescription
                isError = true
            }
        }
    }

    private func signIn(reconnectingID: String?) {
        isBusy = true
        isError = false
        statusMessage = "Complete sign-in in your browser…"
        Task {
            do {
                let res = try await ChatGptClient.shared.signIn(clientID: reconnectingID)
                let list = try await ChatGptClient.shared.accounts()
                await MainActor.run {
                    accounts = list
                    settings.chatGptAccountID = res.id
                    isBusy = false
                    isError = !res.authorized
                    statusMessage = res.authorized
                        ? "ChatGPT account connected. Refresh models below to pick a model."
                        : "Connected, but plan access was not granted."
                }
            } catch {
                await MainActor.run {
                    isBusy = false
                    isError = true
                    statusMessage = error.localizedDescription
                }
            }
        }
    }

    private func signOut(accountID: String) {
        isBusy = true
        isError = false
        Task {
            do {
                _ = try await ChatGptClient.shared.signOut(accountID: accountID)
                let list = try await ChatGptClient.shared.accounts()
                await MainActor.run {
                    accounts = list
                    settings.chatGptAccountID = list.first?.id ?? ""
                    isBusy = false
                    statusMessage = "Signed out of ChatGPT."
                }
            } catch {
                await MainActor.run {
                    isBusy = false
                    isError = true
                    statusMessage = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Ollama

struct OllamaSection: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SingleLineField("Address", text: $settings.ollamaURL)
            Text("Runs locally on your Mac or LAN (default http://127.0.0.1:11434).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Cloudflare

struct CloudflareSection: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                SingleLineField("Account ID", text: $settings.cloudflareAccountID)
                Text("Required for Cloudflare Workers AI requests.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            CredentialField(
                providerID: ProviderID.cloudflare.rawValue, label: "API token")
        }
    }
}

// MARK: - Credential field (Keychain-backed)

struct CredentialField: View {
    let providerID: String
    let label: String

    @EnvironmentObject private var settings: SettingsStore
    @State private var draft = ""
    @State private var status: Status = .loading

    enum Status {
        case loading
        case saved
        case empty
        case error(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SingleLineField(label, text: $draft, secure: true, onCommit: save)
            HStack(spacing: 6) {
                switch status {
                case .loading:
                    ProgressView().controlSize(.small)
                    Text("Loading from Keychain…").font(.caption).foregroundStyle(.secondary)
                case .saved:
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Stored securely in the Keychain")
                        .font(.caption).foregroundStyle(.secondary)
                case .empty:
                    Image(systemName: "key")
                    Text("No \(label) saved").font(.caption).foregroundStyle(.secondary)
                case .error(let message):
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Press ⏎ to save. Values are stored in the macOS Keychain, never in plain files.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .task { await load() }
        .onChange(of: providerID) { _ in
            status = .loading
            Task { await load() }
        }
    }

    private func load() async {
        do {
            let stored = try KeychainStore.read(provider: providerID)
            draft = stored
            status = stored.isEmpty ? .empty : .saved
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    private func save() {
        Task {
            do {
                try KeychainStore.write(draft, provider: providerID)
                status = draft.trimmingCharacters(in: .whitespaces).isEmpty ? .empty : .saved
                _ = settings
            } catch {
                status = .error(error.localizedDescription)
            }
        }
    }
}

// MARK: - Model picker

struct ModelPickerView: View {
    let providerID: String

    @EnvironmentObject private var settings: SettingsStore
    @State private var options: [ModelOption] = []
    @State private var statusText = ""
    @State private var isRefreshing = false
    @State private var showCustomSheet = false
    @State private var customDraft = ""

    private var currentModel: String {
        settings.model(for: providerID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Picker("Model", selection: Binding(
                    get: { currentModel },
                    set: { settings.setModel($0, for: providerID) }
                )) {
                    if currentModel.isEmpty {
                        Text("Choose a model").tag("")
                    }
                    ForEach(options) { option in
                        Text(displayName(option)).tag(option.id)
                    }
                    if !currentModel.isEmpty,
                        !options.contains(where: { $0.id == currentModel })
                    {
                        Text(currentModel).tag(currentModel)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()

                Button(action: refresh) {
                    if isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .help("Refresh models")

                Button(action: openCustom) {
                    Image(systemName: "pencil")
                }
                .help("Enter a custom model")
            }

            if !statusText.isEmpty {
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            options = ModelCatalog.pickerOptions(
                provider: providerID, current: currentModel)
        }
        .onChange(of: providerID) { _ in
            options = ModelCatalog.pickerOptions(
                provider: providerID, current: settings.model(for: providerID))
            statusText = ""
        }
        .sheet(isPresented: $showCustomSheet) {
            customModelSheet
        }
    }

    private func displayName(_ option: ModelOption) -> String {
        option.name != option.id ? "\(option.name) — \(option.id)" : option.id
    }

    private func refresh() {
        isRefreshing = true
        statusText = "Loading…"
        let config = AiConfig.from(settings)
        Task {
            do {
                let models = try await ModelCatalog.fetchModels(
                    provider: providerID, config: config)
                ModelCatalog.cacheModels(models, provider: providerID)
                await MainActor.run {
                    options = models
                    if currentModel.isEmpty, let first = models.first {
                        settings.setModel(first.id, for: providerID)
                    }
                    statusText = models.isEmpty ? "No models found" : "\(models.count) available"
                    isRefreshing = false
                }
            } catch {
                await MainActor.run {
                    statusText = error.localizedDescription
                    isRefreshing = false
                }
            }
        }
    }

    private func openCustom() {
        customDraft = currentModel
        showCustomSheet = true
    }

    private var customModelSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Custom model").font(.headline)
            TextField("Model ID", text: $customDraft)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { showCustomSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    let trimmed = customDraft.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        settings.setModel(trimmed, for: providerID)
                        options = ModelCatalog.pickerOptions(
                            provider: providerID, current: trimmed)
                    }
                    showCustomSheet = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(customDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

// MARK: - Custom OpenAI-Compatible Provider Editor Sheet

private struct CustomProviderEditorSheet: View {
    let existing: CustomProviderProfile?
    let preset: (name: String, url: String, defaultModel: String)?

    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var url = ""
    @State private var model = ""
    @State private var apiKey = ""
    @State private var temperatureText = ""
    @State private var reasoningEffort = ""
    @State private var extraParametersJSON = ""
    @State private var customHeadersJSON = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "Add OpenAI-Compatible Provider" : "Edit Provider Connection")
                .font(.headline)

            Form {
                TextField("Display name", text: $name)
                TextField("Base URL (e.g. http://127.0.0.1:1234/v1)", text: $url)
                TextField("Default model", text: $model)
                SecureField("API key (optional for local servers)", text: $apiKey)

                DisclosureGroup("Advanced Request Options") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Temperature (0–2, optional)", text: $temperatureText)
                            .textFieldStyle(.roundedBorder)
                        Picker("Reasoning effort", selection: $reasoningEffort) {
                            Text("Provider default").tag("")
                            Text("None").tag("none")
                            Text("Minimal").tag("minimal")
                            Text("Low").tag("low")
                            Text("Medium").tag("medium")
                            Text("High").tag("high")
                            Text("Extra high").tag("xhigh")
                        }
                        .pickerStyle(.menu)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Extra request parameters (JSON object, optional)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextEditor(text: $extraParametersJSON)
                                .font(.system(.body, design: .monospaced))
                                .frame(height: 60)
                                .border(Color.secondary.opacity(0.25))
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Custom HTTP headers (JSON object, stored in Keychain)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextEditor(text: $customHeadersJSON)
                                .font(.system(.body, design: .monospaced))
                                .frame(height: 60)
                                .border(Color.secondary.opacity(0.25))
                        }
                    }
                    .padding(.top, 6)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear(perform: load)
    }

    private func load() {
        if let existing {
            name = existing.name
            url = existing.url
            model = existing.model
            apiKey = (try? KeychainStore.read(provider: existing.id)) ?? ""
            if let temp = existing.advanced?.temperature {
                temperatureText = String(temp)
            }
            reasoningEffort = existing.advanced?.reasoningEffort ?? ""
            extraParametersJSON = existing.advanced?.extraParametersJSON ?? ""
            if existing.hasCustomHeaders {
                let acct = CustomProviderProfile.customHeadersKeychainAccount(for: existing.id)
                customHeadersJSON = (try? KeychainStore.read(provider: acct)) ?? ""
            }
        } else if let preset {
            name = preset.name
            url = preset.url
            model = preset.defaultModel
        }
    }

    private func save() {
        do {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else {
                throw PromptError.network("Enter a provider name.")
            }
            let validatedURL = try CustomProviderProfile.validateURL(url)

            var tempValue: Double?
            let tempRaw = temperatureText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tempRaw.isEmpty {
                guard let parsed = Double(tempRaw) else {
                    throw PromptError.network("Temperature must be a number from 0 to 2, or left blank.")
                }
                tempValue = parsed
            }

            let extraRaw = extraParametersJSON.trimmingCharacters(in: .whitespacesAndNewlines)
            let advanced = ProviderAdvancedOptions(
                temperature: tempValue,
                reasoningEffort: reasoningEffort.isEmpty ? nil : reasoningEffort,
                extraParametersJSON: extraRaw.isEmpty ? nil : extraRaw)
            try advanced.validate()

            let headersRaw = customHeadersJSON.trimmingCharacters(in: .whitespacesAndNewlines)
            let validatedHeaders = try CustomProviderProfile.validateHeadersJSON(headersRaw)

            let id = existing?.id ?? "custom:\(UUID().uuidString)"
            let profile = CustomProviderProfile(
                id: id,
                name: trimmedName,
                url: validatedURL,
                model: model.trimmingCharacters(in: .whitespacesAndNewlines),
                advanced: advanced.isEmpty ? nil : advanced,
                hasCustomHeaders: !validatedHeaders.isEmpty)

            try KeychainStore.write(apiKey, provider: id)
            let headersAcct = CustomProviderProfile.customHeadersKeychainAccount(for: id)
            if validatedHeaders.isEmpty {
                try? KeychainStore.delete(provider: headersAcct)
            } else {
                let data = try JSONSerialization.data(withJSONObject: validatedHeaders)
                let serialized = String(data: data, encoding: .utf8) ?? "{}"
                try KeychainStore.write(serialized, provider: headersAcct)
            }

            settings.saveCustomProvider(profile)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
