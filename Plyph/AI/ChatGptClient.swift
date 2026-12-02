import AppKit
import Darwin
import Foundation
import Security

struct ChatGptAccountProfile: Codable, Equatable {
    var clientID: String
    var subject: String?
    var email: String?
    var accessToken: String?
    var refreshToken: String?
    var idToken: String?
    var expiresAt: Double?
    var scopes: [String]?

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case subject
        case email
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case idToken = "id_token"
        case expiresAt = "expires_at"
        case scopes
    }
}

struct ChatGptCredentialRecord: Codable, Equatable {
    var hostID: String?
    var profiles: [String: ChatGptAccountProfile]

    enum CodingKeys: String, CodingKey {
        case hostID = "host_id"
        case profiles
    }

    init(hostID: String? = nil, profiles: [String: ChatGptAccountProfile] = [:]) {
        self.hostID = hostID
        self.profiles = profiles
    }
}

struct ChatGptAccountSummary: Identifiable, Equatable {
    let id: String
    let label: String
    let connected: Bool
    let authorized: Bool
}

actor ChatGptClient {
    static let shared = ChatGptClient()
    static let keychainAccount = "chatgpt-accounts"
    static let usageSettingsURL = URL(string: "https://chatgpt.com/#settings/DataControls")!

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()

    // MARK: - Keychain persistence

    private func readCredentials() throws -> ChatGptCredentialRecord {
        let raw = try KeychainStore.read(provider: Self.keychainAccount)
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ChatGptCredentialRecord()
        }
        guard let data = raw.data(using: .utf8),
              let record = try? JSONDecoder().decode(ChatGptCredentialRecord.self, from: data)
        else {
            throw ChatGptServiceError(
                message: "The saved ChatGPT connection is invalid. Sign out or remove the Plyph ChatGPT Keychain entry.",
                oauthCode: nil)
        }
        return record
    }

    private func saveCredentials(_ record: ChatGptCredentialRecord) throws {
        let data = try JSONEncoder().encode(record)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        try KeychainStore.write(json, provider: Self.keychainAccount)
    }

    // MARK: - Accounts

    func accounts() throws -> [ChatGptAccountSummary] {
        let record = try readCredentials()
        return record.profiles.map { id, profile in
            let suffix = id.count <= 6 ? id : String(id.suffix(6))
            let name = (profile.email?.isEmpty == false) ? profile.email! : "ChatGPT account"
            let connected = !(profile.refreshToken ?? "").isEmpty
            let authorized = profile.scopes?.contains("chatgpt.tokens.use.direct") == true
            return ChatGptAccountSummary(
                id: id,
                label: "\(name) · \(suffix)",
                connected: connected,
                authorized: authorized)
        }
        .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    // MARK: - Sign in (OAuth 2.0 PKCE + localhost callback)

    func signIn(clientID: String? = nil) async throws -> (id: String, authorized: Bool) {
        var record = try readCredentials()
        if record.hostID?.isEmpty ?? true {
            record.hostID = "urn:uuid:\(UUID().uuidString.lowercased())"
            try saveCredentials(record)
        }
        let hostID = record.hostID!
        var previousProfile: ChatGptAccountProfile?
        if let clientID, !clientID.isEmpty {
            guard let existing = record.profiles[clientID] else {
                throw ChatGptServiceError(
                    message: "Select a saved ChatGPT account or add a new account.",
                    oauthCode: nil)
            }
            previousProfile = existing
        }

        let state = randomToken()
        let nonce = randomToken()
        let verifier = randomToken()
        let challenge = ChatGptProtocol.base64URL(ChatGptProtocol.sha256(Data(verifier.utf8)))

        let listener = try LoopbackOAuthListener()
        defer { listener.close() }
        let port = listener.port
        let redirectURI = "http://127.0.0.1:\(port)/auth/callback"

        var params: [(String, String)] = [
            ("client_id", clientID ?? "dynamic_agent_client"),
            ("ext_agent_host_id", hostID),
            ("response_type", "code"),
            ("redirect_uri", redirectURI),
            ("scope", ChatGptProtocol.scopes),
            ("resource", ChatGptProtocol.resource),
            ("state", state),
            ("nonce", nonce),
            ("code_challenge_method", "S256"),
            ("code_challenge", challenge),
        ]
        if clientID == nil || clientID?.isEmpty == true {
            params.append(("agent_name_hint", "Plyph"))
        } else if let email = previousProfile?.email, !email.isEmpty {
            params.append(("login_hint", email))
        }

        let authURLString = "\(ChatGptProtocol.issuer)/api/accounts/authorize?\(formEncode(params))"
        guard let authURL = URL(string: authURLString) else {
            throw ChatGptServiceError(message: "Invalid ChatGPT sign-in address.", oauthCode: nil)
        }

        let opened = await MainActor.run { NSWorkspace.shared.open(authURL) }
        guard opened else {
            throw ChatGptServiceError(message: "Could not open your browser.", oauthCode: nil)
        }

        let callback = try await listener.waitForCallback(
            expectedState: state,
            expectedClientID: clientID,
            timeoutSeconds: 180)

        let tokenBody: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("client_id", callback.clientID),
            ("code", callback.code),
            ("code_verifier", verifier),
            ("redirect_uri", redirectURI),
            ("resource", ChatGptProtocol.resource),
        ]

        let tokens = try await requestJSON(
            urlString: "\(ChatGptProtocol.issuer)/api/accounts/oauth/token",
            formBody: tokenBody)

        let identity = try await validateTokens(
            tokens,
            clientID: callback.clientID,
            nonce: nonce,
            subject: previousProfile?.subject)

        let profile = try buildTokenProfile(
            tokens: tokens,
            previous: ChatGptAccountProfile(clientID: callback.clientID),
            identity: identity)

        var updatedRecord = try readCredentials()
        if let existing = updatedRecord.profiles[callback.clientID],
           let existingSub = existing.subject, !existingSub.isEmpty,
           existingSub != profile.subject
        {
            throw ChatGptServiceError(
                message: "The ChatGPT account identity changed. Add it as a new account.",
                oauthCode: nil)
        }
        updatedRecord.profiles[callback.clientID] = profile
        try saveCredentials(updatedRecord)

        let authorized = profile.scopes?.contains("chatgpt.tokens.use.direct") == true
        return (callback.clientID, authorized)
    }

    // MARK: - Token access & refresh

    func getAccessToken(accountID: String) async throws -> (id: String, token: String) {
        guard !accountID.isEmpty else {
            throw ChatGptServiceError(
                message: "Continue with ChatGPT in Plyph settings first.",
                oauthCode: nil)
        }
        var record = try readCredentials()
        guard var profile = record.profiles[accountID],
              let refreshToken = profile.refreshToken, !refreshToken.isEmpty
        else {
            throw ChatGptServiceError(
                message: "Continue with ChatGPT in Plyph settings to reconnect.",
                oauthCode: nil)
        }
        guard profile.scopes?.contains("chatgpt.tokens.use.direct") == true else {
            throw ChatGptServiceError(
                message: "ChatGPT plan access was not granted. Continue with ChatGPT and allow plan usage.",
                oauthCode: nil)
        }

        let now = Date().timeIntervalSince1970
        if (profile.accessToken?.isEmpty ?? true)
            || profile.expiresAt == nil
            || (profile.expiresAt! < now + 60)
        {
            do {
                let refreshParams: [(String, String)] = [
                    ("grant_type", "refresh_token"),
                    ("client_id", accountID),
                    ("refresh_token", refreshToken),
                    ("resource", ChatGptProtocol.resource),
                ]
                let tokens = try await requestJSON(
                    urlString: "\(ChatGptProtocol.issuer)/api/accounts/oauth/token",
                    formBody: refreshParams)
                var identity: IdTokenClaims?
                if tokens["id_token"] is String {
                    identity = try await validateTokens(
                        tokens,
                        clientID: accountID,
                        nonce: nil,
                        subject: profile.subject)
                }
                profile = try buildTokenProfile(tokens: tokens, previous: profile, identity: identity)
                record.profiles[accountID] = profile
                try saveCredentials(record)
            } catch let err as ChatGptServiceError where err.oauthCode == "invalid_grant" {
                record.profiles[accountID] = ChatGptAccountProfile(
                    clientID: accountID,
                    subject: profile.subject,
                    email: profile.email)
                try saveCredentials(record)
                throw err
            }
        }

        guard profile.scopes?.contains("chatgpt.tokens.use.direct") == true,
              let accessToken = profile.accessToken, !accessToken.isEmpty
        else {
            throw ChatGptServiceError(
                message: "ChatGPT plan access is not enabled for this connection.",
                oauthCode: nil)
        }

        return (accountID, accessToken)
    }

    // MARK: - Sign out

    @discardableResult
    func signOut(accountID: String) async throws -> Bool {
        var record = try readCredentials()
        guard let profile = record.profiles[accountID] else { return true }

        var revoked = (profile.refreshToken?.isEmpty ?? true)
        if let refresh = profile.refreshToken, !refresh.isEmpty {
            do {
                let discovery = try await requestJSON(
                    urlString: "\(ChatGptProtocol.issuer)/.well-known/openid-configuration")
                if let revEndpoint = discovery["revocation_endpoint"] as? String,
                   revEndpoint.hasPrefix("\(ChatGptProtocol.issuer)/")
                {
                    _ = try await requestJSON(
                        urlString: revEndpoint,
                        formBody: [
                            ("token", refresh),
                            ("token_type_hint", "refresh_token"),
                            ("client_id", accountID),
                        ])
                    revoked = true
                }
            } catch {
                // Always clear local credentials even if network revocation fails
            }
        }

        record.profiles.removeValue(forKey: accountID)
        try saveCredentials(record)
        return revoked
    }

    // MARK: - Models

    func fetchModels(accountID: String) async throws -> [ModelOption] {
        let access = try await getAccessToken(accountID: accountID)
        let data = try await requestJSON(
            urlString: "\(ChatGptProtocol.resource)/models",
            bearerToken: access.token)
        guard let models = data["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { entry in
            guard (entry["visibility"] as? String) == "list",
                  let slug = entry["slug"] as? String, !slug.isEmpty
            else { return nil }
            let display = (entry["display_name"] as? String) ?? slug
            return ModelOption(id: slug, name: display)
        }
    }

    // MARK: - Transform (/v1/responses SSE)

    func transform(
        text: String,
        instructions: String,
        model: String,
        accountID: String,
        thinkingEffort: String
    ) async throws -> String {
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatGptServiceError(
                message: "Choose a ChatGPT model in Plyph settings first.",
                oauthCode: nil)
        }
        let access = try await getAccessToken(accountID: accountID)

        var body: [String: Any] = [
            "model": model,
            "instructions": instructions,
            "input": [[
                "role": "user",
                "content": text,
            ]],
            "store": false,
            "stream": true,
        ]
        let effort = thinkingEffort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if effort == "low" || effort == "medium" || effort == "high" {
            body["reasoning"] = ["effort": effort]
        }

        let urlString = "\(ChatGptProtocol.resource)/responses"
        let url = try validateServiceURL(urlString)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(access.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status < 200 || status >= 300 {
            var errorData = Data()
            for try await byte in bytes {
                errorData.append(byte)
                if errorData.count > 65_536 { break }
            }
            var code: String?
            if let parsed = try? JSONSerialization.jsonObject(with: errorData) as? [String: Any] {
                if let s = parsed["error"] as? String {
                    code = s
                } else if let obj = parsed["error"] as? [String: Any] {
                    code = obj["code"] as? String
                }
            }
            throw ChatGptProtocol.chatGptError(code: code, status: status)
        }

        let parser = ResponsesStream()
        var lineBuffer = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            lineBuffer.append(byte)
            if byte == 0x0A { // '\n'
                if let str = String(data: lineBuffer, encoding: .utf8) {
                    try parser.feed(str)
                }
                lineBuffer.removeAll(keepingCapacity: true)
            }
        }
        if !lineBuffer.isEmpty, let str = String(data: lineBuffer, encoding: .utf8) {
            try parser.feed(str)
        }
        return try parser.finish()
    }

    // MARK: - Helpers

    private func validateTokens(
        _ tokens: [String: Any],
        clientID: String,
        nonce: String?,
        subject: String?
    ) async throws -> IdTokenClaims {
        let jwks = try await requestJSON(urlString: "\(ChatGptProtocol.issuer)/.well-known/jwks.json")
        var keys: [JwkKey] = []
        if let rawKeys = jwks["keys"],
           let keyData = try? JSONSerialization.data(withJSONObject: rawKeys),
           let decoded = try? JSONDecoder().decode([JwkKey].self, from: keyData)
        {
            keys = decoded
        }
        let idToken = tokens["id_token"] as? String
        return try ChatGptProtocol.verifyIDToken(
            idToken,
            keys: keys,
            clientID: clientID,
            nonce: nonce,
            subject: subject)
    }

    private func buildTokenProfile(
        tokens: [String: Any],
        previous: ChatGptAccountProfile,
        identity: IdTokenClaims?
    ) throws -> ChatGptAccountProfile {
        let scopes: [String]
        if let scopeStr = tokens["scope"] as? String {
            scopes = scopeStr.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        } else {
            scopes = previous.scopes ?? []
        }

        let tokenType = tokens["token_type"] as? String ?? ""
        let accessToken = tokens["access_token"] as? String ?? ""
        let expiresIn = (tokens["expires_in"] as? NSNumber)?.doubleValue ?? Double.nan
        let refreshToken = (tokens["refresh_token"] as? String) ?? previous.refreshToken ?? ""
        let idToken = (tokens["id_token"] as? String) ?? previous.idToken

        guard tokenType.caseInsensitiveCompare("bearer") == .orderedSame,
              !accessToken.isEmpty,
              expiresIn.isFinite, expiresIn > 0,
              !refreshToken.isEmpty
        else {
            throw ChatGptServiceError(
                message: "ChatGPT returned an incomplete connection. Please sign in again.",
                oauthCode: nil)
        }

        let email: String
        if identity?.emailVerified == false {
            email = ""
        } else {
            email = identity?.email ?? previous.email ?? ""
        }

        return ChatGptAccountProfile(
            clientID: previous.clientID,
            subject: identity?.sub ?? previous.subject,
            email: email,
            accessToken: accessToken,
            refreshToken: refreshToken,
            idToken: idToken,
            expiresAt: Date().timeIntervalSince1970 + expiresIn,
            scopes: scopes)
    }

    private func validateServiceURL(_ urlString: String) throws -> URL {
        guard let url = URL(string: urlString),
              url.scheme == "https",
              (url.host == "auth.openai.com" || url.host == "api.openai.com"),
              url.user == nil, url.password == nil,
              (url.port == nil || url.port == 443)
        else {
            throw ChatGptServiceError(message: "Invalid ChatGPT service address.", oauthCode: nil)
        }
        return url
    }

    private func requestJSON(
        urlString: String,
        formBody: [(String, String)]? = nil,
        bearerToken: String? = nil
    ) async throws -> [String: Any] {
        let url = try validateServiceURL(urlString)
        var request = URLRequest(url: url)
        request.httpMethod = formBody == nil ? "GET" : "POST"
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        if let formBody {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(formEncode(formBody).utf8)
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let parsed: [String: Any]
        if data.isEmpty {
            parsed = [:]
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            parsed = obj
        } else {
            throw ChatGptProtocol.chatGptError(code: nil, status: status)
        }

        if status < 200 || status >= 300 {
            let code = (parsed["error"] as? String)
                ?? ((parsed["error"] as? [String: Any])?["code"] as? String)
            throw ChatGptProtocol.chatGptError(code: code, status: status)
        }
        return parsed
    }

    private func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return ChatGptProtocol.base64URL(Data(bytes))
    }

    private func formEncode(_ pairs: [(String, String)]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=/?:#[]@!$'()*,;")
        return pairs.map { k, v in
            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }
}

// MARK: - Loopback OAuth Listener

private final class LoopbackOAuthListener {
    private var serverFD: Int32 = -1
    let port: UInt16

    init() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw ChatGptServiceError(message: "Could not start local sign-in listener.", oauthCode: nil)
        }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(fd, 4) == 0 else {
            Darwin.close(fd)
            throw ChatGptServiceError(message: "Could not bind local sign-in listener.", oauthCode: nil)
        }

        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                getsockname(fd, sockPtr, &len)
            }
        }
        self.serverFD = fd
        self.port = UInt16(bigEndian: boundAddr.sin_port)
    }

    func close() {
        if serverFD >= 0 {
            Darwin.close(serverFD)
            serverFD = -1
        }
    }

    deinit { close() }

    func waitForCallback(
        expectedState: String,
        expectedClientID: String?,
        timeoutSeconds: TimeInterval
    ) async throws -> (clientID: String, code: String) {
        let fd = serverFD
        let listenPort = port
        let deadline = Date().addingTimeInterval(timeoutSeconds)

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                while true {
                    let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
                    if remainingMs <= 0 {
                        continuation.resume(throwing: ChatGptServiceError(
                            message: "ChatGPT sign-in timed out. Try again.",
                            oauthCode: nil))
                        return
                    }

                    var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                    let ready = poll(&pfd, 1, min(remainingMs, 500))
                    if ready < 0 {
                        continuation.resume(throwing: ChatGptServiceError(
                            message: "ChatGPT sign-in cancelled.",
                            oauthCode: nil))
                        return
                    }
                    if ready == 0 { continue }

                    var clientAddr = sockaddr_in()
                    var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                            Darwin.accept(fd, sockPtr, &addrLen)
                        }
                    }
                    if clientFD < 0 { continue }
                    defer { Darwin.close(clientFD) }

                    var recvBuf = [UInt8](repeating: 0, count: 8192)
                    let count = Darwin.recv(clientFD, &recvBuf, recvBuf.count, 0)
                    guard count > 0 else { continue }
                    let rawRequest = String(decoding: recvBuf[0..<count], as: UTF8.self)
                    let lines = rawRequest.components(separatedBy: "\r\n")
                    guard let requestLine = lines.first else { continue }
                    let parts = requestLine.split(separator: " ").map(String.init)
                    let method = parts.count > 0 ? parts[0] : ""
                    let target = parts.count > 1 ? parts[1] : "/"

                    var hostHeader = ""
                    for line in lines.dropFirst() {
                        if line.lowercased().hasPrefix("host:") {
                            hostHeader = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                            break
                        }
                    }

                    let components = URLComponents(string: "http://127.0.0.1:\(listenPort)\(target)")
                    let path = components?.path ?? ""
                    var query: [String: String] = [:]
                    for item in components?.queryItems ?? [] {
                        query[item.name] = item.value ?? ""
                    }

                    let valid = method == "GET"
                        && path == "/auth/callback"
                        && query["state"] == expectedState
                        && hostHeader == "127.0.0.1:\(listenPort)"

                    let bodyText = valid
                        ? "Return to Plyph to finish connecting your ChatGPT account."
                        : "Invalid sign-in callback."
                    let statusLine = valid ? "200 OK" : "400 Bad Request"
                    let response =
                        "HTTP/1.1 \(statusLine)\r\n"
                        + "Content-Type: text/plain; charset=utf-8\r\n"
                        + "Cache-Control: no-store\r\n"
                        + "Content-Security-Policy: default-src 'none'\r\n"
                        + "Content-Length: \(bodyText.utf8.count)\r\n"
                        + "Connection: close\r\n\r\n"
                        + bodyText
                    _ = response.withCString { cstr in
                        Darwin.send(clientFD, cstr, strlen(cstr), 0)
                    }

                    if !valid { continue }

                    do {
                        let res = try ChatGptProtocol.callbackResult(
                            query: query,
                            state: expectedState,
                            clientID: expectedClientID)
                        continuation.resume(returning: res)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                    return
                }
            }
        }
    }
}
