import Foundation

struct GroqModelInfo: Codable, Identifiable, Hashable {
    let id: String
    let active: Bool?
    let contextWindow: Int?

    enum CodingKeys: String, CodingKey {
        case id
        case active
        case contextWindow = "context_window"
    }

    var isTranscription: Bool {
        id.localizedCaseInsensitiveContains("whisper")
    }

    var isSpeech: Bool {
        id.localizedCaseInsensitiveContains("orpheus")
            || id.localizedCaseInsensitiveContains("tts")
    }

    var isText: Bool {
        guard !isTranscription, !isSpeech else { return false }
        let blocked = ["guard", "safeguard", "embed", "moderation"]
        return !blocked.contains { id.localizedCaseInsensitiveContains($0) }
    }

    var displayName: String {
        Self.displayName(for: id)
    }

    static func displayName(for id: String) -> String {
        let known: [String: String] = [
            "openai/gpt-oss-120b": "GPT-OSS 120B",
            "openai/gpt-oss-20b": "GPT-OSS 20B",
            "openai/gpt-oss-safeguard-20b": "GPT-OSS Safeguard 20B",
            "qwen/qwen3.8-27b": "Qwen 3.8 27B",
            "whisper-large-v3": "Whisper Large V3",
            "whisper-large-v3-turbo": "Whisper Large V3 Turbo",
            "canopylabs/orpheus-v1-english": "Orpheus V1 English",
            "canopylabs/orpheus-arabic-saudi": "Orpheus Arabic Saudi"
        ]
        if let name = known[id] { return name }

        let leaf = id.split(separator: "/").last.map(String.init) ?? id
        return leaf
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
            .map { part in
                part.count <= 3
                    ? part.uppercased()
                    : part.prefix(1).uppercased() + part.dropFirst()
            }
            .joined(separator: " ")
    }
}

struct GroqModelsResponse: Decodable {
    let data: [GroqModelInfo]
}

struct GroqVoice: Identifiable, Hashable {
    let id: String
    let title: String
    let language: String
}

enum GroqCatalog {
    static let textModels: [GroqModelInfo] = [
        GroqModelInfo(id: "openai/gpt-oss-120b", active: true, contextWindow: 131_072),
        GroqModelInfo(id: "openai/gpt-oss-20b", active: true, contextWindow: 131_072),
        GroqModelInfo(id: "qwen/qwen3.8-27b", active: true, contextWindow: 131_072)
    ]

    static let transcriptionModels: [GroqModelInfo] = [
        GroqModelInfo(id: "whisper-large-v3-turbo", active: true, contextWindow: nil),
        GroqModelInfo(id: "whisper-large-v3", active: true, contextWindow: nil)
    ]

    static let speechModels: [GroqModelInfo] = [
        GroqModelInfo(id: "canopylabs/orpheus-v1-english", active: true, contextWindow: 4_000),
        GroqModelInfo(id: "canopylabs/orpheus-arabic-saudi", active: true, contextWindow: 4_000)
    ]

    static let voices: [GroqVoice] = [
        GroqVoice(id: "hannah", title: "Hannah", language: "English"),
        GroqVoice(id: "troy", title: "Troy", language: "English"),
        GroqVoice(id: "austin", title: "Austin", language: "English"),
        GroqVoice(id: "diana", title: "Diana", language: "English"),
        GroqVoice(id: "daniel", title: "Daniel", language: "English"),
        GroqVoice(id: "autumn", title: "Autumn", language: "English")
    ]

    static let voicesByModel: [String: [GroqVoice]] = [
        "canopylabs/orpheus-v1-english": voices,
        "canopylabs/orpheus-arabic-saudi": [
            GroqVoice(id: "abdullah", title: "Abdullah", language: "العربية"),
            GroqVoice(id: "fahad", title: "Fahad", language: "العربية"),
            GroqVoice(id: "sultan", title: "Sultan", language: "العربية"),
            GroqVoice(id: "lulwa", title: "Lulwa", language: "العربية"),
            GroqVoice(id: "noura", title: "Noura", language: "العربية"),
            GroqVoice(id: "aisha", title: "Aisha", language: "العربية")
        ]
    ]
}

enum GroqTTSMode: String, CaseIterable, Identifiable, Codable, Hashable {
    case system
    case groq

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Системный голос"
        case .groq: return "Groq Orpheus"
        }
    }
}

enum VoicePhase: Equatable {
    case preparing
    case listening
    case transcribing
    case thinking
    case speaking
    case paused
    case needsAttention
    case permissionDenied
    case needsSetup
    case error(String)

    var isActive: Bool {
        switch self {
        case .preparing, .listening, .transcribing, .thinking, .speaking:
            return true
        case .paused, .needsAttention, .permissionDenied, .needsSetup, .error:
            return false
        }
    }

    var isBusy: Bool {
        switch self {
        case .transcribing, .thinking:
            return true
        default:
            return false
        }
    }
}
