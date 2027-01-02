import Foundation

struct OAuthCatalogPresentation: Identifiable, Equatable {
    let id = UUID()
    let scope: String

    init?(scope: String) {
        guard !scope.isEmpty else { return nil }
        self.scope = scope
    }
}

enum OAuthCatalogAccess: Equatable {
    case ready, scopeChanged, offline, inactive

    static func resolve(expectedScope: String, activeScope: String, online: Bool, foreground: Bool) -> Self {
        guard !expectedScope.isEmpty, expectedScope == activeScope else { return .scopeChanged }
        guard online else { return .offline }
        guard foreground else { return .inactive }
        return .ready
    }
}

struct OAuthProviderPrompt: Equatable, Identifiable {
    let id: String
    let label: String
    var options: [String] = []
    var secret: Bool = false

    var isValid: Bool {
        OAuthProviderMethod.validIdentifier(id) && OAuthProviderMethod.validLabel(label)
            && options.count <= 64 && Set(options).count == options.count
            && options.allSatisfy { OAuthProviderMethod.validLabel($0) }
    }

    init(id: String, label: String, options: [String] = [], secret: Bool = false) {
        self.id = id; self.label = label; self.options = options; self.secret = secret
    }
}

struct OAuthProviderMethod: Equatable, Identifiable {
    let providerID: String
    let name: String
    let methodID: String
    let label: String
    let prompts: [OAuthProviderPrompt]
    let connected: Bool

    init(providerID: String, name: String, methodID: String, label: String, prompts: [OAuthProviderPrompt] = [], connected: Bool = false) {
        self.providerID = providerID; self.name = name; self.methodID = methodID
        self.label = label; self.prompts = prompts; self.connected = connected
    }

    var id: String { providerID + "|" + methodID }
    var isValid: Bool {
        Self.validIdentifier(providerID) && Self.validIdentifier(methodID)
            && Self.validLabel(name) && Self.validLabel(label)
            && prompts.count <= 12 && Set(prompts.map(\.id)).count == prompts.count && prompts.allSatisfy(\.isValid)
    }

    static func validIdentifier(_ value: String) -> Bool {
        value != "." && value != ".." && value.range(of: #"^[A-Za-z0-9_.:-]{1,128}$"#, options: .regularExpression) == value.startIndex..<value.endIndex
    }

    static func validLabel(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= 256
            && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    static func parse(_ raw: [String: Any]) -> OAuthProviderMethod? {
        guard let providerID = raw["providerID"] as? String, let name = raw["name"] as? String,
              let methodID = raw["methodID"] as? String, let label = raw["label"] as? String else { return nil }
        var prompts: [OAuthProviderPrompt] = []
        if let rawPrompts = raw["prompts"] {
            guard let entries = rawPrompts as? [[String: Any]], entries.count <= 12 else { return nil }
            for entry in entries {
                guard let id = entry["id"] as? String, let label = entry["label"] as? String else { return nil }
                if entry["options"] != nil && !(entry["options"] is [String]) { return nil }
                if entry["secret"] != nil && !(entry["secret"] is Bool) { return nil }
                prompts.append(.init(id: id, label: label, options: entry["options"] as? [String] ?? [], secret: entry["secret"] as? Bool ?? false))
            }
        }
        if raw["connected"] != nil && !(raw["connected"] is Bool) { return nil }
        let method = Self(providerID: providerID, name: name, methodID: methodID, label: label,
                          prompts: prompts, connected: raw["connected"] as? Bool ?? false)
        return method.isValid ? method : nil
    }
}

enum OAuthLoginStage: String {
    case pending, connected, failed, cancelled, expired
}

struct OAuthLoginState: Equatable {
    let id: String
    let stage: OAuthLoginStage
    let authorizationURL: URL?
    let userCode: String?
    let instructions: String?
    let needsCode: Bool
    let paste: Bool

    init(id: String, stage: OAuthLoginStage, authorizationURL: URL? = nil,
         userCode: String? = nil, instructions: String? = nil, needsCode: Bool = false, paste: Bool = false) {
        self.id = id; self.stage = stage; self.authorizationURL = authorizationURL; self.userCode = userCode
        self.instructions = instructions; self.needsCode = needsCode; self.paste = paste
    }

    var isValid: Bool {
        OAuthProviderMethod.validIdentifier(id)
            && (authorizationURL.map { Self.validAuthorizationURL($0) } ?? true)
            && (userCode.map { Self.validUserCode($0) } ?? true)
            && (instructions.map { $0.utf8.count <= 2048 } ?? true)
            && (!paste || needsCode)
    }

    static func validAuthorizationURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https", let host = components.host?.lowercased(),
              host.contains("."), !host.hasSuffix(".local"), !host.hasSuffix(".internal"), !host.hasSuffix(".localhost"),
              !host.hasSuffix(".test"), !host.hasSuffix(".invalid"), !host.contains(":"), components.user == nil, components.password == nil, components.fragment == nil,
              (components.port == nil || components.port == 443), url.absoluteString.utf8.count <= 8192 else { return false }
        return host.rangeOfCharacter(from: CharacterSet.letters) != nil
            && host.range(of: #"^[a-z0-9.-]+$"#, options: .regularExpression) == host.startIndex..<host.endIndex
            && !host.split(separator: ".").allSatisfy { part in part.allSatisfy(\.isNumber) || part.hasPrefix("0x") }
    }

    /// Native device-code instructions sometimes carry the only user-visible
    /// code. Display sanitized plain text, never URL parameters or credentials.
    var displayInstructions: String? {
        guard let instructions, instructions.utf8.count <= 2048 else { return nil }
        let clean = instructions.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t" }
        let text = String(String.UnicodeScalarView(clean))
        let withoutURLs = text.replacingOccurrences(of: #"(?i)https?://[^\s<>]+|(?i)\b(?:access_token|refresh_token|client_secret|id_token|authorization)\s*[:=]\s*[^\s]+"#, with: "[…]", options: .regularExpression)
        return withoutURLs.replacingOccurrences(of: #"(?i)\b(?:sk-|gh[pousr]_|hf_|eyJ)[A-Za-z0-9._-]{8,}"#, with: "[…]", options: .regularExpression)
    }

    private static func validUserCode(_ code: String) -> Bool {
        code.range(of: #"^[A-Za-z0-9 -]{4,32}$"#, options: .regularExpression) == code.startIndex..<code.endIndex
    }

    static func parse(_ raw: [String: Any]) -> OAuthLoginState? {
        guard let id = raw["id"] as? String, let stageRaw = raw["stage"] as? String,
              let stage = OAuthLoginStage(rawValue: stageRaw) else { return nil }
        var authorizationURL: URL?
        if let value = raw["authorizationURL"] {
            guard let string = value as? String, let url = URL(string: string), validAuthorizationURL(url) else { return nil }
            authorizationURL = url
        }
        if raw["needsCode"] != nil && !(raw["needsCode"] is Bool) { return nil }
        if raw["paste"] != nil && !(raw["paste"] is Bool) { return nil }
        if raw["userCode"] != nil && !(raw["userCode"] is String) { return nil }
        if raw["instructions"] != nil && !(raw["instructions"] is String) { return nil }
        let result = Self(id: id, stage: stage, authorizationURL: authorizationURL,
                          userCode: raw["userCode"] as? String, instructions: raw["instructions"] as? String,
                          needsCode: raw["needsCode"] as? Bool ?? false, paste: raw["paste"] as? Bool ?? false)
        return result.isValid ? result : nil
    }

    static func validSubmission(_ value: String, paste: Bool) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 8192,
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        if paste {
            guard let components = URLComponents(string: value),
                  ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
                  ["localhost", "127.0.0.1", "::1", "[::1]"].contains(components.host?.lowercased() ?? ""),
                  components.user == nil, components.password == nil, components.fragment == nil,
                  let items = components.queryItems else { return false }
            let codes = items.filter { $0.name == "code" }; let states = items.filter { $0.name == "state" }
            return codes.count == 1 && states.count == 1 && codes[0].value?.isEmpty == false && states[0].value?.isEmpty == false
        }
        return value.unicodeScalars.allSatisfy { !$0.properties.isWhitespace }
    }
}

// Reviewed catalogue only. The list itself never claims a configured or supported
// login. Active methods are supplied by the exact selected engine separately.
enum ProviderOAuthCatalog {
    struct Entry: Identifiable {
        let id: String
        let name: String
        let aliases: [String]
        let cliOnly: Bool
        init(_ id: String, _ name: String, _ aliases: [String] = [], cliOnly: Bool = false) {
            self.id = id; self.name = name; self.aliases = aliases; self.cliOnly = cliOnly
        }
    }

    static let entries: [Entry] = [
        .init("openai", "ChatGPT", ["openai-codex", "chatgpt", "codex", "openai-chatgpt"]),
        .init("anthropic", "Claude", ["claude", "claude-agent", "anthropic-oauth", "claude-code"]),
        .init("github-copilot", "GitHub Copilot", ["copilot", "copilot-acp", "github-copilot-enterprise"]),
        .init("openrouter", "OpenRouter", ["openrouter-oauth"]),
        .init("nanogpt", "NanoGPT", ["nano-gpt", "nanogpt-oauth"]),
        .init("pollinations", "Pollinations", ["pollinations-ai", "pollinations-oauth"]),
        .init("thairouter", "ThaiRouter", ["thai-router", "thairouter-oauth"]),
        .init("anyrouter", "AnyRouter.dev", ["anyrouter-dev", "anyrouter-oauth"]),
        .init("bazaarlink", "BazaarLink", ["bazaar-link", "bazaarlink-oauth"]),
        .init("poe", "Poe", ["poe-oauth"]),
        .init("huggingface", "Hugging Face", ["hugging-face", "hf"]),
        .init("kilo", "Kilo Gateway", ["kilocode", "kilo-gateway"]),
        .init("xai", "Grok / xAI", ["xai-oauth", "grok", "supergrok"]),
        .init("minimax", "MiniMax", ["minimax-oauth", "minimax-cn", "minimax-portal"]),
        .init("nous", "Nous Portal", ["nous-portal"]),
        .init("digitalocean", "DigitalOcean", ["digitalocean-inference", "do-inference"]),
        .init("google", "Google AI", ["google-ultra", "google-ai-ultra", "google-ai-plan", "google-gemini", "gemini"]),
        .init("qwen", "Qwen", ["qwen-oauth", "qwen-code", "qwen-portal"], cliOnly: true),
        .init("kimi", "Kimi Code", ["kimi-code", "kimi-for-coding", "moonshot"], cliOnly: true),
        .init("gitlab", "GitLab Duo", ["gitlab-duo"]),
        .init("snowflake", "Snowflake Cortex", ["snowflake-cortex"]),
        .init("google-vertex", "Google Vertex AI", ["vertex", "vertex-ai", "google-vertex-anthropic"]),
        .init("azure", "Azure AI", ["azure-openai", "azure-ai", "azure-cognitive-services", "azure-foundry"]),
        .init("databricks", "Databricks"),
        .init("ollama", "Ollama Cloud", ["ollama-cloud"], cliOnly: true),
        .init("opencode", "OpenCode Go", ["opencode-go", "opencode-account"])
    ]

    static func entryID(for providerID: String) -> String? {
        let id = providerID.lowercased()
        return entries.first { $0.id == id || $0.aliases.contains(id) }?.id
    }

    static func methods(for entry: Entry, in methods: [OAuthProviderMethod]) -> [OAuthProviderMethod] {
        methods.filter { entryID(for: $0.providerID) == entry.id }
    }

    static func distinct(_ methods: [OAuthProviderMethod]) -> [OAuthProviderMethod] {
        var seen: Set<String> = []
        return methods.filter { $0.isValid && seen.insert($0.id).inserted }
    }
}
