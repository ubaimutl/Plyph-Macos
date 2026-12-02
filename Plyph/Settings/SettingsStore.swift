import AppKit
import Combine
import Foundation

final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        Self.registerDefaults(in: defaults)
        provider = defaults.string(forKey: "provider") ?? "groq"
        ollamaURL = defaults.string(forKey: "ollama-url") ?? ""
        ollamaModel = defaults.string(forKey: "ollama-model") ?? ""
        chatGptAccountID = defaults.string(forKey: "chatgpt-account-id") ?? ""
        chatGptModel = defaults.string(forKey: "chatgpt-model") ?? ""
        chatGptThinkingEffort = defaults.string(forKey: "chatgpt-thinking-effort") ?? "auto"
        cloudflareAccountID = defaults.string(forKey: "cloudflare-account-id") ?? ""
        cloudflareModel = defaults.string(forKey: "cloudflare-model") ?? ""
        groqModel = defaults.string(forKey: "groq-model") ?? ""
        geminiModel = defaults.string(forKey: "gemini-model") ?? ""
        openRouterModel = defaults.string(forKey: "openrouter-model") ?? ""
        cerebrasModel = defaults.string(forKey: "cerebras-model") ?? ""
        openAIModel = defaults.string(forKey: "openai-model") ?? ""
        vercelModel = defaults.string(forKey: "vercel-model") ?? ""
        baiModel = defaults.string(forKey: "bai-model") ?? ""
        customProviders = CustomProviderStore.decode(
            defaults.string(forKey: "custom-providers") ?? "[]")
        promptCorrect = defaults.string(forKey: "prompt-correct") ?? ""
        promptRewrite = defaults.string(forKey: "prompt-rewrite") ?? ""
        promptRun = defaults.string(forKey: "prompt-run") ?? ""
        promptRunProvider = defaults.string(forKey: "prompt-run-provider") ?? ""
        promptRunModel = defaults.string(forKey: "prompt-run-model") ?? ""
        promptRunInputLimit = defaults.integer(forKey: "prompt-run-input-limit")
        promptRunOutputLimit = defaults.integer(forKey: "prompt-run-output-limit")
        personalPreferences = defaults.string(forKey: "personal-preferences") ?? ""
        correctUsePersonalPreferences = defaults.bool(forKey: "correct-use-personal-preferences")
        rewriteUsePersonalPreferences = defaults.bool(forKey: "rewrite-use-personal-preferences")
        askUsePersonalPreferences = defaults.bool(forKey: "ask-use-personal-preferences")
        promptUsePersonalPreferences = defaults.bool(forKey: "prompt-use-personal-preferences")
        preferPlainText = defaults.bool(forKey: "prefer-plain-text")
        customActions = CustomActionStore.decode(
            defaults.string(forKey: "custom-actions") ?? "[]")
        quickActionConfiguration = ActionConfigurationStore.decode(
            QuickActionConfiguration.self,
            from: defaults.string(forKey: "quick-actions") ?? "")
            ?? .default
        appActionProfiles = ActionConfigurationStore.decode(
            [AppActionProfile].self,
            from: defaults.string(forKey: "app-action-profiles") ?? "")
            ?? []
        previewResults = defaults.bool(forKey: "preview-results")
        previewShowChanges = defaults.bool(forKey: "preview-show-changes")
        resultPopupMode = defaults.string(forKey: "result-popup-mode") ?? "auto"
        resultPopupAppearance = defaults.string(forKey: "result-popup-appearance") ?? "system"
        resultPopupDismissOnOutsideClick = defaults.bool(forKey: "result-popup-dismiss-on-outside-click")
        appTheme = defaults.string(forKey: "app-theme") ?? "system"
        clipboardFallback = defaults.bool(forKey: "clipboard-fallback")
        explicitCopyApps = defaults.string(forKey: "explicit-copy-apps") ?? ""
        excludedApps = defaults.string(forKey: "excluded-apps") ?? ""
        pointerFeedback = defaults.bool(forKey: "pointer-feedback")
        feedbackPosition = defaults.string(forKey: "feedback-position") ?? "near-pointer"
        selectionDotEnabled = defaults.bool(forKey: "selection-dot-enabled")
        floatingToolbarLayout = defaults.string(forKey: "floating-toolbar-layout") ?? "button"
        floatingToolbarOrientation = defaults.string(forKey: "floating-toolbar-orientation") ?? "horizontal"
        floatingToolbarPosition = defaults.string(forKey: "floating-toolbar-position") ?? "selection"
        let rawScale = defaults.double(forKey: "floating-toolbar-scale")
        floatingToolbarScale = (rawScale >= 0.8 && rawScale <= 2.0) ? rawScale : 1.0
        toolbarAccentIcon = defaults.bool(forKey: "toolbar-accent-icon")
        actionPalettePosition = defaults.string(forKey: "action-palette-position") ?? "disabled"
        variableLanguage = defaults.string(forKey: "variable-language") ?? ""
        variableTone = defaults.string(forKey: "variable-tone") ?? ""
        variableStyle = defaults.string(forKey: "variable-style") ?? ""
        askShortcutJSON = defaults.string(forKey: "ask-shortcut") ?? ""
        correctShortcutJSON = defaults.string(forKey: "correct-shortcut") ?? ""
        rewriteShortcutJSON = defaults.string(forKey: "rewrite-shortcut") ?? ""
        actionsShortcutJSON = defaults.string(forKey: "actions-shortcut") ?? ""
        enableDebugLogging = defaults.bool(forKey: "enable-debug-logging")
    }

    // MARK: Defaults

    static let defaultPromptCorrect = """
        Correct grammar, spelling, punctuation, clarity, and style. Preserve the language, \
        meaning, and tone. Return only the corrected text, unchanged if already correct.
        """
    static let defaultPromptRewrite = """
        Rewrite for clarity and natural flow. Preserve the language, meaning, and tone. \
        Add no ideas or commentary. Return only the improved text.
        """
    static let defaultPromptRun = """
        Follow the provided instruction precisely. Produce the requested result directly. \
        Do not add introductory commentary unless requested.
        """

    static func registerDefaults(in defaults: UserDefaults) {
        defaults.register(defaults: [
            "provider": "groq",
            "ollama-url": "http://127.0.0.1:11434",
            "ollama-model": "qwen3:4b",
            "chatgpt-account-id": "",
            "chatgpt-model": "",
            "chatgpt-thinking-effort": "auto",
            "cloudflare-account-id": "",
            "cloudflare-model": "@cf/qwen/qwen3-30b-a3b-fp8",
            "groq-model": "openai/gpt-oss-20b",
            "openai-model": "gpt-4.1-mini",
            "gemini-model": "gemini-3.5-flash-lite",
            "openrouter-model": "openrouter/free",
            "vercel-model": "openai/gpt-5.4-mini",
            "cerebras-model": "gpt-oss-120b",
            "bai-model": "deepseek-v4-flash",
            "custom-providers": "[]",
            "prompt-correct": defaultPromptCorrect,
            "prompt-rewrite": defaultPromptRewrite,
            "prompt-run": defaultPromptRun,
            "prompt-run-provider": "",
            "prompt-run-model": "",
            "prompt-run-input-limit": 0,
            "prompt-run-output-limit": 0,
            "personal-preferences": "",
            "correct-use-personal-preferences": true,
            "rewrite-use-personal-preferences": true,
            "ask-use-personal-preferences": true,
            "prompt-use-personal-preferences": true,
            "prefer-plain-text": true,
            "custom-actions": CustomActionStore.encode(CustomAction.starterActions),
            "quick-actions": ActionConfigurationStore.encode(
                QuickActionConfiguration.default),
            "app-action-profiles": "[]",
            "model-cache": "{}",
            "preview-results": true,
            "preview-show-changes": false,
            "result-popup-mode": "auto",
            "result-popup-appearance": "system",
            "result-popup-dismiss-on-outside-click": true,
            "app-theme": "system",
            "clipboard-fallback": false,
            "explicit-copy-apps": "firefox",
            "excluded-apps": "",
            "pointer-feedback": true,
            "feedback-position": "near-pointer",
            "selection-dot-enabled": false,
            "floating-toolbar-layout": "button",
            "floating-toolbar-orientation": "horizontal",
            "floating-toolbar-position": "selection",
            "floating-toolbar-scale": 1.0,
            "toolbar-accent-icon": false,
            "enable-debug-logging": false,
            "action-palette-position": "disabled",
            "variable-language": "English",
            "variable-tone": "professional",
            "variable-style": "clear and concise",
            "ask-shortcut": "",
            "correct-shortcut": "",
            "rewrite-shortcut": "",
            "actions-shortcut": "",
        ])
    }

    // MARK: Provider

    @Published var provider: String {
        didSet { defaults.set(provider, forKey: "provider") }
    }

    @Published var ollamaURL: String {
        didSet { defaults.set(ollamaURL, forKey: "ollama-url") }
    }

    @Published var ollamaModel: String {
        didSet { defaults.set(ollamaModel, forKey: "ollama-model") }
    }

    @Published var chatGptAccountID: String {
        didSet { defaults.set(chatGptAccountID, forKey: "chatgpt-account-id") }
    }

    @Published var chatGptModel: String {
        didSet { defaults.set(chatGptModel, forKey: "chatgpt-model") }
    }

    /// "auto" | "low" | "medium" | "high"
    @Published var chatGptThinkingEffort: String {
        didSet { defaults.set(chatGptThinkingEffort, forKey: "chatgpt-thinking-effort") }
    }

    @Published var cloudflareAccountID: String {
        didSet { defaults.set(cloudflareAccountID, forKey: "cloudflare-account-id") }
    }

    @Published var cloudflareModel: String {
        didSet { defaults.set(cloudflareModel, forKey: "cloudflare-model") }
    }

    @Published var groqModel: String {
        didSet { defaults.set(groqModel, forKey: "groq-model") }
    }

    @Published var geminiModel: String {
        didSet { defaults.set(geminiModel, forKey: "gemini-model") }
    }

    @Published var openRouterModel: String {
        didSet { defaults.set(openRouterModel, forKey: "openrouter-model") }
    }

    @Published var cerebrasModel: String {
        didSet { defaults.set(cerebrasModel, forKey: "cerebras-model") }
    }

    @Published var openAIModel: String {
        didSet { defaults.set(openAIModel, forKey: "openai-model") }
    }

    @Published var vercelModel: String {
        didSet { defaults.set(vercelModel, forKey: "vercel-model") }
    }

    @Published var baiModel: String {
        didSet { defaults.set(baiModel, forKey: "bai-model") }
    }

    @Published var customProviders: [CustomProviderProfile] {
        didSet {
            defaults.set(CustomProviderStore.encode(customProviders), forKey: "custom-providers")
        }
    }

    var allProviderChoices: [ProviderChoice] {
        Providers.choices(customProviders: customProviders)
    }

    func customProvider(for id: String) -> CustomProviderProfile? {
        customProviders.first { $0.id == id }
    }

    func providerReferences(for id: String) -> [String] {
        var refs: [String] = []
        if provider == id { refs.append("Active provider") }
        if promptRunProvider == id { refs.append("Run selected prompt") }
        for action in customActions where action.provider == id {
            refs.append(action.name)
        }
        return refs
    }

    func saveCustomProvider(_ profile: CustomProviderProfile) {
        if let index = customProviders.firstIndex(where: { $0.id == profile.id }) {
            customProviders[index] = profile
        } else {
            customProviders.append(profile)
        }
    }

    func removeCustomProvider(id: String) throws {
        let refs = providerReferences(for: id)
        if !refs.isEmpty {
            throw PromptError.network(
                "Choose another provider first for: \(refs.joined(separator: ", ")).")
        }
        customProviders.removeAll { $0.id == id }
        try? KeychainStore.delete(provider: id)
        try? KeychainStore.delete(provider: CustomProviderProfile.customHeadersKeychainAccount(for: id))
    }

    func model(for providerID: String) -> String {
        if let custom = customProvider(for: providerID) {
            return custom.model
        }
        switch providerID {
        case ProviderID.ollama.rawValue: return ollamaModel
        case ProviderID.chatgpt.rawValue: return chatGptModel
        case ProviderID.cloudflare.rawValue: return cloudflareModel
        case ProviderID.groq.rawValue: return groqModel
        case ProviderID.gemini.rawValue: return geminiModel
        case ProviderID.openrouter.rawValue: return openRouterModel
        case ProviderID.cerebras.rawValue: return cerebrasModel
        case ProviderID.openai.rawValue: return openAIModel
        case ProviderID.vercel.rawValue: return vercelModel
        case ProviderID.bai.rawValue: return baiModel
        default: return ""
        }
    }

    func setModel(_ model: String, for providerID: String) {
        if let index = customProviders.firstIndex(where: { $0.id == providerID }) {
            customProviders[index].model = model
            return
        }
        switch providerID {
        case ProviderID.ollama.rawValue: ollamaModel = model
        case ProviderID.chatgpt.rawValue: chatGptModel = model
        case ProviderID.cloudflare.rawValue: cloudflareModel = model
        case ProviderID.groq.rawValue: groqModel = model
        case ProviderID.gemini.rawValue: geminiModel = model
        case ProviderID.openrouter.rawValue: openRouterModel = model
        case ProviderID.cerebras.rawValue: cerebrasModel = model
        case ProviderID.openai.rawValue: openAIModel = model
        case ProviderID.vercel.rawValue: vercelModel = model
        case ProviderID.bai.rawValue: baiModel = model
        default: break
        }
    }

    // MARK: Prompts, Personalization & Variables

    @Published var promptCorrect: String {
        didSet { defaults.set(promptCorrect, forKey: "prompt-correct") }
    }

    @Published var promptRewrite: String {
        didSet { defaults.set(promptRewrite, forKey: "prompt-rewrite") }
    }

    @Published var promptRun: String {
        didSet { defaults.set(promptRun, forKey: "prompt-run") }
    }

    @Published var promptRunProvider: String {
        didSet { defaults.set(promptRunProvider, forKey: "prompt-run-provider") }
    }

    @Published var promptRunModel: String {
        didSet { defaults.set(promptRunModel, forKey: "prompt-run-model") }
    }

    @Published var promptRunInputLimit: Int {
        didSet { defaults.set(promptRunInputLimit, forKey: "prompt-run-input-limit") }
    }

    @Published var promptRunOutputLimit: Int {
        didSet { defaults.set(promptRunOutputLimit, forKey: "prompt-run-output-limit") }
    }

    @Published var personalPreferences: String {
        didSet { defaults.set(personalPreferences, forKey: "personal-preferences") }
    }

    @Published var correctUsePersonalPreferences: Bool {
        didSet { defaults.set(correctUsePersonalPreferences, forKey: "correct-use-personal-preferences") }
    }

    @Published var rewriteUsePersonalPreferences: Bool {
        didSet { defaults.set(rewriteUsePersonalPreferences, forKey: "rewrite-use-personal-preferences") }
    }

    @Published var askUsePersonalPreferences: Bool {
        didSet { defaults.set(askUsePersonalPreferences, forKey: "ask-use-personal-preferences") }
    }

    @Published var promptUsePersonalPreferences: Bool {
        didSet { defaults.set(promptUsePersonalPreferences, forKey: "prompt-use-personal-preferences") }
    }

    @Published var preferPlainText: Bool {
        didSet { defaults.set(preferPlainText, forKey: "prefer-plain-text") }
    }

    @Published var variableLanguage: String {
        didSet { defaults.set(variableLanguage, forKey: "variable-language") }
    }

    @Published var variableTone: String {
        didSet { defaults.set(variableTone, forKey: "variable-tone") }
    }

    @Published var variableStyle: String {
        didSet { defaults.set(variableStyle, forKey: "variable-style") }
    }

    // MARK: Behavior & Appearance

    @Published var previewResults: Bool {
        didSet { defaults.set(previewResults, forKey: "preview-results") }
    }

    @Published var previewShowChanges: Bool {
        didSet { defaults.set(previewShowChanges, forKey: "preview-show-changes") }
    }

    /// "auto" | "compact" | "workspace"
    @Published var resultPopupMode: String {
        didSet { defaults.set(resultPopupMode, forKey: "result-popup-mode") }
    }

    /// "system" | "solid"
    @Published var resultPopupAppearance: String {
        didSet { defaults.set(resultPopupAppearance, forKey: "result-popup-appearance") }
    }

    @Published var resultPopupDismissOnOutsideClick: Bool {
        didSet {
            defaults.set(resultPopupDismissOnOutsideClick, forKey: "result-popup-dismiss-on-outside-click")
        }
    }

    /// "system" | "light" | "dark"
    @Published var appTheme: String {
        didSet {
            defaults.set(appTheme, forKey: "app-theme")
            applyAppAppearance()
        }
    }

    @Published var clipboardFallback: Bool {
        didSet { defaults.set(clipboardFallback, forKey: "clipboard-fallback") }
    }

    @Published var explicitCopyApps: String {
        didSet { defaults.set(explicitCopyApps, forKey: "explicit-copy-apps") }
    }

    @Published var excludedApps: String {
        didSet { defaults.set(excludedApps, forKey: "excluded-apps") }
    }

    @Published var pointerFeedback: Bool {
        didSet { defaults.set(pointerFeedback, forKey: "pointer-feedback") }
    }

    /// "near-pointer" | "top-left" | "top-center" | "top-right" | "center-left" | "center" | "center-right" | "bottom-left" | "bottom-center" | "bottom-right"
    @Published var feedbackPosition: String {
        didSet { defaults.set(feedbackPosition, forKey: "feedback-position") }
    }

    @Published var selectionDotEnabled: Bool {
        didSet { defaults.set(selectionDotEnabled, forKey: "selection-dot-enabled") }
    }

    /// "button" | "bar" | "icons"
    @Published var floatingToolbarLayout: String {
        didSet { defaults.set(floatingToolbarLayout, forKey: "floating-toolbar-layout") }
    }

    /// "horizontal" | "vertical"
    @Published var floatingToolbarOrientation: String {
        didSet { defaults.set(floatingToolbarOrientation, forKey: "floating-toolbar-orientation") }
    }

    /// "selection" | "cursor"
    @Published var floatingToolbarPosition: String {
        didSet { defaults.set(floatingToolbarPosition, forKey: "floating-toolbar-position") }
    }

    @Published var floatingToolbarScale: Double {
        didSet { defaults.set(floatingToolbarScale, forKey: "floating-toolbar-scale") }
    }

    @Published var toolbarAccentIcon: Bool {
        didSet { defaults.set(toolbarAccentIcon, forKey: "toolbar-accent-icon") }
    }

    @Published var enableDebugLogging: Bool {
        didSet { defaults.set(enableDebugLogging, forKey: "enable-debug-logging") }
    }

    /// "disabled" | "monitor-center" | "near-pointer"
    @Published var actionPalettePosition: String {
        didSet { defaults.set(actionPalettePosition, forKey: "action-palette-position") }
    }

    func applyAppAppearance() {
        let theme = appTheme
        DispatchQueue.main.async {
            switch theme {
            case "light":
                NSApp?.appearance = NSAppearance(named: .aqua)
            case "dark":
                NSApp?.appearance = NSAppearance(named: .darkAqua)
            default:
                NSApp?.appearance = nil
            }
        }
    }

    // MARK: Custom actions

    @Published var customActions: [CustomAction] {
        didSet { defaults.set(CustomActionStore.encode(customActions), forKey: "custom-actions") }
    }

    @Published var quickActionConfiguration: QuickActionConfiguration {
        didSet {
            let normalized = QuickActionConfiguration.normalized(
                quickActionConfiguration.actions)
            if normalized != quickActionConfiguration.actions {
                quickActionConfiguration = QuickActionConfiguration(actions: normalized)
                return
            }
            defaults.set(
                ActionConfigurationStore.encode(quickActionConfiguration),
                forKey: "quick-actions")
        }
    }

    @Published var appActionProfiles: [AppActionProfile] {
        didSet {
            let normalized = Self.normalizedProfiles(appActionProfiles)
            if normalized != appActionProfiles {
                appActionProfiles = normalized
                return
            }
            defaults.set(
                ActionConfigurationStore.encode(appActionProfiles),
                forKey: "app-action-profiles")
        }
    }

    var enabledCustomActions: [CustomAction] {
        customActions.filter { $0.enabled }
    }

    var availableActionDescriptors: [ActionDescriptor] {
        ActionCatalog.all(settings: self)
    }

    func resolvedQuickActions(for context: SelectionContext) -> [ActionDescriptor] {
        ActionCatalog.quickActions(settings: self, context: context)
    }

    func setProfile(_ profile: AppActionProfile) {
        guard !profile.bundleIdentifier.isEmpty else { return }
        if let index = appActionProfiles.firstIndex(where: {
            $0.bundleIdentifier.caseInsensitiveCompare(profile.bundleIdentifier) == .orderedSame
        }) {
            appActionProfiles[index] = profile
        } else {
            appActionProfiles.append(profile)
        }
    }

    func removeProfile(bundleIdentifier: String) {
        appActionProfiles.removeAll {
            $0.bundleIdentifier.caseInsensitiveCompare(bundleIdentifier) == .orderedSame
        }
    }

    private static func normalizedProfiles(_ profiles: [AppActionProfile])
        -> [AppActionProfile]
    {
        var seen = Set<String>()
        return profiles.compactMap { profile in
            let normalized = AppActionProfile(
                bundleIdentifier: profile.bundleIdentifier,
                actions: profile.actions)
            guard !normalized.bundleIdentifier.isEmpty,
                  seen.insert(normalized.bundleIdentifier).inserted else { return nil }
            return normalized
        }
    }

    // MARK: Shortcuts (JSON strings; empty means unset)

    @Published var askShortcutJSON: String {
        didSet { defaults.set(askShortcutJSON, forKey: "ask-shortcut") }
    }

    @Published var correctShortcutJSON: String {
        didSet { defaults.set(correctShortcutJSON, forKey: "correct-shortcut") }
    }

    @Published var rewriteShortcutJSON: String {
        didSet { defaults.set(rewriteShortcutJSON, forKey: "rewrite-shortcut") }
    }

    @Published var actionsShortcutJSON: String {
        didSet { defaults.set(actionsShortcutJSON, forKey: "actions-shortcut") }
    }

    var askShortcut: HotKeyCombo {
        get { HotKeyCombo.from(jsonString: askShortcutJSON) }
        set { askShortcutJSON = newValue.jsonString }
    }

    var correctShortcut: HotKeyCombo {
        get { HotKeyCombo.from(jsonString: correctShortcutJSON) }
        set { correctShortcutJSON = newValue.jsonString }
    }

    var rewriteShortcut: HotKeyCombo {
        get { HotKeyCombo.from(jsonString: rewriteShortcutJSON) }
        set { rewriteShortcutJSON = newValue.jsonString }
    }

    var actionsShortcut: HotKeyCombo {
        get { HotKeyCombo.from(jsonString: actionsShortcutJSON) }
        set { actionsShortcutJSON = newValue.jsonString }
    }

    // MARK: Compatibility apps

    var explicitCopyAppList: [String] {
        explicitCopyApps
            .split(whereSeparator: { $0 == "\n" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    var excludedAppIdentifierList: [String] {
        Self.parseAppIdentifiers(excludedApps)
    }

    func isAppExcluded(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return Set(excludedAppIdentifierList).contains(bundleIdentifier.lowercased())
    }

    func excludeApp(bundleIdentifier: String) {
        let identifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !identifier.isEmpty else { return }
        var identifiers = excludedAppIdentifierList
        guard !identifiers.contains(identifier) else { return }
        identifiers.append(identifier)
        excludedApps = identifiers.joined(separator: "\n")
    }

    func includeApp(bundleIdentifier: String) {
        let identifier = bundleIdentifier.lowercased()
        excludedApps = excludedAppIdentifierList
            .filter { $0 != identifier }
            .joined(separator: "\n")
    }

    private static func parseAppIdentifiers(_ value: String) -> [String] {
        var seen = Set<String>()
        return value
            .split(whereSeparator: { $0 == "\n" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
