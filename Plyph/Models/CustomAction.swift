import Foundation

enum InputMode: String, Codable, CaseIterable {
    case transform
    case prompt
}

struct CustomAction: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var prompt: String
    var icon: String
    var enabled: Bool
    var provider: String
    var model: String
    var inputMode: InputMode
    var usePersonalPreferences: Bool
    var inputLimit: Int
    var outputLimit: Int
    var outputBehavior: ActionOutputBehavior
    var visibilityConditions: [ActionVisibilityCondition]
    var sourceCatalogID: String?

    init(
        id: String = UUID().uuidString,
        name: String,
        prompt: String,
        icon: String = "",
        enabled: Bool = true,
        provider: String = "",
        model: String = "",
        inputMode: InputMode = .transform,
        usePersonalPreferences: Bool = true,
        inputLimit: Int = 0,
        outputLimit: Int = 0,
        outputBehavior: ActionOutputBehavior = .preview,
        visibilityConditions: [ActionVisibilityCondition] = [],
        sourceCatalogID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.icon = Self.sanitizeIcon(icon)
        self.enabled = enabled
        self.provider = provider
        self.model = model
        self.inputMode = inputMode
        self.usePersonalPreferences = usePersonalPreferences
        self.inputLimit = max(0, inputLimit)
        self.outputLimit = max(0, outputLimit)
        self.outputBehavior = outputBehavior
        self.visibilityConditions = visibilityConditions.filter { $0 != .always }
        self.sourceCatalogID = sourceCatalogID
    }

    static let starterActions: [CustomAction] = [
        CustomAction(
            id: "starter-summarize-v1",
            name: "Summarize",
            prompt: """
                Summarize the selected text as a concise paragraph or short bullet list, \
                whichever is clearer. Preserve key facts, names, numbers, and conclusions. \
                Add no commentary. Return only the summary.
                """,
            icon: "doc.plaintext"),
        CustomAction(
            id: "starter-translate-v1",
            name: "Translate",
            prompt: """
                Translate the selected text into ${language}. Preserve its meaning, tone, \
                formatting, names, and technical terms. Return only the translation.
                """,
            icon: "globe"),
        CustomAction(
            id: "starter-tone-v1",
            name: "Adjust tone",
            prompt: """
                Rewrite the selected text in a ${tone} tone. Preserve its language, meaning, \
                facts, and essential formatting. Return only the revised text.
                """,
            icon: "slider.horizontal.3"),
    ]

    enum CodingKeys: String, CodingKey {
        case id, name, prompt, icon, enabled, provider, model
        case inputMode
        case usePersonalPreferences
        case inputLimit
        case outputLimit
        case outputBehavior
        case visibilityConditions
        case sourceCatalogID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        prompt = try container.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        icon = Self.sanitizeIcon(try container.decodeIfPresent(String.self, forKey: .icon))
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        provider = try container.decodeIfPresent(String.self, forKey: .provider) ?? ""
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? ""
        inputMode = try container.decodeIfPresent(InputMode.self, forKey: .inputMode) ?? .transform
        usePersonalPreferences = try container.decodeIfPresent(Bool.self, forKey: .usePersonalPreferences) ?? true
        inputLimit = Self.sanitizeLimit(try container.decodeIfPresent(Int.self, forKey: .inputLimit))
        outputLimit = Self.sanitizeLimit(try container.decodeIfPresent(Int.self, forKey: .outputLimit))
        outputBehavior = (try? container.decodeIfPresent(
            ActionOutputBehavior.self,
            forKey: .outputBehavior)) ?? .preview
        visibilityConditions = (try? container.decodeIfPresent(
            [ActionVisibilityCondition].self,
            forKey: .visibilityConditions)) ?? []
        sourceCatalogID = try container.decodeIfPresent(String.self, forKey: .sourceCatalogID)
    }

    static func sanitizeIcon(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var resolvedIconName: String {
        let explicit = Self.sanitizeIcon(icon)
        if !explicit.isEmpty, ActionSymbol.isValidSymbol(explicit) {
            return explicit
        }
        if let sourceCatalogID,
           let template = ActionCatalogStore.shared.actions.first(where: { $0.id == sourceCatalogID })
        {
            let catalogIcon = Self.sanitizeIcon(template.icon)
            if !catalogIcon.isEmpty, ActionSymbol.isValidSymbol(catalogIcon) {
                return catalogIcon
            }
        }
        if let starter = Self.starterActions.first(where: { $0.id == id }),
           !starter.icon.isEmpty,
           ActionSymbol.isValidSymbol(starter.icon)
        {
            return starter.icon
        }
        return "sparkles"
    }

    static func sanitizeLimit(_ value: Int?) -> Int {
        guard let value, value > 0 else { return 0 }
        return value
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (inputMode == .prompt
                || !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var summarySubtitle: String {
        summarySubtitle(customProviders: [])
    }

    func summarySubtitle(customProviders: [CustomProviderProfile]) -> String {
        var parts: [String] = []
        if !provider.isEmpty {
            let name = Providers.displayName(for: provider, customProviders: customProviders)
            parts.append(name + (model.isEmpty ? "" : " — \(model)"))
        } else {
            parts.append("Uses active provider and model")
        }
        if inputMode == .prompt {
            parts.append("Uses selected text as the prompt")
        }
        if inputLimit > 0 || outputLimit > 0 {
            parts.append(
                "Limits: input \(Self.formatTokenLimit(inputLimit)), "
                    + "output \(Self.formatTokenLimit(outputLimit))")
        }
        if outputBehavior != .preview {
            parts.append(outputBehavior.title)
        }
        if !visibilityConditions.isEmpty {
            parts.append(visibilityConditions.map(\.title).joined(separator: ", "))
        }
        let preview = Self.promptPreview(prompt)
        if !preview.isEmpty {
            parts.append(preview)
        }
        return parts.joined(separator: "\n")
    }

    static func formatTokenLimit(_ value: Int) -> String {
        guard value > 0 else { return "Auto" }
        return value % 1000 == 0 ? "\(value / 1000)K" : String(value)
    }

    static func promptPreview(_ prompt: String, maximum: Int = 140) -> String {
        let compact = prompt
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard compact.count > maximum else { return compact }
        return String(compact.prefix(maximum)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

enum CustomActionStore {
    static func decode(_ json: String) -> [CustomAction] {
        guard let data = json.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([CustomAction].self, from: data)
        else { return [] }
        return decoded.filter { $0.isValid }
    }

    static func encode(_ actions: [CustomAction]) -> String {
        guard let data = try? JSONEncoder().encode(actions) else { return "[]" }
        return String(data: data, encoding: .utf8) ?? "[]"
    }
}
