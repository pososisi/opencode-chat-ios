import Foundation

/// Wire models for OpenCode v2's native integrations API. No OAuth access or
/// refresh token is requested or decoded by the phone.
enum OpenCodeProviderOAuth {
    struct Response<Value: Decodable>: Decodable { let data: Value }
    struct Integration: Decodable {
        let id: String
        let name: String
        let methods: [Method]
        let connections: [Connection]
        var oauthMethods: [OAuthProviderMethod] {
            methods.compactMap { method in
                guard method.type == "oauth", let methodID = method.id, let label = method.label,
                      Self.validPart(id), Self.validPart(methodID), let prompts = method.prompts else { return nil }
                let item = OAuthProviderMethod(providerID: id, name: name, methodID: methodID, label: label, prompts: prompts, connected: oauthConnected)
                return item.isValid ? item : nil
            }
        }
        var oauthConnected: Bool {
            connections.contains { $0.type == "credential" && $0.method == "oauth" && $0.id?.isEmpty == false && $0.status == nil }
        }
        static func validPart(_ value: String) -> Bool { OpenCodeProviderOAuth.validPart(value) }
    }
    struct Connection: Decodable {
        struct Status: Decodable { let status: String }
        let type: String
        let id: String?
        let method: String?
        let status: Status?
    }
    struct Method: Decodable {
        let type: String
        let id: String?
        let label: String?
        let form: [Field]?
        let unsupportedForm: Bool
        enum CodingKeys: String, CodingKey { case type, id, label, form }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try c.decode(String.self, forKey: .type)
            id = try? c.decode(String.self, forKey: .id)
            label = try? c.decode(String.self, forKey: .label)
            form = try? c.decode([Field].self, forKey: .form)
            unsupportedForm = c.contains(.form) && form == nil
        }
        var prompts: [OAuthProviderPrompt]? {
            guard !unsupportedForm else { return nil }
            let fields = form ?? []
            let prompts = fields.compactMap(\.prompt)
            guard prompts.count == fields.count, Set(prompts.map(\.id)).count == prompts.count else { return nil }
            return prompts
        }
        func answer(_ input: [String: String]) -> [String: String]? {
            guard let prompts, Set(input.keys).isSubset(of: Set(prompts.map(\.id))) else { return nil }
            var output: [String: String] = [:]
            for field in form ?? [] {
                guard let value = input[field.key], !value.isEmpty else {
                    if field.required == true { return nil }
                    continue
                }
                guard value.utf8.count <= 4096, !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                      value.count >= (field.minLength ?? 0), value.count <= (field.maxLength ?? 4096),
                      field.options?.contains(where: { $0.value == value }) ?? true else { return nil }
                output[field.key] = value
            }
            return output
        }
    }
    struct Field: Decodable {
        struct Option: Decodable { let value: String; let label: String }
        let key: String
        let type: String
        let title: String?
        let required: Bool?
        let hidden: Bool?
        let format: String?
        let minLength: Int?
        let maxLength: Int?
        let pattern: String?
        let options: [Option]?
        let custom: Bool?
        let conditional: Bool
        enum CodingKeys: String, CodingKey {
            case key, type, title, required, hidden, format, minLength, maxLength, pattern, options, custom, when
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = try c.decode(String.self, forKey: .key)
            type = try c.decode(String.self, forKey: .type)
            title = try c.decodeIfPresent(String.self, forKey: .title)
            required = try c.decodeIfPresent(Bool.self, forKey: .required)
            hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden)
            format = try c.decodeIfPresent(String.self, forKey: .format)
            minLength = try c.decodeIfPresent(Int.self, forKey: .minLength)
            maxLength = try c.decodeIfPresent(Int.self, forKey: .maxLength)
            pattern = try c.decodeIfPresent(String.self, forKey: .pattern)
            options = try c.decodeIfPresent([Option].self, forKey: .options)
            custom = try c.decodeIfPresent(Bool.self, forKey: .custom)
            conditional = c.contains(.when)
        }
        var prompt: OAuthProviderPrompt? {
            // Complex conditional, custom-choice and pattern forms remain CLI-only.
            guard type == "string", hidden != true, !conditional, format == nil, pattern == nil,
                  custom != true, validPart(key), options?.isEmpty != true else { return nil }
            let choices = options?.map(\.value) ?? []
            guard choices.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }),
                  Set(choices).count == choices.count else { return nil }
            return OAuthProviderPrompt(id: key, label: title ?? key, options: choices)
        }
    }
    struct Attempt: Decodable {
        let attemptID: String
        let url: String
        let instructions: String
        let mode: String
        let paste: Bool?
        var authorizationURL: URL? {
            guard validPart(attemptID), ["auto", "code"].contains(mode),
                  url.utf8.count <= 8192, let parts = URLComponents(string: url), parts.scheme?.lowercased() == "https",
                  parts.host?.isEmpty == false, parts.user == nil, parts.password == nil else { return nil }
            return parts.url
        }
        var needsCode: Bool { mode == "code" || paste == true }
        func state(id: String, afterSubmission: Bool = false) -> OAuthLoginState? {
            guard let url = authorizationURL else { return nil }
            let result = OAuthLoginState(id: id, stage: .pending, authorizationURL: url,
                                          instructions: String(instructions.prefix(1024)), needsCode: needsCode && !afterSubmission, paste: paste == true && mode == "auto" && !afterSubmission)
            return result.isValid ? result : nil
        }
        func acceptsCode(_ code: String) -> Bool {
            guard needsCode, OAuthLoginState.validSubmission(code, paste: mode == "auto" && paste == true) else { return false }
            if paste == true && mode == "auto",
               let expected = URLComponents(string: url)?.queryItems?.first(where: { $0.name == "redirect_uri" })?.value,
               let target = URLComponents(string: expected), let actual = URLComponents(string: code) {
                // Match the exact native redirect target when advertised. The
                // native server remains responsible for validating OAuth state.
                return target.scheme == actual.scheme && target.host == actual.host &&
                    target.port == actual.port && target.path == actual.path
            }
            return true
        }
    }
    struct Status: Decodable {
        let status: String
    }
    static func validPart(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 256 && value != "." && value != ".." &&
            value.utf8.allSatisfy { byte in
                (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || [45, 46, 95, 126].contains(byte)
            }
    }
}
