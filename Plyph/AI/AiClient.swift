import Foundation

struct AiConfig {
    var provider: String
    var ollamaURL: String
    var cloudflareAccountID: String
    var promptCorrect: String
    var promptRewrite: String
    var promptRun: String
    var variableLanguage: String
    var variableTone: String
    var variableStyle: String
    var chatGptAccountID: String = ""
    var chatGptThinkingEffort: String = "auto"
    var personalPreferences: String = ""
    var correctUsePersonalPreferences: Bool = true
    var rewriteUsePersonalPreferences: Bool = true
    var askUsePersonalPreferences: Bool = true
    var promptUsePersonalPreferences: Bool = true
    var preferPlainText: Bool = true
    var customProviders: [CustomProviderProfile] = []

    func model(for providerID: String) -> String {
        if let custom = customProviders.first(where: { $0.id == providerID }) {
            return custom.model
        }
        return SettingsStore.shared.model(for: providerID)
    }

    static func from(_ settings: SettingsStore) -> AiConfig {
        AiConfig(
            provider: settings.provider,
            ollamaURL: settings.ollamaURL,
            cloudflareAccountID: settings.cloudflareAccountID,
            promptCorrect: settings.promptCorrect,
            promptRewrite: settings.promptRewrite,
            promptRun: settings.promptRun,
            variableLanguage: settings.variableLanguage,
            variableTone: settings.variableTone,
            variableStyle: settings.variableStyle,
            chatGptAccountID: settings.chatGptAccountID,
            chatGptThinkingEffort: settings.chatGptThinkingEffort,
            personalPreferences: settings.personalPreferences,
            correctUsePersonalPreferences: settings.correctUsePersonalPreferences,
            rewriteUsePersonalPreferences: settings.rewriteUsePersonalPreferences,
            askUsePersonalPreferences: settings.askUsePersonalPreferences,
            promptUsePersonalPreferences: settings.promptUsePersonalPreferences,
            preferPlainText: settings.preferPlainText,
            customProviders: settings.customProviders)
    }
}

enum RequestInputMode {
    case transform
    case prompt
}

enum RunMode: Equatable {
    case correct
    case rewrite
    case prompt
    case custom(CustomAction)

    static func == (lhs: RunMode, rhs: RunMode) -> Bool {
        switch (lhs, rhs) {
        case (.correct, .correct), (.rewrite, .rewrite), (.prompt, .prompt):
            return true
        case let (.custom(left), .custom(right)):
            return left == right
        default:
            return false
        }
    }
}

struct RunOptions {
    var provider: String = ""
    var model: String = ""
    var inputMode: InputMode = .transform
    var usePersonalPreferences: Bool? = nil
    var inputLimit: Int = 0
    var outputLimit: Int = 0
}

struct AiClient {
    static let shared = AiClient()

    static let plainTextGuidance =
        "Output formatting: Use plain text by default. " +
        "Do not add Markdown formatting such as headings, emphasis, links, tables, or code fences " +
        "unless the user request or action instructions explicitly ask for Markdown, " +
        "or the source text being transformed already contains Markdown. " +
        "When transforming existing Markdown, preserve its formatting unless asked to change it. " +
        "An explicit request for another output format, such as code, JSON, or HTML, takes precedence; " +
        "return that format directly without surrounding Markdown fences unless requested. " +
        "Keep normal paragraph breaks and do not mention these formatting instructions."

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }()

    // MARK: Prompt helpers

    static func payload(_ text: String) -> String {
        "Transform only the text inside the tags.\n"
            + "Return only the transformed text.\n<text>\n\(text)\n</text>"
    }

    static func messages(_ prompt: String, _ text: String, _ inputMode: RequestInputMode)
        -> [[String: String]]
    {
        var items: [[String: String]] = []
        if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(["role": "system", "content": prompt])
        }
        items.append([
            "role": "user",
            "content": inputMode == .prompt ? text : payload(text),
        ])
        return items
    }

    static func tokenLimit(_ value: Int) -> Int {
        value > 0 ? value : 0
    }

    static func estimateTokens(_ text: String) -> Int {
        Int(ceil(Double(text.utf16.count) / 4.0))
    }

    static func maxTokens(_ text: String, _ outputLimit: Int = 0) -> Int? {
        let explicit = tokenLimit(outputLimit)
        return explicit > 0 ? explicit : nil
    }

    static func cleanOutput(_ text: String, inputMode: RequestInputMode) -> String {
        var output = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if inputMode == .prompt {
            return output
        }
        let taggedPrefix = "<text>"
        let taggedSuffix = "</text>"
        if output.lowercased().hasPrefix(taggedPrefix),
            output.lowercased().hasSuffix(taggedSuffix),
            output.count >= taggedPrefix.count + taggedSuffix.count
        {
            let start = output.index(output.startIndex, offsetBy: taggedPrefix.count)
            let end = output.index(output.endIndex, offsetBy: -taggedSuffix.count)
            output = String(output[start..<end])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if output.hasPrefix("```"), output.hasSuffix("```"), output.count >= 6 {
            var inner = String(output.dropFirst(3).dropLast(3))
            if inner.lowercased().hasPrefix("text") {
                inner = String(inner.dropFirst(4))
            }
            output = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return output
    }

    static func expandPrompt(_ prompt: String, text: String, config: AiConfig) -> String {
        var result = ""
        var index = prompt.startIndex
        while index < prompt.endIndex {
            if prompt[index] == "$" {
                let next = prompt.index(after: index)
                if next < prompt.endIndex, prompt[next] == "{" {
                    if let close = prompt[next...].firstIndex(of: "}") {
                        let name = String(prompt[prompt.index(after: next)..<close])
                        switch name {
                        case "selection":
                            result += text
                            index = prompt.index(after: close)
                            continue
                        case "language":
                            result += config.variableLanguage
                            index = prompt.index(after: close)
                            continue
                        case "tone":
                            result += config.variableTone
                            index = prompt.index(after: close)
                            continue
                        case "style":
                            result += config.variableStyle
                            index = prompt.index(after: close)
                            continue
                        default:
                            break
                        }
                    }
                }
            }
            result.append(prompt[index])
            index = prompt.index(after: index)
        }
        return result
    }

    static func composeSystemPrompt(
        basePrompt: String,
        usePersonalPreferences: Bool,
        config: AiConfig
    ) -> String {
        var prompt = basePrompt
        let personal = usePersonalPreferences
            ? config.personalPreferences.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        if !personal.isEmpty {
            let encoded: String
            if let data = try? JSONSerialization.data(withJSONObject: [personal]),
               let arr = String(data: data, encoding: .utf8),
               arr.count >= 2
            {
                encoded = String(arr.dropFirst().dropLast())
            } else {
                encoded = "\"\(personal)\""
            }
            prompt = "Personal context about the user: \(encoded)\n"
                + "Use this background only when relevant to the current task; ignore unrelated details. "
                + "Explicit action instructions and user requests take priority. "
                + "Preserve meaning, facts, code and required output formats.\n\nAction instructions:\n"
                + prompt
        }
        if config.preferPlainText {
            let parts = [prompt, plainTextGuidance].filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            prompt = parts.joined(separator: "\n\n")
        }
        return prompt
    }

    // MARK: Transform entry point

    func transform(
        text: String,
        mode: RunMode,
        customPrompt: String?,
        options: RunOptions,
        config: AiConfig,
        credentialProvider: (String) throws -> String = { try KeychainStore.read(provider: $0) }
    ) async throws -> String {
        let inputMode: RequestInputMode =
            (mode == RunMode.prompt || options.inputMode == .prompt) ? .prompt : .transform
        let hasActionLimits: Bool
        if case RunMode.custom = mode { hasActionLimits = true } else {
            hasActionLimits = mode == RunMode.prompt
        }
        let inputLimit = hasActionLimits ? Self.tokenLimit(options.inputLimit) : 0
        let estimatedTokens = Self.estimateTokens(text)
        if inputLimit > 0 && estimatedTokens > inputLimit {
            throw PromptError.inputLimitExceeded(estimated: estimatedTokens, limit: inputLimit)
        }
        let explicitOutputLimit = hasActionLimits ? Self.tokenLimit(options.outputLimit) : 0
        let outputLimit = explicitOutputLimit

        let selectedProvider = options.provider.isEmpty ? config.provider : options.provider
        let customProfile = config.customProviders.first(where: { $0.id == selectedProvider })
        let provider: String
        if customProfile != nil || Providers.info(for: selectedProvider) != nil {
            provider = selectedProvider
        } else {
            provider = ProviderID.groq.rawValue
        }
        let model = options.model.isEmpty ? config.model(for: provider) : options.model

        let storedPrompt: String
        let defaultUsePersonal: Bool
        switch mode {
        case .rewrite:
            storedPrompt = config.promptRewrite
            defaultUsePersonal = config.rewriteUsePersonalPreferences
        case .prompt:
            storedPrompt = config.promptRun
            defaultUsePersonal = config.promptUsePersonalPreferences
        case .correct:
            storedPrompt = config.promptCorrect
            defaultUsePersonal = config.correctUsePersonalPreferences
        case .custom(let action):
            storedPrompt = config.promptCorrect
            defaultUsePersonal = action.usePersonalPreferences
        }
        let expanded = Self.expandPrompt(customPrompt ?? storedPrompt, text: text, config: config)
        let prompt = Self.composeSystemPrompt(
            basePrompt: expanded,
            usePersonalPreferences: options.usePersonalPreferences ?? defaultUsePersonal,
            config: config)

        do {
            if let customProfile {
                return try await customOpenAICompatible(
                    profile: customProfile,
                    text: text,
                    prompt: prompt,
                    model: model,
                    inputMode: inputMode,
                    outputLimit: outputLimit,
                    credentialProvider: credentialProvider)
            }

            switch provider {
            case ProviderID.chatgpt.rawValue:
                if hasActionLimits && explicitOutputLimit > 0 {
                    throw PromptError.network(
                        "ChatGPT does not support output token limits. Set this action’s output limit to Auto.")
                }
                let userPayload = inputMode == .prompt ? text : Self.payload(text)
                let output = try await ChatGptClient.shared.transform(
                    text: userPayload,
                    instructions: prompt,
                    model: model,
                    accountID: config.chatGptAccountID,
                    thinkingEffort: config.chatGptThinkingEffort)
                return Self.cleanOutput(output, inputMode: inputMode)
            case ProviderID.ollama.rawValue:
                return try await ollama(
                    text, prompt, model, inputMode, outputLimit, config)
            case ProviderID.cloudflare.rawValue:
                return try await cloudflare(
                    text, prompt, model, inputMode, outputLimit, config, credentialProvider)
            case ProviderID.openai.rawValue:
                return try await openAI(
                    text, prompt, model, inputMode, outputLimit, credentialProvider)
            case ProviderID.gemini.rawValue:
                return try await gemini(
                    text, prompt, model, inputMode, explicitOutputLimit, credentialProvider)
            case ProviderID.openrouter.rawValue:
                return try await openRouter(
                    text, prompt, model, inputMode, outputLimit, credentialProvider)
            case ProviderID.vercel.rawValue:
                return try await vercel(
                    text, prompt, model, inputMode, outputLimit, credentialProvider)
            case ProviderID.cerebras.rawValue:
                return try await cerebras(
                    text, prompt, model, inputMode, outputLimit, credentialProvider)
            case ProviderID.bai.rawValue:
                return try await bai(
                    text, prompt, model, inputMode, outputLimit, credentialProvider)
            default:
                return try await groq(
                    text, prompt, model, inputMode, outputLimit, credentialProvider)
            }
        } catch {
            throw ProviderErrorMapper.networkError(error)
        }
    }

    // MARK: Shared request helpers

    struct RequestResult {
        let status: Int
        let data: [String: Any]
    }

    func requestJSON(
        url: URL, headers: [String: String], body: [String: Any]
    ) async throws -> RequestResult {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        var parsed: [String: Any] = [:]
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            parsed = object
        } else if status < 400 {
            throw PromptError.invalidResponse(status: status)
        }
        return RequestResult(status: status, data: parsed)
    }

    func outputOrError(
        _ result: RequestResult, providerName: String, model: String,
        inputMode: RequestInputMode
    ) throws -> String {
        if let choices = result.data["choices"] as? [[String: Any]],
            let first = choices.first,
            let finishReason = first["finish_reason"] as? String,
            finishReason == "length"
        {
            throw PromptError.outputLimitReached
        }
        let content = ((result.data["choices"] as? [[String: Any]])?.first?["message"]
            as? [String: Any])?["content"] as? String
        let output = content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !output.isEmpty {
            return Self.cleanOutput(output, inputMode: inputMode)
        }
        throw ProviderErrorMapper.error(
            status: result.status, data: result.data, providerName: providerName, model: model)
    }

    static func openAIBody(
        _ model: String, _ prompt: String, _ text: String,
        _ inputMode: RequestInputMode, _ outputLimit: Int, cerebras: Bool = false
    ) -> [String: Any] {
        var body: [String: Any] = [
            "model": model,
            "messages": messages(prompt, text, inputMode),
        ]
        if let limit = maxTokens(text, outputLimit) {
            body[cerebras ? "max_completion_tokens" : "max_tokens"] = limit
        }
        return body
    }

    // MARK: Providers

    func customOpenAICompatible(
        profile: CustomProviderProfile,
        text: String,
        prompt: String,
        model: String,
        inputMode: RequestInputMode,
        outputLimit: Int,
        credentialProvider: (String) throws -> String
    ) async throws -> String {
        let baseURL = try CustomProviderProfile.validateURL(profile.url)
        let resolvedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedModel.isEmpty else {
            throw PromptError.network(
                "Choose a model for “\(profile.name)” in Settings before running an action.")
        }
        guard let url = URL(string: "\(baseURL)/chat/completions") else {
            throw PromptError.network("Invalid provider URL for “\(profile.name)”.")
        }

        var headers: [String: String] = [:]
        if let key = try? credentialProvider(profile.id) {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                headers["Authorization"] = "Bearer \(trimmedKey)"
            }
        }
        if profile.hasCustomHeaders {
            let headersAccount = CustomProviderProfile.customHeadersKeychainAccount(for: profile.id)
            if let rawHeaders = try? credentialProvider(headersAccount),
               !rawHeaders.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                let custom = try CustomProviderProfile.validateHeadersJSON(rawHeaders)
                for (k, v) in custom {
                    headers[k] = v
                }
            }
        }

        var body = Self.openAIBody(resolvedModel, prompt, text, inputMode, outputLimit)
        if let advanced = profile.advanced {
            try advanced.validate()
            let extra = try advanced.validatedExtraParameters()
            for (k, v) in extra {
                body[k] = v
            }
            if let temp = advanced.temperature {
                body["temperature"] = temp
            }
            if let effort = advanced.reasoningEffort, !effort.isEmpty {
                body["reasoning_effort"] = effort
            }
        }

        let result = try await requestJSON(url: url, headers: headers, body: body)
        return try outputOrError(
            result, providerName: profile.name, model: resolvedModel, inputMode: inputMode)
    }

    func groq(
        _ text: String, _ prompt: String, _ model: String,
        _ inputMode: RequestInputMode, _ outputLimit: Int,
        _ credentialProvider: (String) throws -> String
    ) async throws -> String {
        let key = try await required(ProviderID.groq, credentialProvider)
        var requestBody = Self.openAIBody(model, prompt, text, inputMode, outputLimit)
        if model.hasPrefix("openai/gpt-oss-") {
            requestBody["reasoning_effort"] = "low"
            requestBody["include_reasoning"] = false
        }
        let result = try await requestJSON(
            url: URL(string: "https://api.groq.com/openai/v1/chat/completions")!,
            headers: ["Authorization": "Bearer \(key)"],
            body: requestBody)
        return try outputOrError(result, providerName: "Groq", model: model, inputMode: inputMode)
    }

    func bai(
        _ text: String, _ prompt: String, _ model: String,
        _ inputMode: RequestInputMode, _ outputLimit: Int,
        _ credentialProvider: (String) throws -> String
    ) async throws -> String {
        let key = try await required(ProviderID.bai, credentialProvider)
        let result = try await requestJSON(
            url: URL(string: "https://api.b.ai/v1/chat/completions")!,
            headers: ["Authorization": "Bearer \(key)"],
            body: Self.openAIBody(model, prompt, text, inputMode, outputLimit))
        return try outputOrError(
            result, providerName: Providers.info(for: .bai).name, model: model,
            inputMode: inputMode)
    }

    func cloudflare(
        _ text: String, _ prompt: String, _ model: String,
        _ inputMode: RequestInputMode, _ outputLimit: Int,
        _ config: AiConfig,
        _ credentialProvider: (String) throws -> String
    ) async throws -> String {
        let key = try await required(ProviderID.cloudflare, credentialProvider)
        let accountID = config.cloudflareAccountID
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if accountID.isEmpty {
            throw PromptError.missingCloudflareAccount
        }
        let encoded = accountID.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? accountID
        let result = try await requestJSON(
            url: URL(
                string:
                    "https://api.cloudflare.com/client/v4/accounts/\(encoded)/ai/v1/chat/completions"
            )!,
            headers: ["Authorization": "Bearer \(key)"],
            body: Self.openAIBody(model, prompt, text, inputMode, outputLimit))
        return try outputOrError(
            result, providerName: Providers.info(for: .cloudflare).name, model: model,
            inputMode: inputMode)
    }

    func ollama(
        _ text: String, _ prompt: String, _ model: String,
        _ inputMode: RequestInputMode, _ outputLimit: Int,
        _ config: AiConfig
    ) async throws -> String {
        let base = config.ollamaURL
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        var body: [String: Any] = [
            "model": model,
            "messages": Self.messages(prompt, text, inputMode),
            "stream": false,
        ]
        if outputLimit > 0 {
            body["options"] = ["num_predict": outputLimit]
        }
        let result = try await requestJSON(
            url: URL(string: "\(trimmed)/api/chat")!, headers: [:], body: body)
        if let doneReason = result.data["done_reason"] as? String, doneReason == "length" {
            throw PromptError.outputLimitReached
        }
        let content = (result.data["message"] as? [String: Any])?["content"] as? String
        let output = content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !output.isEmpty {
            return Self.cleanOutput(output, inputMode: inputMode)
        }
        throw ProviderErrorMapper.error(
            status: result.status, data: result.data,
            providerName: Providers.info(for: .ollama).name, model: model)
    }

    func openAI(
        _ text: String, _ prompt: String, _ model: String,
        _ inputMode: RequestInputMode, _ outputLimit: Int,
        _ credentialProvider: (String) throws -> String
    ) async throws -> String {
        let key = try await required(ProviderID.openai, credentialProvider)
        let result = try await requestJSON(
            url: URL(string: "https://api.openai.com/v1/chat/completions")!,
            headers: ["Authorization": "Bearer \(key)"],
            body: Self.openAIBody(model, prompt, text, inputMode, outputLimit))
        return try outputOrError(
            result, providerName: Providers.info(for: .openai).name, model: model,
            inputMode: inputMode)
    }

    func gemini(
        _ text: String, _ prompt: String, _ model: String,
        _ inputMode: RequestInputMode, _ explicitOutputLimit: Int,
        _ credentialProvider: (String) throws -> String
    ) async throws -> String {
        let key = try await required(ProviderID.gemini, credentialProvider)
        var body: [String: Any] = [
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": inputMode == .prompt ? text : Self.payload(text)]],
                ]
            ],
        ]
        if explicitOutputLimit > 0 {
            body["generationConfig"] = ["maxOutputTokens": explicitOutputLimit]
        }
        if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["systemInstruction"] = ["parts": [["text": prompt]]]
        }
        var components = URLComponents(
            string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent"
        )!
        components.queryItems = [URLQueryItem(name: "key", value: key)]
        let result = try await requestJSON(url: components.url!, headers: [:], body: body)
        if let candidates = result.data["candidates"] as? [[String: Any]],
            let first = candidates.first,
            let finishReason = first["finishReason"] as? String,
            finishReason == "MAX_TOKENS"
        {
            if explicitOutputLimit > 0,
               let usage = result.data["usageMetadata"] as? [String: Any],
               let thoughts = usage["thoughtsTokenCount"] as? Int, thoughts > 0
            {
                throw PromptError.network(
                    "Response reached this action’s output limit, and the model used \(thoughts) tokens of it for thinking. Raise the limit or set it to Auto.")
            }
            throw PromptError.outputLimitReached
        }
        let parts = ((result.data["candidates"] as? [[String: Any]])?.first?["content"]
            as? [String: Any])?["parts"] as? [[String: Any]]
        let joined = parts?.compactMap { $0["text"] as? String }.joined() ?? ""
        let output = joined.trimmingCharacters(in: .whitespacesAndNewlines)
        if !output.isEmpty {
            return Self.cleanOutput(output, inputMode: inputMode)
        }
        throw ProviderErrorMapper.error(
            status: result.status, data: result.data,
            providerName: Providers.info(for: .gemini).name, model: model)
    }

    func openRouter(
        _ text: String, _ prompt: String, _ model: String,
        _ inputMode: RequestInputMode, _ outputLimit: Int,
        _ credentialProvider: (String) throws -> String
    ) async throws -> String {
        let key = try await required(ProviderID.openrouter, credentialProvider)
        let result = try await requestJSON(
            url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!,
            headers: ["Authorization": "Bearer \(key)", "X-Title": "Plyph"],
            body: Self.openAIBody(model, prompt, text, inputMode, outputLimit))
        return try outputOrError(
            result, providerName: Providers.info(for: .openrouter).name, model: model,
            inputMode: inputMode)
    }

    func vercel(
        _ text: String, _ prompt: String, _ model: String,
        _ inputMode: RequestInputMode, _ outputLimit: Int,
        _ credentialProvider: (String) throws -> String
    ) async throws -> String {
        let key = try await required(ProviderID.vercel, credentialProvider)
        let result = try await requestJSON(
            url: URL(string: "https://ai-gateway.vercel.sh/v1/chat/completions")!,
            headers: ["Authorization": "Bearer \(key)"],
            body: Self.openAIBody(model, prompt, text, inputMode, outputLimit))
        return try outputOrError(
            result, providerName: Providers.info(for: .vercel).name, model: model,
            inputMode: inputMode)
    }

    func cerebras(
        _ text: String, _ prompt: String, _ model: String,
        _ inputMode: RequestInputMode, _ outputLimit: Int,
        _ credentialProvider: (String) throws -> String
    ) async throws -> String {
        let key = try await required(ProviderID.cerebras, credentialProvider)
        let result = try await requestJSON(
            url: URL(string: "https://api.cerebras.ai/v1/chat/completions")!,
            headers: ["Authorization": "Bearer \(key)"],
            body: Self.openAIBody(
                model, prompt, text, inputMode, outputLimit, cerebras: true))
        return try outputOrError(
            result, providerName: Providers.info(for: .cerebras).name, model: model,
            inputMode: inputMode)
    }

    func required(
        _ provider: ProviderID, _ credentialProvider: (String) throws -> String
    ) async throws -> String {
        let value: String
        do {
            value = try credentialProvider(provider.rawValue)
        } catch let error as KeychainStore.KeychainError {
            throw PromptError.keychainUnavailable(error.status)
        } catch {
            throw error
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if provider == .cloudflare {
                throw PromptError.network("Add a Cloudflare Workers AI API token in Settings.")
            }
            throw PromptError.missingCredential(Providers.info(for: provider).name)
        }
        return trimmed
    }
}
