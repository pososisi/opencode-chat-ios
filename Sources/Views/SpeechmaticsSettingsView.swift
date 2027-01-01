import SwiftUI

struct SpeechmaticsSettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var confirmation: IntegrationConfirmation?
    @State private var key = ""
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
        .integrationSurface()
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
        IntegrationDetailHeader(title: "Speechmatics", detail: CatalogLanguage.text("Распознавание и синтез речи", "Transcription and speech synthesis", "Розпізнавання та синтез мовлення"),
                                symbol: "waveform", metadata: .service("speechmatics"), confirmation: store.speechmaticsKeyPresent ? confirmation : nil)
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

            if let message = store.speechmaticsError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
        } footer: {
            IntegrationCredentialHint(storage: .device, note: CatalogLanguage.text("Аудиозапросы идут напрямую Speechmatics, не на OpenCode.", "Audio requests go directly to Speechmatics, not OpenCode.", "Аудіозапити йдуть напряму Speechmatics, не на OpenCode."))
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
            ClientVoiceServiceChoice(provider: .speechmatics)
            if store.speechProvider == .speechmatics && store.voiceTTSEnabled {
                Label(CatalogLanguage.text("Используется для озвучивания", "Used for response speech", "Використовується для озвучування"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.success)
            } else {
                Button {
                    store.selectAgentVoice(.speechmatics)
                    AppHaptics.light()
                } label: {
                    Label(CatalogLanguage.text("Использовать для озвучивания", "Use for response speech", "Використовувати для озвучування"), systemImage: "waveform")
                }
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Озвучивание ответов", "Response speech", "Озвучування відповідей"))
        } footer: {
            Text(verbatim: CatalogLanguage.text("Speechmatics может озвучивать ответы агента. Для голосовых клиента TinyASR или выбранный сервис настраиваются отдельно.", "Speechmatics can speak agent responses. TinyASR or the selected client transcription service is configured separately.", "Speechmatics може озвучувати відповіді агента. TinyASR або вибраний сервіс розшифровки клієнта налаштовується окремо."))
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
            IntegrationDocumentationLink(title: CatalogLanguage.text("Получить API-ключ", "Get API key", "Отримати API-ключ"), destination: portalURL)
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
            let success = await store.connectSpeechmatics(key: value)
            isSaving = false

            if success {
                confirmation = .init(kind: .verified)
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
