import SwiftUI

/// Speech input and spoken agent output are separately selected. The on-device
/// recognizer always provides live dictation; cloud STT is an optional final pass.
struct VoiceSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(ClientVoiceProvider.storageKey) private var clientProvider = ClientVoiceProvider.tinyASR.rawValue
    @State private var category = Category.client
    @State private var pendingClient: ClientVoiceProvider?
    @State private var showClientConfirmation = false
    @State private var catalogRevision = 0

    private enum Category: String, CaseIterable { case client, agent }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    var body: some View {
        let _ = catalogRevision
        List {
            Section {
                Picker(selection: $category) {
                    Text(verbatim: t("Клиент", "Client", "Клієнт")).tag(Category.client)
                    Text(verbatim: t("Агент", "Agent", "Агент")).tag(Category.agent)
                } label: {
                    Text(verbatim: t("Голосовые", "Voice messages", "Голосові"))
                }
                .pickerStyle(.segmented)
            }
            if category == .client { clientSection }
            else { agentSection }
        }
        .integrationSurface()
        .navigationTitle(Text(verbatim: t("Речь и голос", "Speech & voice", "Мовлення і голос")))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            t("Выбрать облачную расшифровку?", "Choose cloud transcription?", "Вибрати хмарну розшифровку?"),
            isPresented: $showClientConfirmation,
            titleVisibility: .visible,
            presenting: pendingClient
        ) { provider in
            Button(t("Выбрать", "Select", "Вибрати")) {
                clientProvider = provider.rawValue
                pendingClient = nil
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) { pendingClient = nil }
        } message: { provider in
            Text(verbatim: provider.title + " · " + t("При отправке запись будет передана этому сервису для уточнения текста. Возможен расход лимита API.", "On send, the recording goes to this service to refine the transcript. API credits may be used.", "Під час надсилання запис буде передано цьому сервісу для уточнення тексту. Можливі витрати ліміту API."))
        }
    }

    private var clientSection: some View {
        Section {
            clientRow(.tinyASR, title: "TinyASR",
                      detail: TinyASRVoiceSettings.modelsAvailable
                        ? t("На iPhone · RU / UK / EN", "On iPhone · RU / UK / EN", "На iPhone · RU / UK / EN")
                        : t("Модель не найдена", "Model missing", "Модель не знайдено"),
                      symbol: "mic.fill", service: "tinyasr") { TinyASRVoiceSettings() }
            clientRow(.assemblyAI, title: "AssemblyAI", detail: t("Облачная расшифровка", "Cloud transcription", "Хмарна розшифровка"), symbol: "waveform", service: "assemblyai") {
                AssemblyAIVoiceSettings()
            }
            clientRow(.openAI, title: "OpenAI", detail: t("Распознавание речи", "Speech recognition", "Розпізнавання мовлення"), symbol: "waveform.circle", service: "openai-voice") { OpenAIVoiceSettings() }
            clientRow(.groq, title: "Groq", detail: "Whisper", symbol: "bolt.fill", service: "groq") { GroqSettingsView() }
            clientRow(.speechmatics, title: "Speechmatics", detail: t("Многоязычная расшифровка", "Multilingual transcription", "Багатомовна розшифровка"), symbol: "waveform", service: "speechmatics") { SpeechmaticsSettingsView() }
            clientRow(.deepgram, title: "Deepgram", detail: "Nova-3", symbol: "dot.radiowaves.left.and.right", service: "deepgram") { DeepgramSettingsView() }
        } header: {
            Text(verbatim: t("Голосовые клиента", "Client voice messages", "Голосові клієнта"))
        } footer: {
            Text(verbatim: t("TinyASR показывает текст во время записи. Если выбрать облачный сервис, при отправке запись будет передана ему для уточнения текста; это может расходовать лимит API.", "TinyASR shows text while recording. If you select a cloud service, the recording is sent to it when you send the message to refine the transcript; API charges may apply.", "TinyASR показує текст під час запису. Якщо вибрати хмарний сервіс, під час надсилання запис передається йому для уточнення тексту; можливе використання ліміту API."))
                .font(.caption)
        }
    }

    private var agentSection: some View {
        Section {
            agentRow(.system, title: "Apple", detail: t("Локальный голос iOS · без ключа", "Local iOS voice · no key", "Локальний голос iOS · без ключа"), service: "apple-voice", configured: true) {
                AppleVoiceSettings()
            }
            agentRow(.supertonic, title: "Supertonic 3",
                detail: t("Локально · 31 язык · без ключа", "Local · 31 languages · no key", "Локально · 31 мова · без ключа"),
                service: "supertonic", configured: SupertonicVoiceClient.isInstalled,
                unavailable: t("Модель не скачана", "Model not downloaded", "Модель не завантажено")) { SupertonicVoiceSettings() }
            agentRow(.azureSpeech, title: "Azure Speech",
                detail: t("F0 · до 500 000 символов/мес.", "F0 · up to 500,000 chars/month", "F0 · до 500 000 символів/міс."),
                service: "azure-speech", configured: store.azureSpeechReady,
                unavailable: t("Настройте F0", "Configure F0", "Налаштуйте F0")) { AzureSpeechVoiceSettings() }
            agentRow(.elevenLabs, title: "ElevenLabs", detail: "Flash v2.5", service: "elevenlabs", configured: store.elevenLabsKeyPresent && ElevenLabsVoiceClient.validVoiceID(store.elevenLabsVoiceID), unavailable: t("Настройте голос и ключ", "Configure voice and key", "Налаштуйте голос і ключ")) { ElevenLabsVoiceSettings() }
            agentRow(.openAI, title: "OpenAI", detail: t("Синтез речи", "Speech synthesis", "Синтез мовлення"), service: "openai-voice", configured: store.openAIVoiceKeyPresent) { OpenAIVoiceSettings() }
            agentRow(.groq, title: "Groq", detail: t("Orpheus · английский", "Orpheus · English", "Orpheus · англійська"), service: "groq", configured: store.groqKeyPresent) { GroqSettingsView() }
            agentRow(.speechmatics, title: "Speechmatics", detail: t("Озвучивание · английский", "Speech · English", "Озвучування · англійська"), service: "speechmatics", configured: store.speechmaticsKeyPresent) { SpeechmaticsSettingsView() }
            agentRow(.deepgram, title: "Deepgram", detail: t("Синтез речи", "Speech synthesis", "Синтез мовлення"), service: "deepgram", configured: store.deepgramKeyPresent) { DeepgramSettingsView() }
        } header: {
            Text(verbatim: t("Голосовые агента", "Agent voice messages", "Голосові агента"))
        } footer: {
            Text(verbatim: t("Выбор озвучки не меняет модель чата и не влияет на распознавание голоса клиента. Облачные сервисы могут расходовать лимит API.", "Voice selection doesn't change the chat model or client transcription. Cloud services may use API credits.", "Вибір озвучування не змінює модель чату й не впливає на розпізнавання голосу клієнта. Хмарні сервіси можуть витрачати ліміт API."))
                .font(.caption)
        }
    }

    private func clientRow<Detail: View>(_ provider: ClientVoiceProvider, title: String, detail: String, symbol: String, service: String, @ViewBuilder destination: @escaping () -> Detail) -> some View {
        let configured = provider == .tinyASR || provider.isConfigured(store: store)
        let selected = ClientVoiceProvider(rawValue: clientProvider) ?? .tinyASR
        return IntegrationServiceRow(title: title,
            detail: configured ? detail : detail + " · " + t("Нет ключа", "No key", "Немає ключа"),
            symbol: symbol, metadata: .service(service),
            activation: Binding(get: { configured && selected == provider }, set: { enabled in
                guard configured else { return }
                if enabled {
                    if provider.isRemote && provider != selected { pendingClient = provider; showClientConfirmation = true }
                    else { clientProvider = provider.rawValue }
                } else if selected == provider { clientProvider = ClientVoiceProvider.tinyASR.rawValue }
            }), canToggle: configured && !(provider == .tinyASR && selected == .tinyASR),
            onClose: { catalogRevision += 1 }, destination: destination)
    }

    private func agentRow<Detail: View>(_ provider: SpeechProvider, title: String, detail: String, service: String, configured: Bool, unavailable: String? = nil, @ViewBuilder destination: @escaping () -> Detail) -> some View {
        let selected = store.effectiveAgentVoiceProvider == provider
        return IntegrationServiceRow(title: title,
            detail: configured ? detail : detail + " · " + (unavailable ?? t("Нет ключа", "No key", "Немає ключа")),
            symbol: provider.icon, metadata: .service(service),
            activation: Binding(get: { configured && selected }, set: { enabled in
                guard configured else { return }
                if enabled { store.selectAgentVoice(provider) }
                else if selected { store.selectAgentVoice(.system) }
            }), canToggle: configured && !(provider == .system && selected),
            onClose: { catalogRevision += 1 }, destination: destination)
    }
}

struct TinyASRVoiceSettings: View {
    @AppStorage("opened.voiceMessage.language") private var voiceLanguage = "auto"

    static var modelsAvailable: Bool {
        #if canImport(TinyASR)
        func exists(_ name: String, _ ext: String) -> Bool {
            Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "TinyASRModels") != nil ||
                Bundle.main.url(forResource: name, withExtension: ext) != nil
        }
        return exists("en-ru-uk", "tzf") && exists("silero_vad", "onnx")
        #else
        return false
        #endif
    }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "TinyASR",
                    detail: t("Живая расшифровка голосовых на iPhone", "Live voice transcription on iPhone", "Жива розшифровка голосових на iPhone"),
                    symbol: "mic.fill", metadata: .service("tinyasr"),
                    status: Self.modelsAvailable ? t("Модель на устройстве", "Model on device", "Модель на пристрої") : t("Модель не найдена", "Model missing", "Модель не знайдено"))
            }
            Section {
                Picker(selection: $voiceLanguage) {
                    Text(verbatim: t("Язык приложения", "App language", "Мова застосунку")).tag("auto")
                    Text("Русский").tag("ru")
                    Text("Українська").tag("uk")
                    Text("English").tag("en")
                } label: {
                    Text(verbatim: t("Язык распознавания", "Recognition language", "Мова розпізнавання"))
                }
                ClientVoiceServiceChoice(provider: .tinyASR)
            } footer: {
                Text(verbatim: t("Без API-ключа, не требует отправки записи в облако.", "No API key or cloud upload required.", "Без API-ключа, не потребує надсилання запису в хмару."))
            }
        }
        .integrationSurface()
        .navigationTitle("TinyASR")
    }
}

/// Selection is independent of the provider chosen for spoken agent replies.
struct ClientVoiceServiceChoice: View {
    let provider: ClientVoiceProvider
    @AppStorage(ClientVoiceProvider.storageKey) private var selection = ClientVoiceProvider.tinyASR.rawValue
    @State private var confirmCloud = false
    private var selected: Bool { selection == provider.rawValue }

    var body: some View {
        Button {
            if provider.isRemote && !selected { confirmCloud = true }
            else { selection = provider.rawValue }
        } label: {
            Label(CatalogLanguage.text("Использовать для голосовых клиента", "Use for client voice messages", "Використовувати для голосових клієнта"),
                systemImage: selected ? "checkmark.circle.fill" : "mic")
                .foregroundStyle(selected ? AppTheme.success : AppTheme.accent)
        }
        .confirmationDialog(
            CatalogLanguage.text("Выбрать облачную расшифровку?", "Choose cloud transcription?", "Вибрати хмарну розшифровку?"),
            isPresented: $confirmCloud, titleVisibility: .visible
        ) {
            Button(CatalogLanguage.text("Выбрать", "Select", "Вибрати")) { selection = provider.rawValue }
            Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: CatalogLanguage.text("При отправке запись будет передана этому сервису для уточнения текста; возможен расход лимита API.", "On send, the recording will go to this service to refine the transcript; API credits may be used.", "Під час надсилання запис буде передано цьому сервісу для уточнення тексту; можливі витрати ліміту API."))
        }
    }
}
