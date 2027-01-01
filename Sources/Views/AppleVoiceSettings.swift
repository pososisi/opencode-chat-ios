import AVFoundation
import SwiftUI

/// Per-language installed Apple voice preferences, independent of cloud credentials.
enum SystemVoicePreferences {
    static let rateKey = "opened.voice.apple.rate"
    static let languages = ["ru-RU", "uk-UA", "en-US"]

    static func voiceKey(_ language: String) -> String {
        "opened.voice.apple.voice." + language
    }

    static var rate: Float {
        let raw = UserDefaults.standard.object(forKey: rateKey) as? Double
        return Float(max(0.35, min(0.65, raw ?? Double(AVSpeechUtteranceDefaultSpeechRate))))
    }

    static func voice(language: String) -> AVSpeechSynthesisVoice? {
        if let id = UserDefaults.standard.string(forKey: voiceKey(language)),
           !id.isEmpty,
           let voice = AVSpeechSynthesisVoice(identifier: id),
           voice.language.split(separator: "-").first == language.split(separator: "-").first {
            return voice
        }
        return AVSpeechSynthesisVoice(language: language)
    }

    static func language(for text: String) -> String {
        let ukrainian = text.lowercased().contains { "іїєґ".contains($0) }
        let russian = text.lowercased().contains { "ыэёъ".contains($0) }
        let cyrillic = text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        if ukrainian { return "uk-UA" }
        if russian { return "ru-RU" }
        if cyrillic { return AppLanguage.current.code == "uk" ? "uk-UA" : "ru-RU" }
        return "en-US"
    }
}

struct AppleVoiceSettings: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(SystemVoicePreferences.rateKey) private var rate = Double(AVSpeechUtteranceDefaultSpeechRate)
    @State private var language = "ru-RU"
    @State private var selectedVoice = ""
    @State private var synthesizer = AVSpeechSynthesizer()

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    private var voices: [AVSpeechSynthesisVoice] {
        let code = language.split(separator: "-").first
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.split(separator: "-").first == code }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private var sample: String {
        switch language {
        case "ru-RU": return "Привет! Это мой голос в Opened Chat."
        case "uk-UA": return "Привіт! Це мій голос в Opened Chat."
        default: return "Hello! This is my voice in Opened Chat."
        }
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Apple",
                    detail: t("Озвучивание системными голосами iOS", "Speech with iOS system voices", "Озвучування системними голосами iOS"), symbol: "speaker.wave.2.fill",
                    metadata: .service("apple-voice"))
            }
            Section {
                Picker(selection: $language) {
                    Text("Русский").tag("ru-RU")
                    Text("Українська").tag("uk-UA")
                    Text("English").tag("en-US")
                } label: {
                    Text(verbatim: t("Язык", "Language", "Мова"))
                }
                Picker(selection: Binding(get: { selectedVoice }, set: { voice in
                    guard voice.isEmpty || voices.contains(where: { $0.identifier == voice }) else { return }
                    selectedVoice = voice
                    UserDefaults.standard.set(voice, forKey: SystemVoicePreferences.voiceKey(language))
                })) {
                    Text(verbatim: t("Системный", "System default", "Системний")).tag("")
                    ForEach(voices, id: \.identifier) { voice in
                        Text(verbatim: voice.name + " · " + voice.language).tag(voice.identifier)
                    }
                } label: {
                    Text(verbatim: t("Голос", "Voice", "Голос"))
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: t("Скорость речи", "Speech rate", "Швидкість мовлення"))
                    Slider(value: $rate, in: 0.35...0.65, step: 0.025)
                }
                Button {
                    synthesizer.stopSpeaking(at: .immediate)
                    let utterance = AVSpeechUtterance(string: sample)
                    utterance.voice = SystemVoicePreferences.voice(language: language)
                    utterance.rate = SystemVoicePreferences.rate
                    synthesizer.speak(utterance)
                } label: {
                    Label(t("Предпрослушивание", "Preview voice", "Попереднє прослуховування"), systemImage: "play.circle.fill")
                }
                Button {
                    store.selectAgentVoice(.system)
                } label: {
                    Label(t("Использовать для озвучивания", "Use for response speech", "Використовувати для озвучування"),
                          systemImage: !store.voiceTTSEnabled ? "checkmark.circle.fill" : "speaker.wave.2")
                }
            } footer: {
                Text(verbatim: t("Показываются доступные голоса iOS на устройстве. API-ключ не требуется.", "Shows available iOS voices on this device. No API key required.", "Показуються доступні голоси iOS на пристрої. API-ключ не потрібен."))
            }
        }
        .integrationSurface()
        .navigationTitle("Apple")
        .onAppear {
            let code = AppLanguage.current.code
            language = code == "uk" ? "uk-UA" : code == "ru" ? "ru-RU" : "en-US"
            loadSelection()
        }
        .onChange(of: language) { _ in loadSelection() }
        .onDisappear { synthesizer.stopSpeaking(at: .immediate) }
    }

    private func loadSelection() {
        let id = UserDefaults.standard.string(forKey: SystemVoicePreferences.voiceKey(language)) ?? ""
        selectedVoice = voices.contains(where: { $0.identifier == id }) ? id : ""
    }
}
