import SwiftUI

struct VoiceSettingsView: View {
    @EnvironmentObject private var store: AppStore

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    var body: some View {
        List {
            Section {
                serviceRow(.openAI, detail: store.openAIVoiceKeyPresent
                           ? t("Распознавание и синтез речи OpenAI", "OpenAI transcription and speech", "Розпізнавання та синтез мовлення OpenAI")
                           : t("Локальная речь iOS · без ключа", "Local iOS speech · no key needed", "Локальне мовлення iOS · без ключа"),
                           host: "api.openai.com", configured: true) { OpenAIVoiceSettings() }
                serviceRow(.groq, detail: t("Whisper и синтез речи", "Whisper transcription and speech", "Whisper та синтез мовлення"),
                           host: "api.groq.com", configured: store.groqKeyPresent) { GroqSettingsView() }
                serviceRow(.speechmatics, detail: t("Многоязычное распознавание речи", "Multilingual transcription", "Багатомовне розпізнавання мовлення"),
                           host: "speechmatics.com", configured: store.speechmaticsKeyPresent) { SpeechmaticsSettingsView() }
                serviceRow(.deepgram, detail: t("Распознавание и синтез речи", "Transcription and speech synthesis", "Розпізнавання та синтез мовлення"),
                           host: "api.deepgram.com", configured: store.deepgramKeyPresent) { DeepgramSettingsView() }
            } footer: {
                Text(verbatim: t("Активен только один сервис речи. При отключении другого сервиса используется OpenAI или локальная речь iOS. Ключи сохраняются.", "One speech service is active at a time. Turning another service off returns to OpenAI or local iOS speech. Keys are retained.", "Активний лише один сервіс мовлення. Вимкнення іншого сервісу повертає OpenAI або локальне мовлення iOS. Ключі зберігаються."))
                    .font(.caption)
            }
            Section {
                Label("Ключи хранятся в Keychain на iPhone", systemImage: "lock.shield")
                    .font(.footnote.weight(.semibold))
                Text(verbatim: t("Аудио передаётся выбранному сервису с телефона. В локальном режиме речь обрабатывается iOS.", "Audio is sent from the iPhone to the selected service. In local mode, iOS handles speech.", "Аудіо надсилається з iPhone до вибраного сервісу. У локальному режимі мовлення обробляє iOS."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .integrationSurface()
        .navigationTitle(Text("Речь и голос"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func serviceRow<Destination: View>(_ provider: SpeechProvider, detail: String, host: String, configured: Bool, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        IntegrationServiceRow(title: provider.title, detail: detail, symbol: provider.icon,
            tags: [host, configured ? (store.speechProvider == provider ? t("Активен", "Active", "Активний") : t("Подключён", "Connected", "Підключено")) : t("Нет ключа", "No key", "Немає ключа")],
            activation: Binding(get: { store.speechProvider == provider && configured }, set: { enabled in
                guard configured else { return }
                if enabled { store.speechProvider = provider }
                else if store.speechProvider == provider && provider != .openAI { store.speechProvider = .openAI }
            }),
            canToggle: configured && !(provider == .openAI && store.speechProvider == .openAI),
            destination: destination)
    }
}
