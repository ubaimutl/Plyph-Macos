import Foundation

enum ProviderID: String, CaseIterable, Codable, Equatable {
    case ollama
    case chatgpt
    case groq
    case cloudflare
    case gemini
    case openrouter
    case cerebras
    case openai
    case vercel
    case bai
}

struct ProviderInfo: Identifiable, Equatable {
    let id: ProviderID
    let name: String
    let requiresKey: Bool
    let credentialLabel: String
    let defaultModel: String
    let freeUsageNote: String?

    var modelKey: String { "\(id.rawValue)-model" }
}

struct ProviderAdvancedOptions: Codable, Equatable {
    var temperature: Double?
    var reasoningEffort: String?
    var extraParametersJSON: String?

    var isEmpty: Bool {
        temperature == nil
            && (reasoningEffort?.isEmpty ?? true)
            && (extraParametersJSON?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    static let supportedReasoningEfforts: [String] = [
        "", "none", "minimal", "low", "medium", "high", "xhigh"
    ]

    static let reservedParameters: Set<String> = [
        "model", "messages", "stream", "stream_options", "max_tokens",
        "max_completion_tokens", "input", "prompt", "tools", "tool_choice",
        "functions", "function_call", "n", "__proto__", "constructor", "prototype"
    ]

    func validatedExtraParameters() throws -> [String: Any] {
        let raw = (extraParametersJSON ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [:] }
        guard raw.utf8.count <= 16_384 else {
            throw PromptError.network("Extra request parameters is too large.")
        }
        guard let data = raw.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw PromptError.network("Extra request parameters must be a valid JSON object.")
        }
        for key in parsed.keys where Self.reservedParameters.contains(key) {
            throw PromptError.network("“\(key)” is controlled by Plyph and cannot be overridden here.")
        }
        return parsed
    }

    func validate() throws {
        if let temperature {
            guard temperature.isFinite, temperature >= 0, temperature <= 2 else {
                throw PromptError.network("Temperature must be a number from 0 to 2, or left blank.")
            }
        }
        if let effort = reasoningEffort, !effort.isEmpty {
            guard Self.supportedReasoningEfforts.contains(effort) else {
                throw PromptError.network("Choose a supported reasoning effort.")
            }
        }
        _ = try validatedExtraParameters()
    }
}

struct CustomProviderProfile: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var url: String
    var model: String
    var advanced: ProviderAdvancedOptions?
    var hasCustomHeaders: Bool

    init(
        id: String = "custom:\(UUID().uuidString)",
        name: String,
        url: String,
        model: String,
        advanced: ProviderAdvancedOptions? = nil,
        hasCustomHeaders: Bool = false
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.model = model
        self.advanced = (advanced?.isEmpty ?? true) ? nil : advanced
        self.hasCustomHeaders = hasCustomHeaders
    }

    var normalizedBaseURL: String {
        var trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    static let presets: [(name: String, url: String, defaultModel: String)] = [
        ("LM Studio (local)", "http://127.0.0.1:1234/v1", "local-model"),
        ("OpenAI-compatible (local)", "http://127.0.0.1:8080/v1", "local-model"),
        ("Mistral AI", "https://api.mistral.ai/v1", "mistral-small-latest"),
        ("DeepSeek", "https://api.deepseek.com/v1", "deepseek-chat"),
        ("Together AI", "https://api.together.xyz/v1", "meta-llama/Llama-3.3-70B-Instruct-Turbo"),
        ("xAI", "https://api.x.ai/v1", "grok-3-mini"),
    ]

    static let forbiddenHeaders: Set<String> = [
        "host", "content-length", "content-type", "transfer-encoding", "connection"
    ]

    static func validateURL(_ rawURL: String) throws -> String {
        var trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = parsed.host, !host.isEmpty,
              parsed.user == nil, parsed.password == nil,
              parsed.query == nil, parsed.fragment == nil
        else {
            throw PromptError.network(
                "Enter an HTTP or HTTPS base URL without credentials, a query, or a fragment.")
        }
        return trimmed
    }

    static func validateHeadersJSON(_ jsonText: String) throws -> [String: String] {
        let trimmed = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [:] }
        guard trimmed.utf8.count <= 16_384 else {
            throw PromptError.network("Custom headers is too large.")
        }
        guard let data = trimmed.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw PromptError.network("Custom headers must be a valid JSON object.")
        }
        var result: [String: String] = [:]
        var seenLower = Set<String>()
        let headerRegex = try? NSRegularExpression(pattern: #"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$"#)
        for (name, rawVal) in parsed {
            let lower = name.lowercased()
            let range = NSRange(name.startIndex..., in: name)
            let validName = !name.isEmpty
                && !forbiddenHeaders.contains(lower)
                && (headerRegex?.firstMatch(in: name, range: range) != nil)
            guard validName else {
                throw PromptError.network("“\(name)” is not an allowed custom header.")
            }
            guard seenLower.insert(lower).inserted else {
                throw PromptError.network("The header “\(name)” is duplicated.")
            }
            guard let value = rawVal as? String,
                  !value.contains("\r"), !value.contains("\n"), !value.contains("\0")
            else {
                throw PromptError.network("Header values must be strings without line breaks.")
            }
            result[name] = value
        }
        return result
    }

    static func customHeadersKeychainAccount(for providerID: String) -> String {
        "headers:\(providerID)"
    }
}

enum CustomProviderStore {
    static func decode(_ json: String) -> [CustomProviderProfile] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([CustomProviderProfile].self, from: data)
        else { return [] }
        var seen = Set<String>()
        return decoded.filter { !$0.id.isEmpty && !$0.name.isEmpty && seen.insert($0.id).inserted }
    }

    static func encode(_ profiles: [CustomProviderProfile]) -> String {
        guard let data = try? JSONEncoder().encode(profiles) else { return "[]" }
        return String(data: data, encoding: .utf8) ?? "[]"
    }
}

struct ProviderChoice: Identifiable, Equatable {
    let id: String
    let name: String
    let isCustom: Bool
    let customProfile: CustomProviderProfile?
}

enum Providers {
    static let all: [ProviderInfo] = [
        ProviderInfo(
            id: .ollama, name: "Ollama (local)", requiresKey: false,
            credentialLabel: "", defaultModel: "qwen3:4b", freeUsageNote: nil),
        ProviderInfo(
            id: .chatgpt, name: "ChatGPT Account", requiresKey: false,
            credentialLabel: "", defaultModel: "",
            freeUsageNote: "Sign in with your ChatGPT account without an OpenAI API key."),
        ProviderInfo(
            id: .groq, name: "Groq", requiresKey: true,
            credentialLabel: "API key", defaultModel: "openai/gpt-oss-20b",
            freeUsageNote: "Free plan available. Limits vary by model and account."),
        ProviderInfo(
            id: .cloudflare, name: "Cloudflare Workers AI", requiresKey: true,
            credentialLabel: "API token", defaultModel: "@cf/qwen/qwen3-30b-a3b-fp8",
            freeUsageNote: "Free tier includes 10,000 Neurons per day."),
        ProviderInfo(
            id: .gemini, name: "Gemini", requiresKey: true,
            credentialLabel: "API key", defaultModel: "gemini-3.5-flash-lite", freeUsageNote: nil),
        ProviderInfo(
            id: .openrouter, name: "OpenRouter", requiresKey: true,
            credentialLabel: "API key", defaultModel: "openrouter/free", freeUsageNote: nil),
        ProviderInfo(
            id: .cerebras, name: "Cerebras", requiresKey: true,
            credentialLabel: "API key", defaultModel: "gpt-oss-120b",
            freeUsageNote: "Free plan available. Limits vary by model and account."),
        ProviderInfo(
            id: .openai, name: "OpenAI", requiresKey: true,
            credentialLabel: "API key", defaultModel: "gpt-4.1-mini", freeUsageNote: nil),
        ProviderInfo(
            id: .vercel, name: "Vercel AI Gateway", requiresKey: true,
            credentialLabel: "API key", defaultModel: "openai/gpt-5.4-mini",
            freeUsageNote: "Free accounts receive $5 of AI Gateway credit every 30 days after the first request."),
        ProviderInfo(
            id: .bai, name: "B.AI", requiresKey: true,
            credentialLabel: "API key", defaultModel: "deepseek-v4-flash", freeUsageNote: nil),
    ]

    static func info(for id: String) -> ProviderInfo? {
        all.first { $0.id.rawValue == id }
    }

    static func info(for id: ProviderID) -> ProviderInfo {
        info(for: id.rawValue) ?? all[0]
    }

    static func displayName(for id: String, customProviders: [CustomProviderProfile] = []) -> String {
        if let info = info(for: id) {
            return info.name
        }
        if let custom = customProviders.first(where: { $0.id == id }) {
            return custom.name
        }
        return "Provider"
    }

    static func choices(customProviders: [CustomProviderProfile]) -> [ProviderChoice] {
        var list = all.map {
            ProviderChoice(id: $0.id.rawValue, name: $0.name, isCustom: false, customProfile: nil)
        }
        list += customProviders.map {
            ProviderChoice(id: $0.id, name: $0.name, isCustom: true, customProfile: $0)
        }
        return list
    }

    static func formatProviderBadge(
        settings: SettingsStore,
        providerOverride: String? = nil,
        modelOverride: String? = nil
    ) -> String {
        let providerID = (providerOverride ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? settings.provider
            : providerOverride!.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !providerID.isEmpty else { return "AI" }

        let name = displayName(for: providerID, customProviders: settings.customProviders)
        var model = (modelOverride ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? settings.model(for: providerID)
            : modelOverride!.trimmingCharacters(in: .whitespacesAndNewlines)

        if providerID == ProviderID.chatgpt.rawValue && model.isEmpty {
            model = "Auto"
        }
        guard !model.isEmpty else { return name }

        var shortModel: String
        if let slash = model.lastIndex(of: "/") {
            shortModel = String(model[model.index(after: slash)...])
        } else {
            shortModel = model
        }
        if shortModel.count > 26 {
            shortModel = String(shortModel.prefix(25)) + "…"
        }
        return "\(name) · \(shortModel)"
    }
}
