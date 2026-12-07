import Foundation

struct OpenCodeConnection: Equatable {
    let baseURL: String
    let password: String
}

struct PairingLink {
    let baseURL: URL
    let code: String
}

struct ServerInfo: Decodable {
    let version: String
    let urls: [String]?
}

struct ModelsResponse: Decodable {
    let data: [ModelInfo]
}

struct ModelInfo: Decodable, Identifiable, Hashable {
    let id: String
    let modelID: String
    let providerID: String
    let name: String
    let enabled: Bool?
    let status: String?
}

struct ProvidersResponse: Decodable {
    let data: [ProviderInfo]
}

struct ProviderInfo: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let activation: String?
    let package: String?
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

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        let leaf = URL(fileURLWithPath: canonical).lastPathComponent
        return leaf.isEmpty ? "Проект" : leaf
    }

    var updatedAt: Date? {
        guard let milliseconds = time?.updated ?? time?.created else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }
}

struct SessionsResponse: Decodable {
    let data: [SessionInfo]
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
    let time: TimeInfo?
    let location: Location?

    var displayTitle: String {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Новый чат" : trimmed
    }

    var updatedAt: Date? {
        guard let milliseconds = time?.updated ?? time?.created else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    var isArchived: Bool {
        time?.archived != nil
    }
}

struct SessionCreateResponse: Decodable {
    let data: SessionInfo
}

struct MessagesResponse: Decodable {
    let data: [OpenCodeMessage]
}

struct OpenCodeMessage: Decodable, Identifiable, Hashable {
    struct MessageTime: Decodable, Hashable {
        let created: Double?
        let completed: Double?
    }

    struct ContentPart: Decodable, Hashable {
        let type: String?
        let text: String?
    }

    struct ModelRef: Decodable, Hashable {
        let id: String?
        let providerID: String?
    }

    let id: String
    let type: String?
    let text: String?
    let content: [ContentPart]?
    let time: MessageTime?
    let model: ModelRef?
    let finish: String?

    var isUser: Bool { type == "user" }
    var isAssistant: Bool { type == "assistant" }

    var displayText: String {
        if isUser {
            return text ?? ""
        }

        if isAssistant {
            let parts = (content ?? []).compactMap { part -> String? in
                guard part.type == "text", let text = part.text, !text.isEmpty else { return nil }
                return text
            }
            return parts.joined(separator: "\n\n")
        }

        return text ?? ""
    }

    var createdAt: Date? {
        guard let milliseconds = time?.created else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    var isFinished: Bool {
        finish != nil || time?.completed != nil
    }

    var isVisible: Bool {
        (isUser || isAssistant) && !displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct IntegrationsResponse: Decodable {
    let data: [IntegrationInfo]
}

struct IntegrationInfo: Decodable, Identifiable, Hashable {
    struct Method: Decodable, Hashable {
        let type: String?
        let label: String?
    }

    let id: String
    let name: String
    let methods: [Method]

    var supportsKey: Bool {
        methods.contains { $0.type == "key" }
    }

    var keyLabel: String {
        methods.first { $0.type == "key" }?.label ?? "API key"
    }
}
