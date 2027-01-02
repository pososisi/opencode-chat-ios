import AVFoundation
import SwiftUI

struct AzureSpeechVoiceSettings: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var sampleAudio = VoiceAudioEngine()
    @State private var key = ""
    @State private var region = AzureSpeechVoiceClient.credentials?.region ?? .westEurope
    @State private var previewLanguage = "ru"
    @State private var working = false
    @State private var issue: String?
    @State private var operation: Task<Void, Never>?
    @State private var operationID = UUID()
    @State private var confirmRemoval = false
    @State private var playbackIdentity = UUID()
    @State private var ownsPreviewSession = false
    @State private var previewPending = false

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Azure Speech",
                    detail: t("Стандартные нейронные голоса · F0: 500 000 символов/мес.", "Standard neural voices · F0: 500,000 characters/month", "Стандартні нейронні голоси · F0: 500 000 символів/міс."),
                    symbol: "waveform", metadata: .service("azure-speech"))
            }
            credentialSection
            if store.azureSpeechKeyPresent { voiceSection }
            if let issue {
                Section { Text(verbatim: issue).font(.caption).foregroundStyle(AppTheme.danger) }
            }
            Section {
                IntegrationDocumentationLink(title: t("Создать ресурс Speech в Azure", "Create a Speech resource in Azure", "Створити ресурс Speech в Azure"),
                    destination: URL(string: "https://portal.azure.com/")!)
                IntegrationDocumentationLink(title: t("Тарифы и лимиты F0", "F0 pricing and limits", "Тарифи та ліміти F0"),
                    destination: URL(string: "https://azure.microsoft.com/en-us/pricing/details/speech/")!)
                IntegrationDocumentationLink(title: t("Документация", "Documentation", "Документація"),
                    destination: URL(string: "https://learn.microsoft.com/en-us/azure/ai-services/speech-service/rest-text-to-speech")!)
            }
        }
        .integrationSurface()
        .navigationTitle("Azure Speech")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            store.azureSpeechKeyPresent = AzureSpeechVoiceClient.hasKey
            if let credentials = AzureSpeechVoiceClient.credentials { region = credentials.region }
            if store.azureSpeechKeyPresent, store.azureSpeechVoices.isEmpty { refresh() }
        }
        .onDisappear {
            operationID = UUID()
            operation?.cancel()
            operation = nil
            working = false
            key = ""
            stopPreview()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openedVoicePlaybackStop)) { notification in
            if notification.object as? UUID != playbackIdentity { interruptPreview() }
        }
        .alert(t("Удалить ключ Azure Speech?", "Remove the Azure Speech key?", "Видалити ключ Azure Speech?"), isPresented: $confirmRemoval) {
            Button(t("Удалить", "Remove", "Видалити"), role: .destructive) { remove() }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: t("Озвучивание Azure отключится. TinyASR продолжит работать.", "Azure speech will be disabled. TinyASR will continue to work.", "Озвучування Azure вимкнеться. TinyASR працюватиме далі."))
        }
    }

    private var credentialSection: some View {
        Section {
            IntegrationCredentialStatus(configured: store.azureSpeechKeyPresent)
            persistentValuePicker(scope: store.menuReceiptScope + "|azure-region",
                currentScope: { store.menuReceiptScope + "|azure-region" }, title: t("Регион ресурса", "Resource region", "Регіон ресурсу"),
                choices: AzureSpeechRegion.allCases.map { ($0, $0.rawValue) }, selection: $region, enabled: !working, validChoice: { _ in !working })
            IntegrationCredentialField(text: $key, saved: store.azureSpeechKeyPresent)
            Button { connect() } label: {
                IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.connect(saved: store.azureSpeechKeyPresent), busy: working)
            }.nativeStretchActionButton().tint(AppTheme.accent)
                .disabled(working || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let credentials = AzureSpeechVoiceClient.credentials {
                LabeledContent(t("Подключённый регион", "Connected region", "Підключений регіон"), value: credentials.region.rawValue)
                Button(role: .destructive) { confirmRemoval = true } label: {
                    Label(t("Удалить ключ", "Remove key", "Видалити ключ"), systemImage: "trash")
                }.disabled(working)
            }
        } footer: {
            IntegrationCredentialHint(storage: .device,
                note: t("В Azure Portal создайте ресурс Speech с уровнем Free F0, скопируйте ключ и регион из Keys and Endpoint. Бесплатный лимит F0 — 500 000 символов стандартного Neural TTS в месяц. Приложение не может узнать тариф по ключу; ресурс S0 может быть платным. Проверка ключа не генерирует голос.",
                        "Create a Speech resource with the Free F0 tier in Azure Portal, then copy the key and region from Keys and Endpoint. F0 includes 500,000 standard neural TTS characters per month. The app cannot verify the pricing tier from a key; S0 resources may incur charges. Key verification does not synthesize audio.",
                        "В Azure Portal створіть ресурс Speech рівня Free F0, скопіюйте ключ і регіон з Keys and Endpoint. Ліміт F0 — 500 000 символів стандартного Neural TTS на місяць. Застосунок не може визначити тариф за ключем; ресурс S0 може бути платним. Перевірка ключа не створює голос."))
        }
    }

    private var voiceSection: some View {
        Section {
            Toggle(isOn: Binding(get: { store.effectiveAgentVoiceProvider == .azureSpeech }, set: { enabled in
                if enabled && store.azureSpeechReady { store.selectAgentVoice(.azureSpeech) }
                else if !enabled && store.speechProvider == .azureSpeech { store.selectAgentVoice(.system) }
            })) {
                Label(t("Голосовые агента", "Agent voices", "Голосові агента"), systemImage: "waveform")
            }.tint(AppTheme.accent)
                .disabled(working || (!store.azureSpeechReady && store.speechProvider != .azureSpeech))
            ForEach(AzureSpeechVoiceClient.supportedLanguages, id: \.self) { language in
                let voices = store.azureSpeechVoices.filter { $0.language == language }
                if !voices.isEmpty {
                    persistentValuePicker(scope: store.menuReceiptScope + "|azure-voice|" + language,
                        currentScope: { store.menuReceiptScope + "|azure-voice|" + language }, title: languageTitle(language),
                        choices: voices.map { ($0.shortName, $0.name + " · " + $0.locale) }, selection: Binding(
                            get: { store.azureSpeechVoiceIDs[language] ?? "" },
                            set: { store.azureSpeechVoiceIDs[language] = $0; stopPreview() }
                        ), enabled: !working, validChoice: { id in
                            !working && store.azureSpeechVoices.contains(where: { $0.language == language && $0.shortName == id })
                        })
                }
            }
            Button { refresh() } label: {
                Label(t("Обновить голоса", "Refresh voices", "Оновити голоси"), systemImage: "arrow.clockwise")
            }.disabled(working)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(verbatim: t("Скорость речи", "Speaking speed", "Швидкість мовлення"))
                    Spacer()
                    Text(verbatim: String(format: "%.2f×", store.azureSpeechSpeed)).monospacedDigit()
                }
                Slider(value: $store.azureSpeechSpeed, in: 0.7...1.2, step: 0.05)
                    .tint(AppTheme.accent).disabled(working)
            }

            persistentValuePicker(scope: store.menuReceiptScope + "|azure-preview-language",
                currentScope: { store.menuReceiptScope + "|azure-preview-language" }, title: t("Язык примера", "Preview language", "Мова прикладу"),
                choices: AzureSpeechVoiceClient.supportedLanguages.map { ($0, languageTitle($0)) }, selection: $previewLanguage,
                enabled: !working, validChoice: { _ in !working })
            Button {
                if sampleAudio.isPlaying { stopPreview() }
                else { preview() }
            } label: {
                Label(sampleAudio.isPlaying ? t("Остановить", "Stop", "Зупинити") :
                    t("Прослушать · расходует лимит", "Preview · uses quota", "Прослухати · витрачає ліміт"),
                    systemImage: sampleAudio.isPlaying ? "stop.circle.fill" : "play.circle")
            }.disabled(working || !store.azureSpeechReady || store.azureSpeechVoiceIDs[previewLanguage] == nil)
        } footer: {
            Text(verbatim: t("Озвучиваемый текст отправляется напрямую в выбранный регион Azure с iPhone. Для неподдерживаемого языка используется системный голос Apple.",
                            "Spoken text is sent directly from the iPhone to your Azure region. Unsupported languages use the local Apple voice.",
                            "Озвучуваний текст надсилається з iPhone напряму до вибраного регіону Azure. Для непідтримуваної мови використовується системний голос Apple."))
        }
    }

    private func languageTitle(_ language: String) -> String {
        switch language { case "ru": return "Русский"; case "uk": return "Українська"; default: return "English" }
    }

    @MainActor
    private func begin(preview: Bool = false, _ action: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        stopPreview()
        working = true
        previewPending = preview
        issue = nil
        let token = UUID()
        operationID = token
        operation = Task { @MainActor in
            defer {
                if operationID == token {
                    working = false
                    previewPending = false
                    operation = nil
                }
            }
            do { try await action() }
            catch is CancellationError { return }
            catch { if !Task.isCancelled, operationID == token { issue = error.localizedDescription } }
        }
    }

    @MainActor
    private func connect() {
        let candidate = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedRegion = region
        begin {
            try await store.connectAzureSpeech(key: candidate, region: selectedRegion)
            key = ""
        }
    }

    @MainActor
    private func refresh() { begin { try await store.refreshAzureSpeechVoices() } }

    @MainActor
    private func preview() {
        guard !VoiceMessageRecorder.microphoneInUse else {
            issue = CatalogLanguage.text("Сначала завершите запись.", "Finish recording first.", "Спочатку завершіть запис.")
            return
        }
        let language = previewLanguage
        let phrase: String
        switch language {
        case "ru": phrase = "Привет! Это голос вашего агента в Opened Chat."
        case "uk": phrase = "Привіт! Це голос вашого агента в Opened Chat."
        default: phrase = "Hello! This is your agent's voice in Opened Chat."
        }
        begin(preview: true) {
            let data = try await store.azureSpeech(text: phrase, language: language)
            try Task.checkCancellation()
            guard !VoiceMessageRecorder.microphoneInUse else { throw VoiceAudioError.playbackFailed }
            NotificationCenter.default.post(name: .openedVoicePlaybackStop, object: playbackIdentity)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
            ownsPreviewSession = true
            do { try sampleAudio.play(data: data) { stopPreview() } }
            catch { stopPreview(); throw error }
        }
    }

    @MainActor
    private func interruptPreview() {
        if previewPending {
            operationID = UUID()
            operation?.cancel()
            operation = nil
            working = false
            previewPending = false
        }
        stopPreview()
    }

    @MainActor
    private func stopPreview() {
        guard sampleAudio.isPlaying || ownsPreviewSession else { return }
        sampleAudio.stopPlayback()
        if ownsPreviewSession {
            ownsPreviewSession = false
            if !VoiceMessageRecorder.microphoneInUse {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    @MainActor
    private func remove() {
        operationID = UUID()
        operation?.cancel()
        operation = nil
        stopPreview()
        store.removeAzureSpeechKey()
        key = ""
        issue = store.azureSpeechKeyPresent ? t("Не удалось удалить ключ.", "Could not remove key.", "Не вдалося видалити ключ.") : nil
    }
}
