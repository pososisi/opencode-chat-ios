import AVFoundation
import SwiftUI

struct DeepgramSettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var key = ""
    @State private var showKey = false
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
        .listStyle(.insetGrouped)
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
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.18, green: 0.82, blue: 0.60),
                                Color(red: 0.04, green: 0.48, blue: 0.42)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text("Deepgram")
                    .font(.headline)
                Text("Русское распознавание и озвучка: Nova-3 и Flux TTS")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private var keySection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "key")
                    .foregroundStyle(.secondary)

                if showKey {
                    TextField("API-ключ", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("API-ключ", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Button {
                    showKey.toggle()
                } label: {
                    Image(systemName: showKey ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showKey ? "Скрыть ключ" : "Показать ключ")
            }

            Button {
                connect()
            } label: {
                HStack {
                    if isSaving {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(LocalizedStringKey(isSaving ? "Проверяем…" : "Подключить Deepgram"))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.10, green: 0.62, blue: 0.46))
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
            Text(LocalizedStringKey(isConnected ? "Новый ключ" : "API-ключ Deepgram"))
        } footer: {
            Text("Ключ проверяется напрямую в Deepgram и хранится только в Keychain на iPhone. На сервер OpenCode и в репозиторий он не отправляется.")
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
            if store.speechProvider == .deepgram {
                Label("Используется в голосовом диалоге", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.success)
            } else {
                Button {
                    store.speechProvider = .deepgram
                    AppHaptics.light()
                } label: {
                    Label("Использовать в диалоге", systemImage: "waveform")
                }
            }
        } header: {
            Text("Голосовой диалог")
        } footer: {
            Text("Deepgram расшифровывает вашу речь и озвучивает ответы — в том числе по-русски. Текстовая модель текущего чата не меняется.")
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
            VStack(alignment: .leading, spacing: 8) {
                Label("Ключ остаётся на iPhone", systemImage: "lock.shield")
                    .font(.footnote.weight(.semibold))

                Text("Запись и текст ответа отправляются с iPhone напрямую в Deepgram и не проходят через ваш сервер OpenCode. При удалении ключа приложение стирает его из Keychain.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

            Link(destination: consoleURL) {
                Label("Получить ключ в консоли Deepgram", systemImage: "arrow.up.right.square")
            }

            Link(destination: docsURL) {
                Label("Документация Deepgram", systemImage: "book")
            }
        } header: {
            Text("Как это работает")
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

        isSaving = true
        testStatus = nil

        Task { @MainActor in
            let success = await store.connectDeepgram(key: value)
            isSaving = false

            if success {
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
