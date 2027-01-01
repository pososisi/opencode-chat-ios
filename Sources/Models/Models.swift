import Foundation

struct OpenCodeConnection: Equatable {
    let baseURL: String
    let password: String
}

struct PairingLink {
    let baseURL: URL
    let code: String
}

struct ModelRef: Codable, Hashable {
    let id: String
    let providerID: String
    let variant: String?

    init(id: String, providerID: String, variant: String? = nil) {
        self.id = id
        self.providerID = providerID
        self.variant = variant
    }
}

struct ServerInfo: Decodable {
    let version: String
    let urls: [String]?
}

struct ModelsResponse: Decodable {
    let data: [ModelInfo]
}

struct DefaultModelResponse: Decodable {
    let data: ModelInfo?
}

/// The OpenCode V2 catalogue supplies named model variants; session Model.Ref
/// selects the returned identifier rather than a client-invented effort value.
struct ModelVariant: Decodable, Hashable, Identifiable {
    let id: String
    let settings: [String: JSONValue]?
    let body: [String: JSONValue]?

    var isFast: Bool {
        // A server-defined named fast variant or explicit priority service tier.
        // Never infer from the model's name, provider, or reasoning level alone.
        if id.lowercased() == "fast" { return true }
        let tier = body?["service_tier"]?.stringValue ?? settings?["serviceTier"]?.stringValue
        return tier == "priority" || tier == "fast"
    }

    var title: String {
        if isFast { return L10n.text("Быстрый") + " · " + id }
        return Self.title(for: id)
    }

    static func title(for id: String) -> String {
        switch id.lowercased() {
        case "none": return L10n.text("Без рассуждений")
        case "minimal": return L10n.text("Минимальный")
        case "low": return L10n.text("Лёгкий")
        case "medium": return L10n.text("Средний")
        case "high": return L10n.text("Высокий")
        case "xhigh": return L10n.text("Очень высокий")
        case "max": return L10n.text("Максимальный")
        case "pro": return L10n.text("Профессиональный")
        case "fast": return L10n.text("Быстрый")
        default: return id
        }
    }
}

struct ModelInfo: Decodable, Identifiable, Hashable {
    let id: String
    let modelID: String
    let providerID: String
    let name: String
    let enabled: Bool?
    let status: String?
    let variants: [ModelVariant]?
    let experimental: Experimental?
    let limit: Limit?
    struct Limit: Decodable, Hashable {
        let output: Int?
    }

    struct Experimental: Decodable, Hashable {
        let speed: Speed?
    }

    struct Speed: Decodable, Hashable {
        let base: String
        let id: String
        let faster: Bool
    }

    /// Model.Info.id is the catalogue selector (including fast aliases);
    /// modelID is the underlying provider's wire name.
    var uniqueKey: String { "\(providerID)/\(id)" }
}

struct ProvidersResponse: Decodable {
    let data: [ProviderInfo]
}

struct ProviderInfo: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let activation: String?
    let package: String?
    let integrationID: String?
    let canonical: String?

    init(
        id: String,
        name: String,
        activation: String? = nil,
        package: String? = nil,
        integrationID: String? = nil,
        canonical: String? = nil
    ) {
        self.id = id
        self.name = name
        self.activation = activation
        self.package = package
        self.integrationID = integrationID
        self.canonical = canonical
    }

    var apiIntegrationID: String {
        let value = integrationID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? id : value
    }
}

struct CredentialsResponse: Decodable {
    let data: [CredentialInfo]
}

struct CredentialResponse: Decodable {
    let data: CredentialInfo
}

struct CredentialInfo: Decodable, Identifiable, Hashable {
    struct Value: Decodable, Hashable {
        let type: String?
        let key: String?
        let methodID: String?
    }

    let id: String
    let integrationID: String
    let label: String
    let active: Bool
    let value: Value?

    var kind: String {
        value?.type ?? "key"
    }
}

enum APISource: String, Hashable {
    case server
    case local
}

struct APIProfile: Identifiable, Hashable {
    let id: String
    let integrationID: String
    let label: String
    let kind: String
    let isActive: Bool
    let source: APISource

    var kindTitle: String {
        switch kind {
        case "oauth":
            return "OAuth"
        case "external":
            return "Внешний вход"
        default:
            return source == .local ? "API-ключ · на устройстве" : "API-ключ"
        }
    }

    var displayLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "API" : trimmed
    }
}

struct StoredAPIProfile: Codable, Identifiable, Hashable {
    var id: String
    var integrationID: String
    var label: String
    var key: String

    init(id: String = UUID().uuidString, integrationID: String, label: String, key: String) {
        self.id = id
        self.integrationID = integrationID
        self.label = label
        self.key = key
    }
}

struct RemoteFileEntry: Decodable, Identifiable, Hashable {
    let path: String
    let type: String

    var id: String { path }
    var isDirectory: Bool { type == "directory" }

    var name: String {
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        return URL(fileURLWithPath: trimmed).lastPathComponent
    }

    var depth: Int {
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        return max(0, trimmed.split(separator: "/").count - 1)
    }
}

struct RemoteFileListResponse: Decodable {
    let data: [RemoteFileEntry]
}

struct PromptAttachment: Identifiable, Hashable {
    let id: UUID
    let name: String
    let mimeType: String
    let data: Data

    init(id: UUID = UUID(), name: String, mimeType: String, data: Data) {
        self.id = id
        self.name = name
        self.mimeType = mimeType
        self.data = data
    }

    var byteCount: Int {
        data.count
    }
}

struct PromptFileReference: Identifiable, Hashable {
    let id = UUID()
    /// Path as the user sees it in the composer, relative to the project.
    let relativePath: String
    /// Absolute path on the OpenCode server.
    let absolutePath: String

    var name: String {
        relativePath.isEmpty ? URL(fileURLWithPath: absolutePath).lastPathComponent : relativePath
    }

    var uri: String {
        var value = URL(fileURLWithPath: absolutePath).absoluteString
        if value.hasSuffix("/") { value.removeLast() }
        return value
    }
}

struct CommandInvocation: Hashable {
    let name: String
    let text: String
}

struct CommandInfo: Decodable, Identifiable, Hashable {
    let name: String
    let description: String?

    var id: String { name }

    var displayDescription: String {
        description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

struct CommandsResponse: Decodable {
    let data: [CommandInfo]
}

struct FileSearchEntry: Decodable, Identifiable, Hashable {
    let path: String
    let type: String?

    var id: String { path }
    var isDirectory: Bool { type == "directory" }
}

struct FileSearchResponse: Decodable {
    let data: [FileSearchEntry]
}

struct PromptReceipt {
    let id: String
    let createdAt: Date
}

struct PromptReceiptResponse: Decodable {
    struct Payload: Decodable {
        struct TimeInfo: Decodable {
            let created: Double?
        }

        let id: String
        let time: TimeInfo?
    }

    let data: Payload
}

struct Project: Decodable, Identifiable, Hashable {
    struct TimeInfo: Decodable, Hashable {
        let created: Double?
        let updated: Double?
    }

    let id: String
    let canonical: String
    let name: String?
    let time: TimeInfo?
    var storageScope: String = ""
    var nativeProjectID: String? = nil

    private enum CodingKeys: String, CodingKey { case id, canonical, name, time }

    func storageKey(_ key: String) -> String {
        storageScope.isEmpty ? key : "engine." + storageScope + "." + key
    }

    var scopedCanonical: String { storageKey(canonical) }
    var scopedID: String { storageKey(nativeProjectID ?? id) }

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        let leaf = URL(fileURLWithPath: canonical).lastPathComponent
        return leaf.isEmpty ? "Проект" : ProjectLayout.title(canonical)
    }

    var updatedAt: Date? {
        guard let milliseconds = time?.updated ?? time?.created else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }
}

struct SessionsResponse: Decodable {
    struct Cursor: Decodable { let next: String? }
    let data: [SessionInfo]
    let cursor: Cursor?
}

enum NativeChatAccessMode: String, CaseIterable, Identifiable {
    case confirm, plan, blocked
    static let storageKey = "openedchat.permission.nativeMode"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .confirm: return CatalogLanguage.text("Работа с подтверждением", "Work with confirmation", "Робота з підтвердженням")
        case .plan: return CatalogLanguage.text("План (рекомендация)", "Plan (advisory)", "План (рекомендація)")
        case .blocked: return CatalogLanguage.text("Запретить запуск", "Block launch", "Заборонити запуск")
        }
    }
    var symbol: String {
        switch self {
        case .confirm: return "hand.raised"
        case .plan: return "list.bullet.clipboard"
        case .blocked: return "lock"
        }
    }
    var policy: String {
        switch self {
        case .confirm: return "dangerFullAccess"
        case .plan: return "openedAdvisoryPlan"
        case .blocked: return "openedBlocked"
        }
    }
}

enum OpenCodeAgentMode: String, CaseIterable, Identifiable {
    case build, plan
    static let defaultPlanKey = "openedchat.permission.openCodePlan"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .build: return CatalogLanguage.text("Редактирование · Build", "Editing · Build", "Редагування · Build")
        case .plan: return CatalogLanguage.text("Планирование · Plan", "Planning · Plan", "Планування · Plan")
        }
    }
    var symbol: String { self == .plan ? "list.bullet.clipboard" : "hammer" }
}

struct SessionInfo: Decodable, Identifiable, Hashable {
    struct TimeInfo: Decodable, Hashable {
        let created: Double?
        let updated: Double?
        let archived: Double?
    }

    struct Location: Decodable, Hashable {
        let directory: String?
    }

    let id: String
    let parentID: String?
    let projectID: String?
    let title: String?
    let model: ModelRef?
    let time: TimeInfo?
    let location: Location?
    // Optional on older OpenCode releases and sessions with server defaults.
    var agent: String? = nil

    var displayTitle: String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ChatContextTitle.isPlaceholder(trimmed) ? L10n.text("Новый чат") : trimmed
    }

    var isDraft: Bool { id.hasPrefix("draft-") }

    var createdAt: Date? {
        guard let milliseconds = time?.created else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    var updatedAt: Date? {
        guard let milliseconds = time?.updated ?? time?.created else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    var isArchived: Bool {
        time?.archived != nil
    }

    static func draft(projectID: String?, directory: String?, model: ModelInfo?) -> SessionInfo {
        SessionInfo(
            id: "draft-\(UUID().uuidString)",
            parentID: nil,
            projectID: projectID,
            title: "Новый чат",
            model: model.map { ModelRef(id: $0.id, providerID: $0.providerID) },
            time: nil,
            location: Location(directory: directory)
        )
    }

    func withTitle(_ title: String) -> SessionInfo {
        SessionInfo(id: id, parentID: parentID, projectID: projectID, title: title,
                    model: model, time: time, location: location, agent: agent)
    }

    func withModel(_ model: ModelRef?) -> SessionInfo {
        SessionInfo(
            id: id,
            parentID: parentID,
            projectID: projectID,
            title: title,
            model: model,
            time: time,
            location: location,
            agent: agent
        )
    }

    func withAgent(_ agent: String?) -> SessionInfo {
        var copy = self
        copy.agent = agent
        return copy
    }
}

struct SessionCreateResponse: Decodable {
    let data: SessionInfo
}

struct MessagesResponse: Decodable {
    struct Cursor: Decodable { let next: String? }
    let data: [OpenCodeMessage]
    let cursor: Cursor?
}

struct MessageError: Decodable, Hashable {
    struct ErrorResponse: Decodable, Hashable {
        let body: String?
    }

    let type: String?
    let message: String?
    let status: Int?
    let retryAfterMs: Double?
    let response: ErrorResponse?
}

struct MessageFile: Decodable, Hashable {
    struct Source: Decodable, Hashable {
        let type: String?
        let uri: String?
    }

    let name: String?
    let mime: String?
    let uri: String?
    let source: Source?

    var inlineMediaURI: String? {
        for value in [uri, source?.uri].compactMap({ $0 }) {
            guard value.utf8.count <= 28 * 1024 * 1024,
                  (value.hasPrefix("data:image/") || value.hasPrefix("data:video/") || value.hasPrefix("data:audio/")),
                  let comma = value.firstIndex(of: ","),
                  value[..<comma].hasSuffix(";base64") else { continue }
            return value
        }
        return nil
    }

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        if let uri, !uri.isEmpty, !uri.hasPrefix("data:") {
            return URL(string: uri)?.lastPathComponent ?? uri
        }
        return "Файл"
    }
}

enum JSONValue: Decodable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .null
        }
    }

    var stringValue: String? {
        switch self {
        case .string(let value):
            return value
        case .number(let value):
            if value.rounded() == value {
                return String(Int(value))
            }
            return String(value)
        case .bool(let value):
            return value ? "true" : "false"
        case .null:
            return nil
        case .object, .array:
            return nil
        }
    }

    var objectValue: [String: JSONValue]? {
        guard case .object(let value) = self else { return nil }
        return value
    }

    var displayText: String {
        switch self {
        case .string(let value):
            return value
        case .number(let value):
            if value.rounded() == value {
                return String(Int(value))
            }
            return String(value)
        case .bool(let value):
            return value ? "true" : "false"
        case .null:
            return ""
        case .object(let value):
            return compactJSON(value)
        case .array(let value):
            return compactJSON(value)
        }
    }

    func firstString(_ keys: [String]) -> String? {
        guard case .object(let object) = self else { return nil }
        for key in keys {
            if let value = object[key]?.stringValue, !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private func compactJSON(_ object: [String: JSONValue]) -> String {
        let pairs = object.keys.sorted().compactMap { key -> String? in
            guard let value = object[key] else { return nil }
            let text = value.stringValue ?? ""
            return text.isEmpty ? nil : "\(key): \(text)"
        }
        return pairs.joined(separator: ", ")
    }

    private func compactJSON(_ array: [JSONValue]) -> String {
        array.compactMap { $0.stringValue }.joined(separator: ", ")
    }
}

struct OpenCodeMessage: Decodable, Identifiable, Hashable {
    struct MessageTime: Decodable, Hashable {
        let created: Double?
        let completed: Double?
    }

    struct ContentTime: Decodable, Hashable {
        let created: Double?
        let completed: Double?
        let ran: Double?
    }

    struct ToolState: Decodable, Hashable {
        let status: String?
        let input: JSONValue?
        let error: JSONValue?
        let output: JSONValue?
        let content: JSONValue?
        let metadata: JSONValue?
    }

    struct ContentPart: Decodable, Hashable {
        let id: String?
        let type: String?
        let text: String?
        let name: String?
        let tool: String?
        let executed: Bool?
        let state: ToolState?
        let time: ContentTime?

        var toolName: String {
            let value = name ?? tool ?? ""
            return value.isEmpty ? "инструмент" : value
        }

        var isTool: Bool {
            type == "tool"
        }

        var isSteelBrowserTool: Bool {
            isTool && (SteelBrowserActivity.isTool(toolName) || toolName.contains("opened_search_steel"))
        }

        var steelBrowserResult: JSONValue? {
            guard isSteelBrowserTool else { return nil }
            return state?.output ?? state?.content ?? text.map(JSONValue.string)
        }

        var isRunningTool: Bool {
            guard isTool, let status = state?.status else { return false }
            return status == "running" || status == "streaming"
        }

        var isFailedTool: Bool {
            guard isTool, let status = state?.status else { return false }
            return status == "error"
        }

        var isCompletedTool: Bool {
            guard isTool, let status = state?.status else { return false }
            return status == "completed"
        }
    }

    struct RetryInfo: Decodable, Hashable {
        let attempt: Int?
        let at: Double?
        let error: MessageError?
    }

    struct ShellOutput: Decodable, Hashable {
        let output: String?
        let truncated: Bool?
    }

    let id: String
    let type: String?
    let text: String?
    let files: [MessageFile]?
    let content: [ContentPart]?
    let time: MessageTime?
    let model: ModelRef?
    let finish: String?
    let outcome: String?
    let error: MessageError?
    let retry: RetryInfo?
    let command: String?
    let status: String?
    let output: ShellOutput?
    let exit: JSONValue?

    var isUser: Bool { type == "user" }
    var isAssistant: Bool { type == "assistant" }
    var isIdle: Bool { type == "idle" }
    var isShell: Bool { type == "shell" }

    var shellCommand: String {
        (command ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var shellOutputText: String {
        output?.output ?? ""
    }

    var shellExitCode: String? {
        guard status == "exited",
              let value = exit?.stringValue,
              !value.isEmpty,
              value != "0" else { return nil }
        return value
    }

    var displayText: String {
        isAssistant ? ChatContextTitle.stripping(from: rawDisplayText) : rawDisplayText
    }

    /// Unmodified engine text for contextual-title extraction only.
    var rawDisplayText: String {
        if isUser {
            return text ?? ""
        }

        if isAssistant {
            let parts = (content ?? []).compactMap { part -> String? in
                guard part.type == "text", let text = part.text, !text.isEmpty else { return nil }
                return text
            }
            if !parts.isEmpty {
                return parts.joined(separator: "\n\n")
            }
            if let text, !text.isEmpty { return text }
            if let message = effectiveError?.message, !message.isEmpty {
                return message
            }
            return ""
        }

        return text ?? ""
    }

    var createdAt: Date? {
        guard let milliseconds = time?.created else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    var completedAt: Date? {
        guard let milliseconds = time?.completed else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    var hasRunningTool: Bool {
        (content ?? []).contains { $0.isRunningTool }
    }

    var isFinished: Bool {
        if isIdle { return true }
        return finish != nil || time?.completed != nil
    }

    var hasVisibleAnswer: Bool {
        let text = displayText
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        if AgentActionMarker.containsImage(in: text) || AgentActionMarker.containsSpeak(in: text) {
            return true
        }
        return !(files?.isEmpty ?? true)
    }

    var effectiveError: MessageError? {
        error ?? retry?.error
    }

    var errorText: String? {
        guard let message = effectiveError?.message, !message.isEmpty else { return nil }
        return message
    }

    var isTerminalError: Bool {
        error != nil || finish == "error" || (content ?? []).contains { $0.isFailedTool }
    }

    var isError: Bool {
        if isTerminalError { return true }
        guard effectiveError != nil else { return false }
        let textParts = (content ?? []).compactMap { $0.text }
        return textParts.allSatisfy { $0.isEmpty }
    }

    var isVisible: Bool {
        if isShell {
            return !shellCommand.isEmpty
        }
        guard isUser || isAssistant else { return false }
        if isUser {
            return effectiveError != nil
                || !displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !(files ?? []).isEmpty
        }
        // Browser-only tool events are collected into a separate live timeline
        // entry, not empty assistant rows.
        return effectiveError != nil || !displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isAgentEvent: Bool {
        guard isUser else { return false }
        return displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            .hasPrefix(AgentSignals.prefix)
    }
}

struct PermissionRequest: Decodable, Identifiable, Hashable {
    let id: String
    let sessionID: String
    let action: String
    let resources: [String]
    let message: String?
}

struct PermissionsResponse: Decodable {
    let data: [PermissionRequest]
}

struct QuestionOption: Decodable, Hashable {
    let label: String
    let description: String?
}

struct QuestionInfo: Decodable, Hashable {
    let question: String
    let header: String
    let options: [QuestionOption]
    let multiple: Bool?
    let custom: Bool?
}

struct QuestionRequest: Decodable, Identifiable, Hashable {
    let id: String
    let sessionID: String
    let questions: [QuestionInfo]
}

struct QuestionsResponse: Decodable {
    let data: [QuestionRequest]
}

struct FormOption: Decodable, Hashable {
    let label: String
    let value: String?
    let description: String?
}

struct FormCondition: Decodable, Hashable {
    let key: String
    let op: String
    let value: JSONValue
}

struct FormField: Decodable, Hashable {
    let key: String
    let type: String
    let title: String?
    let description: String?
    let required: Bool?
    let hidden: Bool?
    let placeholder: String?
    let options: [FormOption]?
    let custom: Bool?
    let url: String?
    let when: [FormCondition]?
    let defaultValue: JSONValue?

    private enum CodingKeys: String, CodingKey {
        case key, type, title, description, required, hidden, placeholder, options, custom, url, when
        case defaultValue = "default"
    }
}

struct FormRequest: Decodable, Identifiable, Hashable {
    let id: String
    let sessionID: String
    let title: String
    let fields: [FormField]
    let metadata: [String: JSONValue]?

    var isQuestionTool: Bool {
        metadata?["kind"]?.stringValue == "question"
    }
}

struct FormsResponse: Decodable {
    let data: [FormRequest]
}

struct IntegrationsResponse: Decodable {
    let data: [IntegrationInfo]
}

struct IntegrationConnection: Decodable, Hashable {
    let type: String?
    let id: String?
    let label: String?
    let method: String?
    let name: String?

    var isEnvironment: Bool {
        type == "env"
    }

    var displayLabel: String {
        let value = label ?? name ?? method ?? type ?? "Подключение"
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct IntegrationInfo: Decodable, Identifiable, Hashable {
    struct Method: Decodable, Hashable {
        let type: String?
        let label: String?
    }

    let id: String
    let name: String
    let methods: [Method]
    var connections: [IntegrationConnection]? = nil

    var supportsKey: Bool {
        methods.contains { $0.type == "key" }
    }

    var keyLabel: String {
        methods.first { $0.type == "key" }?.label ?? "API key"
    }
}

struct WebSearchResult: Decodable, Identifiable, Hashable {
    struct TimeInfo: Decodable, Hashable {
        let published: Double?
    }

    let url: String
    let title: String?
    let content: String?
    let time: TimeInfo?

    var id: String { url }

    var displayTitle: String {
        let value = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? url : value
    }

    var publishedAt: Date? {
        guard let milliseconds = time?.published else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }
}

struct WebSearchResponse: Decodable {
    let providerID: String
    let results: [WebSearchResult]
}

struct WebSearchEnvelope: Decodable {
    let data: WebSearchResponse
}

struct MCPServerStatus: Decodable, Hashable {
    let status: String?
    let error: String?
}

struct MCPServerInfo: Decodable, Identifiable, Hashable {
    let name: String
    let status: MCPServerStatus?
    let title: String?
    let integrationID: String?

    var id: String { name }

    var isConnected: Bool {
        status?.status == "connected"
    }
}

struct MCPServersResponse: Decodable {
    let data: [MCPServerInfo]
}

struct MemoryImportResult {
    let imported: Int
    let skipped: Int
    let total: Int
}

enum ConnectionQuality: String, Codable, Equatable {
    case unknown
    case excellent
    case good
    case fair
    case poor
    case offline

    var title: String {
        switch self {
        case .unknown:
            return "Не измерено"
        case .excellent:
            return "Отличное"
        case .good:
            return "Хорошее"
        case .fair:
            return "Среднее"
        case .poor:
            return "Слабое"
        case .offline:
            return "Нет связи"
        }
    }
}

enum SendOutcome {
    case sent
    case failed(String)
}

/// OpenCode V2 supports two native OpenAI-compatible wire protocols.
/// Existing provider packages are kept on edit unless explicitly changed.
enum CustomProviderRuntime: String, CaseIterable, Identifiable {
    case preserve, chatCompletions, responses

    var id: String { rawValue }
    var package: String? {
        switch self {
        case .preserve: return nil
        case .chatCompletions: return "@opencode/ai/providers/openai-compatible"
        case .responses: return "@opencode/ai/providers/openai-compatible/responses"
        }
    }

    var title: String {
        switch self {
        case .preserve: return L10n.text("Текущий протокол")
        case .chatCompletions: return "Chat Completions"
        case .responses: return "Responses API"
        }
    }

    init(package: String?) {
        if package == Self.chatCompletions.package { self = .chatCompletions }
        else if package == Self.responses.package { self = .responses }
        else { self = .preserve }
    }
}

struct CustomProviderInput {
    var name: String
    var providerID: String
    var baseURL: String
    var modelIDs: [String]
    var apiKey: String
    var runtime: CustomProviderRuntime = .chatCompletions

    static func isBuiltin(_ id: String) -> Bool {
        ["opencode", "openai", "chatgpt"].contains(id.lowercased())
    }
}

struct ConfigDocumentInfo: Decodable {
    let type: String
    let path: String

    private enum CodingKeys: String, CodingKey { case type, path }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        path = try container.decodeIfPresent(String.self, forKey: .path) ?? ""
    }
}

enum MemoryError: LocalizedError {
    case notConnected
    case invalidFile
    case emptyExport

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Сначала подключитесь к серверу OpenCode."
        case .invalidFile:
            return "Файл памяти в MEGA повреждён или имеет неизвестный формат."
        case .emptyExport:
            return "Не удалось экспортировать ни одного чата."
        }
    }
}
