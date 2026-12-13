import Foundation

enum SpeechProvider: String, CaseIterable, Identifiable, Codable, Hashable {
    case groq
    case speechmatics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .groq: return "Groq"
        case .speechmatics: return "Speechmatics"
        }
    }

    var serviceTitle: String {
        switch self {
        case .groq: return "Groq Whisper"
        case .speechmatics: return "Speechmatics"
        }
    }

    var icon: String {
        switch self {
        case .groq: return "bolt.fill"
        case .speechmatics: return "waveform"
        }
    }
}

enum SpeechmaticsRegion: String, CaseIterable, Identifiable, Codable, Hashable {
    case eu
    case us
    case au

    var id: String { rawValue }

    var title: String {
        switch self {
        case .eu: return "Европа"
        case .us: return "США"
        case .au: return "Австралия"
        }
    }

    var host: String {
        switch self {
        case .eu: return "eu1.asr.api.speechmatics.com"
        case .us: return "us1.asr.api.speechmatics.com"
        case .au: return "au1.asr.api.speechmatics.com"
        }
    }

    var baseURL: URL {
        URL(string: "https://\(host)/v2")!
    }
}

enum SpeechmaticsLanguage: String, CaseIterable, Identifiable, Codable, Hashable {
    case russian = "ru"
    case english = "en"
    case multilingual = "multi"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .russian: return "Русский"
        case .english: return "English"
        case .multilingual: return "Авто · Melia 1"
        }
    }

    var isMultilingual: Bool { self == .multilingual }
}

enum SpeechmaticsModel: String, CaseIterable, Identifiable, Codable, Hashable {
    case enhanced
    case standard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .enhanced: return "Enhanced"
        case .standard: return "Standard"
        }
    }

    var subtitle: String {
        switch self {
        case .enhanced: return "Точнее"
        case .standard: return "Быстрее"
        }
    }
}

enum SpeechmaticsTTSMode: String, CaseIterable, Identifiable, Codable, Hashable {
    case speechmatics
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .speechmatics: return "Speechmatics"
        case .system: return "Системный"
        }
    }
}

enum SpeechmaticsVoice: String, CaseIterable, Identifiable, Codable, Hashable {
    case sarah
    case theo
    case megan
    case jack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sarah: return "Sarah"
        case .theo: return "Theo"
        case .megan: return "Megan"
        case .jack: return "Jack"
        }
    }

    var subtitle: String {
        switch self {
        case .sarah: return "Женский · UK"
        case .theo: return "Мужской · UK"
        case .megan: return "Женский · US"
        case .jack: return "Мужской · US"
        }
    }
}
