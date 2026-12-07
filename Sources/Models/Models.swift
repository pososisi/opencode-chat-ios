import Foundation

enum ChatRole: String, Codable, Hashable {
    case user
    case assistant
    case system

    var isUser: Bool { self == .user }
}

struct ChatMessage: Identifiable, Codable, Hashable {
    var id: UUID
    var role: ChatRole
    var text: String
    var createdAt: Date

    init(id: UUID = UUID(), role: ChatRole, text: String, createdAt: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
    }
}

struct Project: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var messages: [ChatMessage]

    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [ChatMessage] = []
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
    }

    var preview: String {
        messages.last(where: { !$0.text.isEmpty })?.text ?? "Новый чат"
    }
}

struct ModelProvider: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var baseURL: String
    var apiKey: String
    var models: [String]
    var enabled: Bool

    init(
        id: UUID = UUID(),
        name: String,
        baseURL: String = "",
        apiKey: String = "",
        models: [String] = [],
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.models = models
        self.enabled = enabled
    }
}
