import AVFoundation
import SwiftUI

struct DeepgramSettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var confirmation: IntegrationConfirmation?
    @State private var key = ""
    @State private var showKeyForm = false
    @State private var isSaving = false
    @State private var isTesting = false
    @State private var isPlayingSample = false
    @State private var testStatus: String?
    @State private var sampleStatus: String?
    @State private var samplePlayer: AVAudioPlayer?
    @State private var showDeleteConfirm = false

    private let consoleURL = URL(string: "https://console.deepgram.com/")!
    private let docsURL = URL(string: "https://developers.deepgram.com/")!

    private var isConnected: Bool {
        store.deepgramKeyPresent
    }

    var body: some View {
        List {
            Section {
                header
            }

            if !isConnected || showKeyForm {
                keySection
            }

            if isConnected {
                statusSection
                dialogSection
                ttsSection
                testSection
                deleteSection
            }

            infoSection
        }
        .integrationSurface()
        .navigationTitle("Deepgram")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Удалить ключ Deepgram?", isPresented: $showDeleteConfirm) {
            Button("Удалить", role: .destructive) {
                removeKey()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(verbatim: CatalogLanguage.text("Озвучивание через Deepgram перестанет работать, пока вы не подключите ключ снова.",
                "Deepgram synthesis stops until you reconnect a key.", "Озвучення через Deepgram перестане працювати, доки ви знову не підключите ключ."))
        }
    }

    private var header: some View {
        IntegrationDetailHeader(title: "Deepgram", detail: CatalogLanguage.text("Синтез речи", "Speech synthesis", "Синтез мовлення"),
                                symbol: "waveform", metadata: .service("deepgram"), confirmation: store.deepgramKeyPresent ? confirmation : nil)
    }

    private var keySection: some View {
        Section {
            IntegrationCredentialStatus(configured: isConnected)
            IntegrationCredentialField(text: $key, saved: isConnected)

            Button {
                connect()
            } label: {
                IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.connect(saved: isConnected, token: false), busy: isSaving)
            }
            .nativeStretchActionButton()
            .tint(AppTheme.accent)
            .disabled(isSaving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if isConnected {
                Button("Отмена") {
                    key = ""
                    showKeyForm = false
                }
                .foregroundStyle(.secondary)
            }

            if let message = store.deepgramError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
        } footer: {
            IntegrationCredentialHint(storage: .device, note: CatalogLanguage.text("Аудиозапросы идут напрямую Deepgram, не на OpenCode.", "Audio requests go directly to Deepgram, not OpenCode.", "Аудіозапити йдуть напряму Deepgram, не на OpenCode."))
        }
    }

    private var statusSection: some View {
        Section {
            LabeledContent("Ключ") {
                Label("Подключён", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(AppTheme.success)
            }


            LabeledContent("Озвучка") {
                Text(
                    store.deepgramTTSMode == .deepgram
                        ? "\(store.deepgramRussianVoice.title) · Flux TTS"
                        : "Системный голос iOS"
                )
                .foregroundStyle(.secondary)
            }

            if !showKeyForm {
                Button {
                    showKeyForm = true
                } label: {
                    Label("Заменить ключ", systemImage: "arrow.triangle.2.circlepath")
                }
            }
        } header: {
            Text("Подключение")
        } footer: {
            Text(verbatim: CatalogLanguage.text("Текст для озвучивания передаётся с iPhone напрямую в api.deepgram.com.",
                "Text for synthesis goes directly from iPhone to api.deepgram.com.", "Текст для озвучення надсилається з iPhone безпосередньо до api.deepgram.com."))
        }
    }

    private var dialogSection: some View {
        Section {
            if store.speechProvider == .deepgram && store.voiceTTSEnabled {
                Label(CatalogLanguage.text("Используется для озвучивания", "Used for response speech", "Використовується для озвучування"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.success)
            } else {
                Button {
                    store.selectAgentVoice(.deepgram)
                    AppHaptics.light()
                } label: {
                    Label(CatalogLanguage.text("Использовать для озвучивания", "Use for response speech", "Використовувати для озвучування"), systemImage: "waveform")
                }
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Озвучивание ответов", "Response speech", "Озвучування відповідей"))
        } footer: {
            Text(verbatim: CatalogLanguage.text("Deepgram озвучивает ответы агента. Расшифровка голосовых клиента всегда работает локально через TinyASR.", "Deepgram speaks agent responses. Client voice transcription always runs locally through TinyASR.", "Deepgram озвучує відповіді агента. Розшифрування голосових клієнта завжди працює локально через TinyASR."))
        }
    }

    private var ttsSection: some View {
        Section {
            Picker("Озвучка", selection: $store.deepgramTTSMode) {
                ForEach(DeepgramTTSMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if store.deepgramTTSMode == .deepgram {
                persistentChoiceMenu(scope: store.menuReceiptScope + "|deepgramRussianVoice",
                    currentScope: { store.menuReceiptScope + "|deepgramRussianVoice" }, title: L10n.text("Русский голос"),
                    options: DeepgramVoice.russianVoices, optionTitle: { voice in voice.title + " · " + voice.subtitle },
                    isSelected: { voice in voice == store.deepgramRussianVoice }, select: { voice in store.deepgramRussianVoice = voice }) {
                    choiceRow(
                        title: "Русский голос",
                        value: "\(store.deepgramRussianVoice.title) · \(store.deepgramRussianVoice.subtitle)"
                    )
                }

                persistentChoiceMenu(scope: store.menuReceiptScope + "|deepgramEnglishVoice",
                    currentScope: { store.menuReceiptScope + "|deepgramEnglishVoice" }, title: L10n.text("Английский голос"),
                    options: DeepgramVoice.englishVoices, optionTitle: { voice in voice.title + " · " + voice.subtitle },
                    isSelected: { voice in voice == store.deepgramEnglishVoice }, select: { voice in store.deepgramEnglishVoice = voice }) {
                    choiceRow(
                        title: "Английский голос",
                        value: "\(store.deepgramEnglishVoice.title) · \(store.deepgramEnglishVoice.subtitle)"
                    )
                }
            }
        } header: {
            Text("Озвучка")
        } footer: {
            Text(verbatim: store.deepgramTTSMode == .deepgram
                    ? CatalogLanguage.text("Flux TTS использует русский и английский голоса. При ошибке синтеза остаток фразы прочитает системный голос.",
                        "Flux TTS uses Russian and English voices. If synthesis fails, the system voice reads the remaining text.",
                        "Flux TTS використовує російський та англійський голоси. У разі помилки синтезу решту фрази прочитає системний голос.")
                    : CatalogLanguage.text("Ответ агента читает системный голос iOS.", "Agent replies are spoken by the iOS system voice.", "Відповідь агента озвучує системний голос iOS."))
        }
    }

    private var testSection: some View {
        Section {
            Button {
                testKey()
            } label: {
                HStack {
                    if isTesting {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(LocalizedStringKey(isTesting ? "Проверяем…" : "Проверить ключ"))
                }
            }
            .disabled(isTesting)

            if store.deepgramTTSMode == .deepgram {
                Button {
                    playSample()
                } label: {
                    HStack {
                        if isPlayingSample {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Label("Прослушать русский голос", systemImage: "speaker.wave.2.fill")
                    }
                }
                .disabled(isPlayingSample)
            }

            if let testStatus {
                Text(testStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let sampleStatus {
                Text(sampleStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Проверка")
        } footer: {
            Text(verbatim: CatalogLanguage.text("Проверка ключа не передаёт аудио. Пример озвучки расходует несколько символов TTS.",
                "Key verification sends no audio. The voice sample uses a few TTS characters.", "Перевірка ключа не надсилає аудіо. Зразок озвучення витрачає кілька символів TTS."))
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Label("Удалить ключ Deepgram", systemImage: "trash")
            }
        }
    }

    private var infoSection: some View {
        Section {
            IntegrationDocumentationLink(title: CatalogLanguage.text("Получить API-ключ", "Get API key", "Отримати API-ключ"), destination: consoleURL)
            IntegrationDocumentationLink(title: CatalogLanguage.text("Документация", "Documentation", "Документація"), destination: docsURL)
        } header: {
            Text(verbatim: CatalogLanguage.text("Документация", "Documentation", "Документація"))
        }
    }

    private func choiceRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.primary)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func connect() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !isSaving else { return }

        confirmation = nil
        isSaving = true
        testStatus = nil

        Task { @MainActor in
            let success = await store.connectDeepgram(key: value)
            isSaving = false

            if success {
                confirmation = .init(kind: .verified)
                key = ""
                showKeyForm = false
                testStatus = "Ключ принят · api.deepgram.com"
            }
        }
    }

    private func testKey() {
        guard !isTesting else { return }
        isTesting = true
        testStatus = nil

        Task { @MainActor in
            let success = await store.verifyDeepgramKey()
            isTesting = false
            testStatus = success
                ? "Ключ работает · api.deepgram.com"
                : store.deepgramError
        }
    }

    private func playSample() {
        guard !isPlayingSample else { return }
        isPlayingSample = true
        sampleStatus = nil
        samplePlayer?.stop()

        Task { @MainActor in
            do {
                let data = try await store.deepgramSpeech(
                    text: "Привет! Это голос Deepgram. Русская речь звучит естественно."
                )
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                try? session.setActive(true)
                let player = try AVAudioPlayer(data: data)
                samplePlayer = player
                player.prepareToPlay()
                player.play()
                isPlayingSample = false
                sampleStatus = "Играет \(store.deepgramRussianVoice.title) · \(store.deepgramRussianVoice.subtitle)"
            } catch {
                isPlayingSample = false
                sampleStatus = error.localizedDescription
            }
        }
    }

    private func removeKey() {
        samplePlayer?.stop()
        samplePlayer = nil
        testStatus = nil
        sampleStatus = nil
        store.disconnectDeepgram()
    }
}
