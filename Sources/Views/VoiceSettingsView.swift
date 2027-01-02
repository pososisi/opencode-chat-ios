import SwiftUI

/// TinyASR is always the local recognizer. Only synthesis providers can be
/// selected here; no client transcription provider or cloud-STT switches.
struct VoiceSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var pendingAgentVoiceStudio: VoiceStudioPreferences.Snapshot?
    @State private var showAgentConfirmation = false
    @State private var catalogRevision = 0
    @State private var showTinyASR = false

    // Keep compatibility with the agent voice setup card's entry point.
    init(initialAgentCategory: Bool = false) {}

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    var body: some View {
        let _ = catalogRevision
        List {
            agentSection
            tinyASRSection
        }
        .integrationSurface()
        .navigationTitle(Text(verbatim: t("Речь и голос", "Speech & voice", "Мовлення і голос")))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(t("Использовать VoiceStudio для голоса агента?", "Use VoiceStudio for agent speech?", "Використовувати VoiceStudio для голосу агента?"),
                            isPresented: $showAgentConfirmation, titleVisibility: .visible) {
            Button(t("Выбрать", "Select", "Вибрати")) {
                defer { pendingAgentVoiceStudio = nil; catalogRevision += 1 }
                guard let snapshot = pendingAgentVoiceStudio, snapshot.ttsReady,
                      (try? VoiceStudioPreferences.authorize(tts: true, expected: snapshot)) != nil else { return }
                store.selectAgentVoice(.voiceStudio)
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) { pendingAgentVoiceStudio = nil }
        } message: {
            if let snapshot = pendingAgentVoiceStudio {
                Text(verbatim: snapshot.configuration.endpoint + "\n" + t("Текст ответов будет передан выбранному серверу для озвучивания.", "Reply text will go to your chosen server for synthesis.", "Текст відповідей передається вибраному серверу для озвучування."))
            }
        }
        .sheet(isPresented: $showTinyASR) {
            NavigationStack {
                TinyASRVoiceSettings()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showTinyASR = false } label: {
                                Text(t("Закрыть", "Close", "Закрити")).accentActionForeground(minimumContrast: 4.5)
                            }
                        }
                    }
            }.integrationSheetBackdrop()
        }
    }

    private var tinyASRSection: some View {
        Section {
            Button {
                showTinyASR = true
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    IntegrationBrandBadge(name: "TinyASR", symbol: "mic.fill")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "TinyASR").font(.body.weight(.semibold)).foregroundStyle(AppTheme.primaryInk)
                        Text(verbatim: TinyASRVoiceSettings.modelsAvailable
                             ? t("На iPhone · RU / UK / EN", "On iPhone · RU / UK / EN", "На iPhone · RU / UK / EN")
                             : t("Модель не найдена", "Model missing", "Модель не знайдена"))
                            .font(.caption).foregroundStyle(.secondary)
                        IntegrationMetadataLines(metadata: .service("tinyasr"))
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        } header: {
            Text(verbatim: t("Распознавание речи", "Speech recognition", "Розпізнавання мовлення"))
        } footer: {
            Text(verbatim: t("TinyASR всегда включён для голосовых клиента. Расшифровка работает на iPhone без отправки аудио на сторонний сервис.",
                            "TinyASR is always used for client voice messages. Transcription runs on your iPhone with no audio sent to a third-party service.",
                            "TinyASR завжди використовується для голосових клієнта. Розшифрування працює на iPhone без надсилання аудіо сторонньому сервісу."))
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
            agentRow(.voiceStudio, title: "VoiceStudio", detail: t("Свой сервер · синтез речи", "Your server · speech synthesis", "Власний сервер · синтез мовлення"), service: "voicestudio", configured: VoiceStudioPreferences.snapshot?.ttsReady == true, unavailable: t("Настройте сервер и голос", "Configure server and voice", "Налаштуйте сервер і голос")) { VoiceStudioSettings() }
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

    private func agentRow<Detail: View>(_ provider: SpeechProvider, title: String, detail: String, service: String, configured: Bool, unavailable: String? = nil, @ViewBuilder destination: @escaping () -> Detail) -> some View {
        let selected = store.effectiveAgentVoiceProvider == provider && (provider != .voiceStudio || VoiceStudioPreferences.snapshot?.ttsAuthorized == true)
        return IntegrationServiceRow(title: title,
            detail: configured ? detail : detail + " · " + (unavailable ?? t("Нет ключа", "No key", "Немає ключа")),
            symbol: provider.icon, metadata: .service(service),
            activation: Binding(get: { configured && selected }, set: { enabled in
                guard configured else { return }
                if enabled {
                    if provider == .voiceStudio && !selected {
                        guard let snapshot = VoiceStudioPreferences.snapshot, snapshot.ttsReady else { return }
                        pendingAgentVoiceStudio = snapshot; showAgentConfirmation = true
                    } else { store.selectAgentVoice(provider) }
                }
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
        return exists("en-ru-uk", "tzf") && exists("silero_vad", "onnx") && exists("tinylid", "bin")
        #else
        return false
        #endif
    }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "TinyASR",
                    detail: t("Локальная расшифровка голосовых на iPhone", "On-device voice transcription", "Локальна розшифровка голосових на iPhone"),
                    symbol: "mic.fill", metadata: .service("tinyasr"),
                    status: Self.modelsAvailable ? t("Модель на устройстве", "Model on device", "Модель на пристрої") : t("Модель не найдена", "Model missing", "Модель не знайдено"))
            }
            Section {
                persistentValuePicker(scope: "tinyasr.language", currentScope: { "tinyasr.language" },
                    title: t("Язык распознавания", "Recognition language", "Мова розпізнавання"),
                    choices: [("auto", t("Авто · RU / UK / EN", "Auto · RU / UK / EN", "Авто · RU / UK / EN")), ("ru", "Русский"), ("uk", "Українська"), ("en", "English")],
                    selection: $voiceLanguage)
            } footer: {
                Text(verbatim: t("Авто определяет русский, украинский и английский по речи. Переключается между фразами, а не мгновенно внутри слова. Для расшифровки запись не отправляется на сервер; ключ не нужен.", "Auto identifies Russian, Ukrainian and English from speech. Switches between phrases, not instantly within a word. No API key or server upload is needed for transcription.", "Авто визначає російську, українську й англійську за мовленням. Перемикається між фразами, а не миттєво всередині слова. Для розшифрування запис не надсилається на сервер; ключ не потрібен."))
            }
        }
        .integrationSurface()
        .navigationTitle("TinyASR")
    }
}
