import Foundation

enum SpeechProvider: String, CaseIterable, Identifiable, Codable, Hashable {
    case system
    case openAI
    case groq
    case speechmatics
    case deepgram
    case elevenLabs
    case azureSpeech
    case supertonic
    case voiceStudio

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Apple"
        case .elevenLabs: return "ElevenLabs"
        case .azureSpeech: return "Azure Speech"
        case .supertonic: return "Supertonic 3"
        case .voiceStudio: return "VoiceStudio"
        case .openAI: return "OpenAI"
        case .groq: return "Groq"
        case .speechmatics: return "Speechmatics"
        case .deepgram: return "Deepgram"
        }
    }

    var serviceTitle: String {
        switch self {
        case .system: return "Apple Speech"
        case .elevenLabs: return "ElevenLabs Flash v2.5"
        case .azureSpeech: return "Azure Neural"
        case .supertonic: return "Supertonic 3"
        case .voiceStudio: return "VoiceStudio"
        case .openAI: return "OpenAI Voice"
        case .groq: return "Groq Whisper"
        case .speechmatics: return "Speechmatics"
        case .deepgram: return "Deepgram Nova-3"
        }
    }

    var icon: String {
        switch self {
        case .system: return "speaker.wave.2"
        case .elevenLabs: return "waveform.circle.fill"
        case .azureSpeech: return "waveform"
        case .supertonic: return "speaker.wave.2.fill"
        case .voiceStudio: return "waveform.badge.mic"
        case .openAI: return "waveform.circle"
        case .groq: return "bolt.fill"
        case .speechmatics: return "waveform"
        case .deepgram: return "dot.radiowaves.left.and.right"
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

enum DeepgramLanguage: String, CaseIterable, Identifiable, Codable, Hashable {
    case russian = "ru"
    case english = "en"
    case auto = "multi"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .russian: return "Русский"
        case .english: return "English"
        case .auto: return "Авто"
        }
    }

    var subtitle: String {
        switch self {
        case .russian: return "Nova-3 · ru"
        case .english: return "Nova-3 · en"
        case .auto: return "Nova-3 · multi"
        }
    }
}

enum DeepgramTTSMode: String, CaseIterable, Identifiable, Codable, Hashable {
    case deepgram
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepgram: return "Deepgram"
        case .system: return "Системный"
        }
    }
}

enum DeepgramVoice: String, CaseIterable, Identifiable, Codable, Hashable {
    case olga = "flux-olga-ru"
    case natalia = "flux-natalia-ru"
    case polina = "flux-polina-ru"
    case andrei = "flux-andrei-ru"
    case kirill = "flux-kirill-ru"
    case maxim = "flux-maxim-ru"
    case mikhail = "flux-mikhail-ru"
    case nikolai = "flux-nikolai-ru"
    case vladimir = "flux-vladimir-ru"

    case sienna = "flux-sienna-en"
    case jordan = "flux-jordan-en"
    case heather = "flux-heather-en"
    case cole = "flux-cole-en"
    case warren = "flux-warren-en"
    case florence = "flux-florence-en"
    case ross = "flux-ross-en"
    case maeve = "flux-maeve-en"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .olga: return "Ольга"
        case .natalia: return "Наталья"
        case .polina: return "Полина"
        case .andrei: return "Андрей"
        case .kirill: return "Кирилл"
        case .maxim: return "Максим"
        case .mikhail: return "Михаил"
        case .nikolai: return "Николай"
        case .vladimir: return "Владимир"
        case .sienna: return "Sienna"
        case .jordan: return "Jordan"
        case .heather: return "Heather"
        case .cole: return "Cole"
        case .warren: return "Warren"
        case .florence: return "Florence"
        case .ross: return "Ross"
        case .maeve: return "Maeve"
        }
    }

    var subtitle: String {
        switch self {
        case .olga: return "Женский · тёплый"
        case .natalia: return "Женский · энергичный"
        case .polina: return "Женский · молодой"
        case .andrei: return "Мужской · спокойный"
        case .kirill: return "Мужской · чёткий"
        case .maxim: return "Мужской · плавный"
        case .mikhail: return "Мужской · уверенный"
        case .nikolai: return "Мужской · энергичный"
        case .vladimir: return "Мужской · надёжный"
        case .sienna: return "Женский · US"
        case .jordan: return "Мужской · US"
        case .heather: return "Женский · US"
        case .cole: return "Мужской · US"
        case .warren: return "Мужской · UK"
        case .florence: return "Женский · UK"
        case .ross: return "Мужской · AU"
        case .maeve: return "Женский · IE"
        }
    }

    var language: DeepgramLanguage {
        switch self {
        case .olga, .natalia, .polina, .andrei, .kirill,
             .maxim, .mikhail, .nikolai, .vladimir:
            return .russian
        default:
            return .english
        }
    }

    static var russianVoices: [DeepgramVoice] {
        allCases.filter { $0.language == .russian }
    }

    static var englishVoices: [DeepgramVoice] {
        allCases.filter { $0.language == .english }
    }
}
