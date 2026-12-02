import CryptoKit
import Foundation
import Security

struct JwkKey: Codable, Equatable {
    let kid: String?
    let kty: String?
    let alg: String?
    let use: String?
    let keyOps: [String]?
    let n: String?
    let e: String?

    enum CodingKeys: String, CodingKey {
        case kid, kty, alg, use, n, e
        case keyOps = "key_ops"
    }
}

struct IdTokenClaims: Equatable {
    let iss: String
    let aud: [String]
    let azp: String?
    let exp: Double
    let nbf: Double?
    let sub: String
    let nonce: String?
    let email: String?
    let emailVerified: Bool?
}

struct ChatGptServiceError: LocalizedError, Equatable {
    let message: String
    let oauthCode: String?

    var errorDescription: String? { message }
}

enum ChatGptProtocol {
    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

    private static let base64URLAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decodeBase64URL(_ value: String?) throws -> Data {
        guard let value, !value.isEmpty, value.count % 4 != 1,
              value.unicodeScalars.allSatisfy({ base64URLAllowed.contains($0) })
        else {
            throw ChatGptServiceError(message: "Invalid sign-in token encoding.", oauthCode: nil)
        }
        var padded = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = padded.count % 4
        if rem > 0 {
            padded += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: padded), base64URL(data) == value else {
            throw ChatGptServiceError(message: "Invalid sign-in token encoding.", oauthCode: nil)
        }
        return data
    }

    static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    static func rsaPublicKeyDER(modulus: Data, exponent: Data) -> Data {
        func derInteger(_ raw: Data) -> Data {
            var bytes = Array(raw)
            while bytes.count > 1 && bytes[0] == 0x00 {
                bytes.removeFirst()
            }
            if let first = bytes.first, (first & 0x80) != 0 {
                bytes.insert(0x00, at: 0)
            }
            return Data([0x02]) + derLength(bytes.count) + Data(bytes)
        }

        func derLength(_ length: Int) -> Data {
            if length < 0x80 {
                return Data([UInt8(length)])
            }
            var lenBytes: [UInt8] = []
            var remaining = length
            while remaining > 0 {
                lenBytes.insert(UInt8(remaining & 0xFF), at: 0)
                remaining >>= 8
            }
            return Data([0x80 | UInt8(lenBytes.count)]) + Data(lenBytes)
        }

        let seqContent = derInteger(modulus) + derInteger(exponent)
        return Data([0x30]) + derLength(seqContent.count) + seqContent
    }

    static func verifyIDToken(
        _ token: String?,
        keys: [JwkKey],
        clientID: String,
        nonce: String? = nil,
        subject: String? = nil,
        nowSeconds: Double? = nil
    ) throws -> IdTokenClaims {
        let now = nowSeconds ?? Date().timeIntervalSince1970
        guard let token, !token.isEmpty, token.count <= 32_768 else {
            throw ChatGptServiceError(message: "Invalid sign-in token.", oauthCode: nil)
        }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else {
            throw ChatGptServiceError(message: "Invalid sign-in token.", oauthCode: nil)
        }

        let headerData = try decodeBase64URL(parts[0])
        guard let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any] else {
            throw ChatGptServiceError(message: "Invalid sign-in token.", oauthCode: nil)
        }

        let alg = header["alg"] as? String
        let kid = header["kid"] as? String
        let hasCrit: Bool = {
            guard let crit = header["crit"] else { return false }
            if crit is NSNull { return false }
            if let b = crit as? Bool, b == false { return false }
            return true
        }()
        let b64False = (header["b64"] as? Bool) == false

        guard alg == "RS256", let kid, !kid.isEmpty, !hasCrit, !b64False else {
            throw ChatGptServiceError(message: "Unsupported sign-in signature.", oauthCode: nil)
        }

        let matches = keys.filter { key in
            key.kid == kid
                && key.kty == "RSA"
                && (key.alg == nil || key.alg == "" || key.alg == "RS256")
                && (key.use == nil || key.use == "" || key.use == "sig")
                && (key.keyOps == nil || key.keyOps!.contains("verify"))
        }
        guard matches.count == 1 else {
            throw ChatGptServiceError(message: "The sign-in signing key could not be verified.", oauthCode: nil)
        }

        let modulus = try decodeBase64URL(matches[0].n)
        let exponent = try decodeBase64URL(matches[0].e)
        let signature = try decodeBase64URL(parts[2])

        guard modulus.count >= 256, modulus.count <= 1024,
              let firstMod = modulus.first, firstMod >= 128,
              signature.count == modulus.count,
              exponent.count >= 1, exponent.count <= 4
        else {
            throw ChatGptServiceError(message: "Invalid sign-in signing key.", oauthCode: nil)
        }

        let der = rsaPublicKeyDER(modulus: modulus, exponent: exponent)
        let keyAttrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: modulus.count * 8,
        ]
        var cfError: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(der as CFData, keyAttrs as CFDictionary, &cfError) else {
            throw ChatGptServiceError(message: "Invalid sign-in signing key.", oauthCode: nil)
        }

        let signingInput = Data("\(parts[0]).\(parts[1])".utf8)
        let verified = SecKeyVerifySignature(
            secKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            signingInput as CFData,
            signature as CFData,
            &cfError)
        guard verified else {
            throw ChatGptServiceError(message: "The sign-in signature is invalid.", oauthCode: nil)
        }

        let claimsData = try decodeBase64URL(parts[1])
        guard let claims = try? JSONSerialization.jsonObject(with: claimsData) as? [String: Any] else {
            throw ChatGptServiceError(
                message: "The sign-in identity could not be verified. Please sign in again.",
                oauthCode: nil)
        }

        let iss = claims["iss"] as? String ?? ""
        var audiences: [String] = []
        if let audStr = claims["aud"] as? String {
            audiences.append(audStr)
        } else if let audArr = claims["aud"] as? [Any] {
            for item in audArr {
                if let s = item as? String {
                    audiences.append(s)
                } else {
                    audiences.append("__invalid__")
                }
            }
        }

        let hasAzp = claims["azp"] != nil
        let azp: String? = hasAzp ? ((claims["azp"] as? String) ?? "__invalid__") : nil
        let exp = (claims["exp"] as? NSNumber)?.doubleValue ?? Double.nan
        let nbf: Double? = {
            guard let raw = claims["nbf"] else { return nil }
            return (raw as? NSNumber)?.doubleValue ?? Double.nan
        }()
        let sub = claims["sub"] as? String ?? ""
        let claimNonce = claims["nonce"] as? String
        let email = claims["email"] as? String
        let emailVerified = claims["email_verified"] as? Bool

        if iss != issuer
            || !audiences.contains(clientID)
            || (hasAzp && azp != clientID)
            || (audiences.count > 1 && azp != clientID)
            || !exp.isFinite || exp <= now
            || (nbf != nil && (!nbf!.isFinite || nbf! > now + 60))
            || sub.isEmpty
            || (nonce != nil && claimNonce != nonce)
            || (subject != nil && sub != subject)
        {
            throw ChatGptServiceError(
                message: "The sign-in identity could not be verified. Please sign in again.",
                oauthCode: nil)
        }

        return IdTokenClaims(
            iss: iss,
            aud: audiences,
            azp: azp,
            exp: exp,
            nbf: nbf,
            sub: sub,
            nonce: claimNonce,
            email: email,
            emailVerified: emailVerified)
    }

    static func callbackResult(
        query: [String: String],
        state: String,
        clientID: String? = nil
    ) throws -> (clientID: String, code: String) {
        guard query["state"] == state else {
            throw ChatGptServiceError(message: "Invalid sign-in state.", oauthCode: nil)
        }
        if let err = query["error"], !err.isEmpty {
            throw ChatGptServiceError(
                message: err == "access_denied"
                    ? "ChatGPT sign-in was declined."
                    : "ChatGPT sign-in failed.",
                oauthCode: err)
        }
        let issued = (query["client_id"]?.isEmpty == false) ? query["client_id"] : clientID
        let code = query["code"] ?? ""
        let validClientID: Bool = {
            guard let issued, !issued.isEmpty, issued != "dynamic_agent_client",
                  issued.count <= 256,
                  issued.unicodeScalars.allSatisfy({ base64URLAllowed.contains($0) })
            else { return false }
            if let expected = clientID, !expected.isEmpty, issued != expected {
                return false
            }
            return true
        }()
        guard validClientID, let finalClientID = issued, !code.isEmpty else {
            throw ChatGptServiceError(
                message: "ChatGPT registration was incomplete or changed accounts. Try signing in again.",
                oauthCode: nil)
        }
        return (finalClientID, code)
    }

    static func chatGptError(code: String?, status: Int = 0) -> ChatGptServiceError {
        if code == "subscription_sharing_usage_limit_exceeded"
            || code == "subscription_sharing_usage_unavailable"
            || status == 429
        {
            return ChatGptServiceError(
                message: "ChatGPT usage is unavailable or a limit was reached. Open Manage usage in Plyph settings.",
                oauthCode: code)
        }
        if code == "invalid_grant" || status == 401 {
            return ChatGptServiceError(
                message: "Your ChatGPT connection expired. Continue with ChatGPT in Plyph settings.",
                oauthCode: code)
        }
        if status == 403 {
            return ChatGptServiceError(
                message: "ChatGPT plan access was denied. Check permissions in ChatGPT settings.",
                oauthCode: code)
        }
        return ChatGptServiceError(
            message: status > 0
                ? "ChatGPT could not complete the request (\(status)). Try again."
                : "ChatGPT could not complete the response. Try again.",
            oauthCode: code)
    }
}

final class ResponsesStream {
    private var buffer = ""
    private var totalSize = 0
    private var output = ""
    private var items: [Int: [String: Any]] = [:]
    private var completed = false

    func feed(_ chunk: String) throws {
        totalSize += chunk.utf8.count
        if totalSize > 8 * 1024 * 1024 {
            throw ChatGptServiceError(
                message: "The ChatGPT response is too large. Select less text.",
                oauthCode: nil)
        }

        buffer += chunk.replacingOccurrences(of: "\r\n", with: "\n")
        while let boundary = buffer.range(of: "\n\n") {
            let frame = String(buffer[..<boundary.lowerBound])
            buffer = String(buffer[boundary.upperBound...])

            let dataLines = frame
                .components(separatedBy: "\n")
                .filter { $0.hasPrefix("data:") }
                .map { line -> String in
                    let rest = String(line.dropFirst(5))
                    return rest.hasPrefix(" ") ? String(rest.dropFirst()) : rest
                }
            let payload = dataLines.joined(separator: "\n")
            if payload.isEmpty || payload == "[DONE]" { continue }

            guard let data = payload.data(using: .utf8),
                  let ev = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            let type = ev["type"] as? String
            if type == "error" || type == "response.failed" {
                let code = (ev["code"] as? String)
                    ?? ((ev["error"] as? [String: Any])?["code"] as? String)
                    ?? (((ev["response"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String)
                throw ChatGptProtocol.chatGptError(code: code)
            }

            if type == "response.incomplete" {
                throw ChatGptServiceError(
                    message: "ChatGPT returned an incomplete response. Try a shorter request.",
                    oauthCode: nil)
            }

            if type == "response.output_item.done",
               let item = ev["item"] as? [String: Any],
               (item["type"] as? String) == "message",
               let idx = ev["output_index"] as? Int,
               idx >= 0
            {
                items[idx] = item
            }

            if type == "response.completed" {
                guard let resp = ev["response"] as? [String: Any],
                      (resp["status"] as? String) == "completed"
                else {
                    throw ChatGptServiceError(
                        message: "ChatGPT did not complete the response.",
                        oauthCode: nil)
                }

                let outputItems: [[String: Any]]
                if let outArr = resp["output"] as? [[String: Any]], !outArr.isEmpty {
                    outputItems = outArr
                } else {
                    outputItems = items.keys.sorted().compactMap { items[$0] }
                }

                var text = ""
                for item in outputItems {
                    guard (item["type"] as? String) == "message",
                          let contentArr = item["content"] as? [[String: Any]]
                    else { continue }
                    for part in contentArr {
                        let pType = part["type"] as? String
                        if pType == "output_text", let s = part["text"] as? String {
                            text += s
                        } else if pType == "refusal", let s = part["refusal"] as? String {
                            text += s
                        }
                    }
                }
                output = text
                completed = true
            }
        }
    }

    func finish() throws -> String {
        guard completed else {
            throw ChatGptServiceError(
                message: "ChatGPT disconnected before completing the response. Nothing was replaced.",
                oauthCode: nil)
        }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ChatGptServiceError(message: "ChatGPT returned no text.", oauthCode: nil)
        }
        return trimmed
    }
}
