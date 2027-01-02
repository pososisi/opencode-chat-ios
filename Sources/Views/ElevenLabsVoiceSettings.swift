import AVFoundation
import SwiftUI

struct ElevenLabsVoiceSettings: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var sampleAudio = VoiceAudioEngine()
    @State private var key = ""
    @State private var working = false
    @State private var issue: String?
    @State private var operation: Task<Void, Never>?
    @State private var operationID = UUID()
    @State private var confirmRemoval = false
    @State private var playbackIdentity = UUID()
    @State private var ownsPreviewSession = false
    @State private var previewPending = false

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    private var canSpeak: Bool {
        store.elevenLabsKeyPresent && ElevenLabsVoiceClient.validVoiceID(store.elevenLabsVoiceID)
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "ElevenLabs",
                    detail: t("Быстрый синтез голоса агента · Flash v2.5", "Fast agent speech synthesis · Flash v2.5", "Швидкий синтез голосу агента · Flash v2.5"),
                    symbol: "waveform.circle.fill", metadata: .service("elevenlabs"))
            }
            credentialSection
            if store.elevenLabsKeyPresent {
                voiceSection
            }
            if let issue {
                Section { Text(verbatim: issue).font(.caption).foregroundStyle(AppTheme.danger) }
            }
            Section {
                IntegrationDocumentationLink(title: t("Документация", "Documentation", "Документація"),
                    destination: URL(string: "https://elevenlabs.io/docs/api-reference/text-to-speech/convert")!)
                IntegrationDocumentationLink(title: t("Тарифы", "Plans and pricing", "Тарифи"),
                    destination: URL(string: "https://elevenlabs.io/pricing")!)
            }
        }
        .integrationSurface()
        .navigationTitle("ElevenLabs")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            store.elevenLabsKeyPresent = ElevenLabsVoiceClient.hasKey
            if store.elevenLabsKeyPresent, store.elevenLabsVoices.isEmpty { refresh() }
        }
        .onDisappear {
            operationID = UUID()
            operation?.cancel()
            operation = nil
            working = false
            key = ""
            stopPreview()
        }
        .onChange(of: store.elevenLabsVoiceID) { _ in stopPreview() }
        .onChange(of: store.elevenLabsSpeed) { _ in stopPreview() }
        .onReceive(NotificationCenter.default.publisher(for: .openedVoicePlaybackStop)) { notification in
            if notification.object as? UUID != playbackIdentity { interruptPreview() }
        }
        .alert(t("Удалить ключ ElevenLabs?", "Remove the ElevenLabs key?", "Видалити ключ ElevenLabs?"),
               isPresented: $confirmRemoval) {
            Button(t("Удалить", "Remove", "Видалити"), role: .destructive) { remove() }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: t("Озвучивание через ElevenLabs отключится. Запись и TinyASR продолжат работать.", "ElevenLabs speech will be disabled. Recording and TinyASR will keep working.", "Озвучування через ElevenLabs вимкнеться. Запис і TinyASR працюватимуть далі."))
        }
    }

    private var credentialSection: some View {
        Section {
            IntegrationCredentialStatus(configured: store.elevenLabsKeyPresent)
            IntegrationCredentialField(text: $key, saved: store.elevenLabsKeyPresent)
            Button { connect() } label: {
                IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.connect(saved: store.elevenLabsKeyPresent),
                                                 busy: working)
            }
            .nativeStretchActionButton()
            .tint(AppTheme.accent)
            .disabled(working || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if store.elevenLabsKeyPresent {
                Button(role: .destructive) { confirmRemoval = true } label: {
                    Label(t("Удалить ключ", "Remove key", "Видалити ключ"), systemImage: "trash")
                }.disabled(working)
            }
        } header: {
            Text(verbatim: t("Подключение", "Connection", "Підключення"))
        } footer: {
            IntegrationCredentialHint(storage: .device,
                note: t("Ключу нужны права на чтение списка голосов и синтез речи. Проверка ключа не генерирует аудио. Озвучиваемый текст передаётся ElevenLabs напрямую с iPhone. Бесплатный лимит и условия тарифа ограничены.",
                        "Allow voice-list read and text-to-speech permissions on the key. Key verification does not generate audio. Spoken text goes directly from your iPhone to ElevenLabs. The free allowance and plan terms are limited.",
                        "Ключу потрібні права на читання списку голосів і синтез мовлення. Перевірка ключа не створює аудіо. Озвучуваний текст передається ElevenLabs напряму з iPhone. Безкоштовний ліміт та умови тарифу обмежені."))
        }
    }

    private var voiceSection: some View {
        Section {
            Toggle(isOn: Binding(get: { store.speechProvider == .elevenLabs }, set: { enabled in
                if enabled && canSpeak { store.selectAgentVoice(.elevenLabs) }
                else if !enabled && store.speechProvider == .elevenLabs { store.selectAgentVoice(.system) }
            })) {
                Label(t("Голосовые агента", "Agent voices", "Голосові агента"), systemImage: "waveform")
            }
            .tint(AppTheme.accent)
            .disabled(working || (!canSpeak && store.speechProvider != .elevenLabs))

            if !store.elevenLabsVoices.isEmpty {
                persistentValuePicker(scope: store.menuReceiptScope + "|elevenlabs-voice",
                    currentScope: { store.menuReceiptScope + "|elevenlabs-voice" }, title: t("Голос", "Voice", "Голос"),
                    choices: store.elevenLabsVoices.map { ($0.voiceID, $0.name) }, selection: $store.elevenLabsVoiceID,
                    enabled: !working, validChoice: { id in !working && store.elevenLabsVoices.contains(where: { $0.voiceID == id }) })
            } else {
                Text(verbatim: t("Обновите доступные голоса.", "Refresh available voices.", "Оновіть доступні голоси."))
                    .foregroundStyle(.secondary)
            }

            Button { refresh() } label: {
                Label(t("Обновить голоса", "Refresh voices", "Оновити голоси"), systemImage: "arrow.clockwise")
            }.disabled(working)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(verbatim: t("Скорость речи", "Speaking speed", "Швидкість мовлення"))
                    Spacer()
                    Text(verbatim: String(format: "%.2f×", store.elevenLabsSpeed)).monospacedDigit()
                }
                Slider(value: $store.elevenLabsSpeed, in: 0.7...1.2, step: 0.05)
                    .tint(AppTheme.accent)
                    .disabled(working)
                    .accessibilityLabel(Text(verbatim: t("Скорость речи", "Speaking speed", "Швидкість мовлення")))
            }

            Button {
                if sampleAudio.isPlaying { stopPreview() }
                else { preview() }
            } label: {
                Label(sampleAudio.isPlaying ? t("Остановить", "Stop", "Зупинити") :
                    t("Прослушать голос · расходует лимит", "Preview voice · uses credits", "Прослухати голос · витрачає ліміт"),
                    systemImage: sampleAudio.isPlaying ? "stop.circle.fill" : "play.circle")
            }
            .disabled(working || !canSpeak)
        } header: {
            Text(verbatim: t("Озвучивание ответов", "Response speech", "Озвучування відповідей"))
        } footer: {
            Text(verbatim: t("Flash v2.5 поддерживает русский, украинский и английский. Это синтезированный голос; на распознавание голосовых клиента выбор не влияет.",
                            "Flash v2.5 supports Russian, Ukrainian and English. Speech is AI-generated; this does not change client transcription.",
                            "Flash v2.5 підтримує українську, російську та англійську. Голос синтезований ШІ; вибір не впливає на розпізнавання голосових клієнта."))
        }
    }

    @MainActor
    private func begin(preview: Bool = false, _ action: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        if sampleAudio.isPlaying { stopPreview() }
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
            catch {
                guard !Task.isCancelled, operationID == token else { return }
                issue = error.localizedDescription
            }
        }
    }

    @MainActor
    private func connect() {
        let candidate = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return }
        begin {
            try await store.connectElevenLabs(key: candidate)
            key = ""
        }
    }

    @MainActor
    private func refresh() { begin { try await store.refreshElevenLabsVoices() } }

    @MainActor
    private func preview() {
        guard !VoiceMessageRecorder.microphoneInUse else {
            issue = t("Сначала завершите запись.", "Finish recording first.", "Спочатку завершіть запис.")
            return
        }
        begin(preview: true) {
            let phrase = t("Привет! Это голос вашего агента в Opened Chat.",
                           "Hello! This is your agent's voice in Opened Chat.",
                           "Привіт! Це голос вашого агента в Opened Chat.")
            let data = try await store.elevenLabsSpeech(text: phrase)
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
        if sampleAudio.isPlaying { stopPreview() }
        store.removeElevenLabsKey()
        key = ""
        issue = store.elevenLabsKeyPresent ? t("Не удалось удалить ключ.", "Could not remove the key.", "Не вдалося видалити ключ.") : nil
    }
}
