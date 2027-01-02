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
            Text(verbatim: CatalogLanguage.text("Озвучивание через Speechmatics перестанет работать, пока вы не подключите ключ снова.",
                "Speechmatics synthesis stops until you reconnect a key.", "Озвучення через Speechmatics перестане працювати, доки ви знову не підключите ключ."))
        }
    }

    private var header: some View {
        IntegrationDetailHeader(title: "Speechmatics", detail: CatalogLanguage.text("Синтез речи", "Speech synthesis", "Синтез мовлення"),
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

            persistentChoiceMenu(scope: store.menuReceiptScope + "|speechmaticsRegion",
                currentScope: { store.menuReceiptScope + "|speechmaticsRegion" }, title: L10n.text("Регион"),
                options: SpeechmaticsRegion.allCases, optionTitle: { region in region.title },
                isSelected: { region in region == store.speechmaticsRegion }, select: { region in store.speechmaticsRegion = region }) {
                choiceRow(title: "Регион", value: store.speechmaticsRegion.title)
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

    private var dialogSection: some View {
        Section {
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
            Text(verbatim: CatalogLanguage.text("Speechmatics озвучивает ответы агента. Расшифровка голосовых клиента всегда работает локально через TinyASR.", "Speechmatics speaks agent responses. Client voice transcription always runs locally through TinyASR.", "Speechmatics озвучує відповіді агента. Розшифрування голосових клієнта завжди працює локально через TinyASR."))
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
                persistentChoiceMenu(scope: store.menuReceiptScope + "|speechmaticsVoice",
                    currentScope: { store.menuReceiptScope + "|speechmaticsVoice" }, title: L10n.text("Голос"),
                    options: SpeechmaticsVoice.allCases, optionTitle: { voice in voice.title + " · " + voice.subtitle },
                    isSelected: { voice in voice == store.speechmaticsVoice }, select: { voice in store.speechmaticsVoice = voice }) {
                    choiceRow(
                        title: "Голос",
                        value: "\(store.speechmaticsVoice.title) · \(store.speechmaticsVoice.subtitle)"
                    )
                }
            }
        } header: {
            Text("Озвучка")
        } footer: {
            Text(verbatim: store.speechmaticsTTSMode == .speechmatics
                    ? CatalogLanguage.text("Speechmatics озвучивает только английские ответы. Русский и украинский текст читает системный голос iOS.",
                        "Speechmatics speaks English only. Russian and Ukrainian text uses the iOS system voice.",
                        "Speechmatics озвучує лише англійські відповіді. Російський та український текст читає системний голос iOS.")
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

            if let testStatus {
                Text(testStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Проверка")
        } footer: {
            Text(verbatim: CatalogLanguage.text("Проверка ключа запрашивает список заданий Speechmatics без передачи аудио.",
                "Key verification reads the Speechmatics job list without sending audio.",
                "Перевірка ключа запитує список завдань Speechmatics без надсилання аудіо."))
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
                testStatus = "Ключ принят · \(store.speechmaticsRegion.title)"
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
