import SwiftUI

struct SpeechmaticsSettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var key = ""
    @State private var showKey = false
    @State private var showKeyForm = false
    @State private var isSaving = false
    @State private var isTesting = false
    @State private var testStatus: String?
    @State private var showDeleteConfirm = false

    private let portalURL = URL(string: "https://portal.speechmatics.com/")!
    private let docsURL = URL(string: "https://docs.speechmatics.com/")!

    private var isConnected: Bool {
        store.speechmaticsKeyPresent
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
        .navigationTitle("Speechmatics")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Удалить ключ Speechmatics?", isPresented: $showDeleteConfirm) {
            Button("Удалить", role: .destructive) {
                removeKey()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Распознавание речи через Speechmatics перестанет работать, пока вы не подключите ключ снова.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.20, green: 0.60, blue: 0.94),
                                Color(red: 0.10, green: 0.36, blue: 0.74)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "waveform")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text("Speechmatics")
                    .font(.headline)
                Text("Точное распознавание речи для голосового диалога")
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
                    Text(LocalizedStringKey(isSaving ? "Проверяем…" : "Подключить Speechmatics"))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.16, green: 0.52, blue: 0.86))
            .disabled(isSaving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if isConnected {
                Button("Отмена") {
                    key = ""
                    showKeyForm = false
                }
                .foregroundStyle(.secondary)
            }

            if let message = store.speechmaticsError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(LocalizedStringKey(isConnected ? "Новый ключ" : "API-ключ Speechmatics"))
        } footer: {
            Text("Ключ проверяется напрямую в Speechmatics и хранится только в Keychain на iPhone. На сервер OpenCode и в репозиторий он не отправляется.")
        }
    }

    private var statusSection: some View {
        Section {
            LabeledContent("Ключ") {
                Label("Подключён", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(AppTheme.success)
            }

            LabeledContent("Регион") {
                Text(store.speechmaticsRegion.title)
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Распознавание") {
                Text(summary)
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
            Text("Регион выбирается по тому, где находится ваш аккаунт Speechmatics. Если ключ не проходит проверку, смените регион.")
        }
    }

    private var summary: String {
        if store.speechmaticsLanguage.isMultilingual {
            return "Авто · Melia 1"
        }
        return "\(store.speechmaticsLanguage.title) · \(store.speechmaticsModel.title)"
    }

    private var dialogSection: some View {
        Section {
            if store.speechProvider == .speechmatics {
                Label("Используется в голосовом диалоге", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.success)
            } else {
                Button {
                    store.speechProvider = .speechmatics
                    AppHaptics.light()
                } label: {
                    Label("Использовать в диалоге", systemImage: "waveform")
                }
            }
        } header: {
            Text("Голосовой диалог")
        } footer: {
            Text("Speechmatics расшифровывает вашу речь. Отвечает текстовая модель текущего чата — она не меняется. Groq и Deepgram, если подключены, остаются готовыми к переключению.")
        }
    }

    private var ttsSection: some View {
        Section {
            Picker("Озвучка", selection: $store.speechmaticsTTSMode) {
                ForEach(SpeechmaticsTTSMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if store.speechmaticsTTSMode == .speechmatics {
                Menu {
                    ForEach(SpeechmaticsVoice.allCases) { voice in
                        Button {
                            store.speechmaticsVoice = voice
                        } label: {
                            if voice == store.speechmaticsVoice {
                                Label("\(voice.title) · \(voice.subtitle)", systemImage: "checkmark")
                            } else {
                                Text("\(voice.title) · \(voice.subtitle)")
                            }
                        }
                    }
                } label: {
                    choiceRow(
                        title: "Голос",
                        value: "\(store.speechmaticsVoice.title) · \(store.speechmaticsVoice.subtitle)"
                    )
                }
            }
        } header: {
            Text("Озвучка")
        } footer: {
            Text(
                store.speechmaticsTTSMode == .speechmatics
                    ? "Speechmatics озвучивает только английские ответы — голоса пока английские. Русский текст читает системный голос iOS, поэтому ответы всегда звучат. Распознавание при этом работает и по-русски."
                    : "Ответ агента читает системный голос iOS — он хорошо звучит по-русски. Speechmatics по-прежнему расшифровывает речь."
            )
        }
    }

    private var recognitionSection: some View {
        Section {
            Menu {
                ForEach(SpeechmaticsLanguage.allCases) { language in
                    Button {
                        store.speechmaticsLanguage = language
                    } label: {
                        if language == store.speechmaticsLanguage {
                            Label(language.title, systemImage: "checkmark")
                        } else {
                            Text(language.title)
                        }
                    }
                }
            } label: {
                choiceRow(title: "Язык", value: store.speechmaticsLanguage.title)
            }

            if !store.speechmaticsLanguage.isMultilingual {
                Menu {
                    ForEach(SpeechmaticsModel.allCases) { model in
                        Button {
                            store.speechmaticsModel = model
                        } label: {
                            if model == store.speechmaticsModel {
                                Label("\(model.title) · \(model.subtitle)", systemImage: "checkmark")
                            } else {
                                Text("\(model.title) · \(model.subtitle)")
                            }
                        }
                    }
                } label: {
                    choiceRow(
                        title: "Модель",
                        value: "\(store.speechmaticsModel.title) · \(store.speechmaticsModel.subtitle)"
                    )
                }
            } else {
                LabeledContent("Модель") {
                    Text("Melia 1")
                        .foregroundStyle(.secondary)
                }
            }

            Menu {
                ForEach(SpeechmaticsRegion.allCases) { region in
                    Button {
                        store.speechmaticsRegion = region
                    } label: {
                        if region == store.speechmaticsRegion {
                            Label(region.title, systemImage: "checkmark")
                        } else {
                            Text(region.title)
                        }
                    }
                }
            } label: {
                choiceRow(title: "Регион", value: store.speechmaticsRegion.title)
            }
        } header: {
            Text("Распознавание")
        } footer: {
            Text(
                store.speechmaticsLanguage.isMultilingual
                    ? "Melia 1 сам определяет язык и переключается между русским, английским и другими языками. Пакетное распознавание занимает на пару секунд дольше Whisper."
                    : "Enhanced точнее, Standard быстрее. Аудио уходит на выбранный регион Speechmatics пакетным заданием; ответ обычно готов за 1–3 секунды."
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

            if let testStatus {
                Text(testStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Проверка")
        } footer: {
            Text("Проверка запрашивает список заданий Speechmatics и не тратит минуты распознавания.")
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Label("Удалить ключ Speechmatics", systemImage: "trash")
            }
        }
    }

    private var infoSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Ключ остаётся на iPhone", systemImage: "lock.shield")
                    .font(.footnote.weight(.semibold))

                Text("Запись отправляется с iPhone напрямую в Speechmatics и не проходит через ваш сервер OpenCode. При удалении ключа приложение стирает его из Keychain.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

            Link(destination: portalURL) {
                Label("Получить ключ в личном кабинете", systemImage: "arrow.up.right.square")
            }

            Link(destination: docsURL) {
                Label("Документация Speechmatics", systemImage: "book")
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
            let success = await store.connectSpeechmatics(key: value)
            isSaving = false

            if success {
                key = ""
                showKeyForm = false
                testStatus = "Ключ принят · \(store.speechmaticsLanguageTitle)"
            }
        }
    }

    private func testKey() {
        guard !isTesting else { return }
        isTesting = true
        testStatus = nil

        Task { @MainActor in
            let success = await store.verifySpeechmaticsKey()
            isTesting = false
            testStatus = success
                ? "Ключ работает · \(store.speechmaticsRegion.title)"
                : store.speechmaticsError
        }
    }

    private func removeKey() {
        testStatus = nil
        store.disconnectSpeechmatics()
    }
}
