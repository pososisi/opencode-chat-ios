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
                recognitionSection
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
            Text("Распознавание и озвучка через Deepgram перестанут работать, пока вы не подключите ключ снова.")
        }
    }

    private var header: some View {
        IntegrationDetailHeader(title: "Deepgram", detail: CatalogLanguage.text("Распознавание речи и озвучка", "Speech recognition and synthesis", "Розпізнавання та синтез мовлення"),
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

            LabeledContent("Распознавание") {
                Text("Nova-3 · \(store.deepgramLanguage.title)")
                    .foregroundStyle(.secondary)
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
            Text("Распознавание и озвучка вызываются с iPhone напрямую через api.deepgram.com. Модель Nova-3 понимает русский и английский.")
        }
    }

    private var dialogSection: some View {
        Section {
            ClientVoiceServiceChoice(provider: .deepgram)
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
            Text(verbatim: CatalogLanguage.text("Deepgram может озвучивать ответы агента. Для голосовых клиента TinyASR или выбранный сервис настраиваются отдельно.", "Deepgram can speak agent responses. TinyASR or the selected client transcription service is configured separately.", "Deepgram може озвучувати відповіді агента. TinyASR або вибраний сервіс розшифровки клієнта налаштовується окремо."))
        }
    }

    private var recognitionSection: some View {
        Section {
            Menu {
                ForEach(DeepgramLanguage.allCases) { language in
                    Button {
                        store.deepgramLanguage = language
                    } label: {
                        if language == store.deepgramLanguage {
                            Label("\(language.title) · \(language.subtitle)", systemImage: "checkmark")
                        } else {
                            Text("\(language.title) · \(language.subtitle)")
                        }
                    }
                }
            } label: {
                choiceRow(
                    title: "Язык",
                    value: "\(store.deepgramLanguage.title) · \(store.deepgramLanguage.subtitle)"
                )
            }
        } header: {
            Text("Распознавание")
        } footer: {
            Text(
                store.deepgramLanguage == .auto
                    ? "«Авто» включает многоязычный режим Nova-3: язык определяется сам, в том числе если вы переключаетесь между русским и английским внутри записи."
                    : "Nova-3 распознаёт выбранный язык. Для смешанной речи выберите «Авто» — модель будет переключаться сама."
            )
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
                Menu {
                    ForEach(DeepgramVoice.russianVoices) { voice in
                        Button {
                            store.deepgramRussianVoice = voice
                        } label: {
                            if voice == store.deepgramRussianVoice {
                                Label("\(voice.title) · \(voice.subtitle)", systemImage: "checkmark")
                            } else {
                                Text("\(voice.title) · \(voice.subtitle)")
                            }
                        }
                    }
                } label: {
                    choiceRow(
                        title: "Русский голос",
                        value: "\(store.deepgramRussianVoice.title) · \(store.deepgramRussianVoice.subtitle)"
                    )
                }

                Menu {
                    ForEach(DeepgramVoice.englishVoices) { voice in
                        Button {
                            store.deepgramEnglishVoice = voice
                        } label: {
                            if voice == store.deepgramEnglishVoice {
                                Label("\(voice.title) · \(voice.subtitle)", systemImage: "checkmark")
                            } else {
                                Text("\(voice.title) · \(voice.subtitle)")
                            }
                        }
                    }
                } label: {
                    choiceRow(
                        title: "Английский голос",
                        value: "\(store.deepgramEnglishVoice.title) · \(store.deepgramEnglishVoice.subtitle)"
                    )
                }
            }
        } header: {
            Text("Озвучка")
        } footer: {
            Text(
                store.deepgramTTSMode == .deepgram
                    ? "Flux TTS читает русский текст русским голосом, английский — английским. Это единственный сервис в приложении с русской озвучкой. Если Deepgram не ответит, остаток фразы прочитает системный голос."
                    : "Ответ агента читает системный голос iOS. Deepgram по-прежнему расшифровывает речь."
            )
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
            Text("Проверка ключа обращается к Deepgram напрямую с iPhone и не тратит минуты распознавания. Пример озвучки расходует несколько символов TTS.")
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
                testStatus = "Ключ принят · Nova-3 · \(store.deepgramLanguage.title)"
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
