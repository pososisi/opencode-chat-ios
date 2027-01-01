import AVFoundation
import SwiftUI

struct GroqSettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var confirmation: IntegrationConfirmation?
    @State private var key = ""
    @State private var isSaving = false
    @State private var showKeyForm = false
    @State private var errorText: String?
    @State private var testStatus: String?
    @State private var isTesting = false
    @State private var samplePlayer: AVAudioPlayer?
    @State private var synthesizer = AVSpeechSynthesizer()

    private let keysURL = URL(string: "https://console.groq.com/keys")!
    private let docsURL = URL(string: "https://console.groq.com/docs/text-to-speech/orpheus")!

    private var isConnected: Bool {
        store.groqKeyPresent
    }

    private var textModels: [GroqModelInfo] {
        let live = store.groqModels.filter(\.isText)
        return live.isEmpty ? GroqCatalog.textModels : live
    }

    private var transcriptionModels: [GroqModelInfo] {
        let live = store.groqModels.filter(\.isTranscription)
        return live.isEmpty ? GroqCatalog.transcriptionModels : live
    }

    private var speechModels: [GroqModelInfo] {
        let live = store.groqModels.filter(\.isSpeech)
        return live.isEmpty ? GroqCatalog.speechModels : live
    }

    private var voices: [GroqVoice] {
        GroqCatalog.voicesByModel[store.groqTTSModel] ?? GroqCatalog.voices
    }

    private var selectedVoice: GroqVoice? {
        voices.first { $0.id == store.groqTTSVoice } ?? voices.first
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
                textModelSection
                audioSection
                if store.groqServerError != nil || store.groqModelsError != nil {
                    warningSection
                }
                testSection
                deleteSection
            }

            infoSection
        }
        .integrationSurface()
        .navigationTitle("Groq")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if isConnected {
                await store.refreshGroqModels()
            }
        }
        .onChange(of: store.groqTTSModel) { newModel in
            let items = GroqCatalog.voicesByModel[newModel] ?? GroqCatalog.voices
            if !items.contains(where: { $0.id == store.groqTTSVoice }) {
                store.groqTTSVoice = items.first?.id ?? "hannah"
            }
        }
        .alert("Удалить ключ Groq?", isPresented: $showDeleteConfirm) {
            Button("Удалить", role: .destructive) {
                removeKey()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Текстовые модели Groq, Whisper и Orpheus перестанут работать, пока вы не подключите ключ снова. Speechmatics, если он подключён, продолжит распознавать речь.")
        }
    }

    @State private var showDeleteConfirm = false

    private var header: some View {
        IntegrationDetailHeader(title: "Groq", detail: CatalogLanguage.text("Текстовые модели, распознавание и озвучивание", "Text models, transcription and speech", "Текстові моделі, розпізнавання та озвучування"),
                                symbol: "bolt.fill", metadata: .service("groq"), confirmation: store.groqKeyPresent ? confirmation : nil)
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
                    errorText = nil
                    showKeyForm = false
                }
                .foregroundStyle(.secondary)
            }

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
        } footer: {
            IntegrationCredentialHint(storage: .deviceAndServer, note: CatalogLanguage.text("Аудио работает с iPhone. Текстовые модели используют сервер OpenCode.", "Audio runs from your iPhone. Text models use the OpenCode server.", "Аудіо працює з iPhone. Текстові моделі використовують сервер OpenCode."))
        }
    }

    private var statusSection: some View {
        Section {
            LabeledContent("Ключ") {
                Label("Подключён", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(AppTheme.success)
            }

            LabeledContent("Модели Groq на сервере") {
                if store.groqServerConnected {
                    Label("Доступны", systemImage: "checkmark.seal.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(AppTheme.success)
                } else {
                    Label("Нет", systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(AppTheme.warning)
                }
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
            Text(verbatim: CatalogLanguage.text("Groq предоставляет текстовые модели и синтез речи. Выбор сервиса озвучивания не меняет модель чата.", "Groq provides text models and speech synthesis. Choosing a speech service does not change the chat model.", "Groq надає текстові моделі й синтез мовлення. Вибір сервісу озвучування не змінює модель чату."))
        }
    }

    private var dialogSection: some View {
        Section {
            ClientVoiceServiceChoice(provider: .groq)
            if store.speechProvider == .groq && store.voiceTTSEnabled {
                Label(CatalogLanguage.text("Используется для озвучивания", "Used for response speech", "Використовується для озвучування"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.success)
            } else {
                Button {
                    store.selectAgentVoice(.groq)
                    AppHaptics.light()
                } label: {
                    Label(CatalogLanguage.text("Использовать для озвучивания", "Use for response speech", "Використовувати для озвучування"), systemImage: "waveform")
                }
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Озвучивание ответов", "Response speech", "Озвучування відповідей"))
        } footer: {
            Text(verbatim: CatalogLanguage.text("Groq может озвучивать ответы агента. Для голосовых клиента TinyASR или выбранный сервис настраиваются отдельно.", "Groq can speak agent responses. TinyASR or the selected client transcription service is configured separately.", "Groq може озвучувати відповіді агента. TinyASR або вибраний сервіс розшифровки клієнта налаштовується окремо."))
        }
    }

    private var textModelSection: some View {
        Section {
            Menu {
                ForEach(textModels) { model in
                    Button {
                        store.groqTextModel = model.id
                    } label: {
                        if model.id == store.groqTextModel {
                            Label(model.displayName, systemImage: "checkmark")
                        } else {
                            Text(model.displayName)
                        }
                    }
                }
            } label: {
                choiceRow(
                    title: "Модель",
                    value: store.groqTextModel.isEmpty
                        ? "Не выбрана"
                        : store.groqModelName(for: store.groqTextModel)
                )
            }
        } header: {
            Text("Модель для текста")
        } footer: {
            Text("Когда в «Речь и голос» выбран Groq, агент в диалоге отвечает этой моделью. GPT-OSS 120B — компромисс скорости и качества; 20B — самый быстрый.")
        }
    }

    private var audioSection: some View {
        Section {
            Menu {
                ForEach(transcriptionModels) { model in
                    Button {
                        store.groqTranscriptionModel = model.id
                    } label: {
                        if model.id == store.groqTranscriptionModel {
                            Label(model.displayName, systemImage: "checkmark")
                        } else {
                            Text(model.displayName)
                        }
                    }
                }
            } label: {
                choiceRow(
                    title: "Распознавание",
                    value: GroqModelInfo.displayName(for: store.groqTranscriptionModel)
                )
            }

            Picker("Озвучка", selection: $store.groqTTSMode) {
                ForEach(GroqTTSMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if store.groqTTSMode == .groq {
                Menu {
                    ForEach(speechModels) { model in
                        Button {
                            store.groqTTSModel = model.id
                        } label: {
                            if model.id == store.groqTTSModel {
                                Label(model.displayName, systemImage: "checkmark")
                            } else {
                                Text(model.displayName)
                            }
                        }
                    }
                } label: {
                    choiceRow(
                        title: "Модель озвучки",
                        value: GroqModelInfo.displayName(for: store.groqTTSModel)
                    )
                }

                Menu {
                    ForEach(voices) { voice in
                        Button {
                            store.groqTTSVoice = voice.id
                        } label: {
                            if voice.id == selectedVoice?.id {
                                Label("\(voice.title) · \(voice.language)", systemImage: "checkmark")
                            } else {
                                Text("\(voice.title) · \(voice.language)")
                            }
                        }
                    }
                } label: {
                    choiceRow(
                        title: "Голос",
                        value: selectedVoice.map { "\($0.title) · \($0.language)" } ?? "Не выбран"
                    )
                }
            }
        } header: {
            Text("Аудио")
        } footer: {
            Text(
                store.groqTTSMode == .groq
                    ? "Whisper распознаёт русскую речь. Orpheus озвучивает только английский и арабский, поэтому русские ответы автоматически читает системный голос. Для распознавания можно выбрать Speechmatics в разделе «Речь и голос»."
                    : "Whisper распознаёт речь, а ответ агента читает системный голос iOS — он хорошо звучит по-русски. Для распознавания можно выбрать Speechmatics в разделе «Речь и голос»."
            )
        }
    }

    private var warningSection: some View {
        Section {
            if let message = store.groqServerError {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = store.groqModelsError {
                Label(message, systemImage: "wifi.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(AppTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                refresh()
            } label: {
                Label("Обновить модели Groq", systemImage: "arrow.clockwise")
            }
        } header: {
            Text("Состояние")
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
                    Text(LocalizedStringKey(isTesting ? "Проверяем…" : "Проверить ключ и модели"))
                }
            }
            .disabled(isTesting)

            Button {
                playSample()
            } label: {
                Label("Прослушать пример голоса", systemImage: "speaker.wave.2.fill")
            }

            if let testStatus {
                Text(testStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Проверка")
        } footer: {
            Text("Проверка обращается к Groq напрямую с iPhone. Это не расходует токены текстовой модели.")
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Label("Удалить ключ Groq", systemImage: "trash")
            }
        }
    }

    private var infoSection: some View {
        Section {
            IntegrationDocumentationLink(title: CatalogLanguage.text("Получить API-ключ", "Get API key", "Отримати API-ключ"), destination: keysURL)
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
        errorText = nil

        Task { @MainActor in
            let success = await store.connectGroq(key: value)
            isSaving = false

            if success {
                confirmation = .init(kind: .verified)
                key = ""
                showKeyForm = false
                testStatus = "Ключ принят · моделей: \(store.groqModels.count)"
            } else {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }

    private func refresh() {
        guard !isTesting else { return }
        isTesting = true
        testStatus = nil

        Task { @MainActor in
            await store.reloadAPIProfiles()
            await store.refreshGroqModels()
            isTesting = false
            testStatus = store.groqModelsError
                ?? "Моделей Groq: \(store.groqModels.count)"
        }
    }

    private func testKey() {
        guard !isTesting else { return }
        isTesting = true
        testStatus = nil

        Task { @MainActor in
            await store.refreshGroqModels()
            isTesting = false
            if let message = store.groqModelsError {
                testStatus = message
            } else {
                let textCount = store.groqModels.filter(\.isText).count
                let audioCount = store.groqModels.filter {
                    $0.isTranscription || $0.isSpeech
                }.count
                testStatus = "Ключ работает · текст: \(textCount), аудио: \(audioCount)"
            }
        }
    }

    private func removeKey() {
        errorText = nil
        testStatus = nil

        Task { @MainActor in
            _ = await store.disconnectGroq()
        }
    }

    private func playSample() {
        samplePlayer?.stop()
        synthesizer.stopSpeaking(at: .immediate)

        if store.groqTTSMode == .groq {
            let text = "Hello! I am your voice assistant. Let's work on your project together."
            Task { @MainActor in
                do {
                    let data = try await store.groqSpeech(text: text)
                    let session = AVAudioSession.sharedInstance()
                    try? session.setCategory(.playback, mode: .spokenAudio)
                    try? session.setActive(true)
                    samplePlayer = try AVAudioPlayer(data: data)
                    samplePlayer?.prepareToPlay()
                    samplePlayer?.play()
                } catch {
                    testStatus = error.localizedDescription
                }
            }
            return
        }

        let utterance = AVSpeechUtterance(string: "Привет! Я готов говорить с вами о вашем проекте.")
        utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }
}
