import SwiftUI

struct JuiceSettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var confirmation: IntegrationConfirmation?
    @State private var token = ""
    @State private var showForm = false
    @State private var isSaving = false
    @State private var isVerifying = false
    @State private var showDeleteConfirm = false

    private let docsURL = URL(string: "https://tryjuice.ai/platform/docs")!
    private let siteURL = URL(string: "https://tryjuice.ai")!

    private var isConnected: Bool {
        store.juiceConnected
    }

    var body: some View {
        List {
            Section {
                header
            }

            if !isConnected || showForm {
                credentialsSection
            }

            if isConnected {
                statusSection
                deleteSection
            }

            infoSection
        }
        .integrationSurface()
        .navigationTitle(Text("Дизайн"))
        .navigationBarTitleDisplayMode(.inline)
        .alert("Отключить tryjuice.ai?", isPresented: $showDeleteConfirm) {
            Button("Отключить", role: .destructive) {
                store.disconnectJuice()
                token = ""
                showForm = false
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Агент больше не будет получать маркер [[juice: …]], а новые дизайны не запустятся. Готовые дизайны останутся в чате.")
        }
    }

    private var header: some View {
        IntegrationDetailHeader(title: "Juice", detail: CatalogLanguage.text("Дизайн экранов и страниц", "Screen and page design", "Дизайн екранів та сторінок"),
                                symbol: "paintpalette.fill", metadata: .service("juice"), confirmation: isConnected && store.juiceIntegrationEnabled ? confirmation : nil)
    }

    private var credentialsSection: some View {
        Section {
            IntegrationCredentialStatus(configured: isConnected)
            IntegrationCredentialField(text: $token, saved: isConnected)
            if let saved = SharedIntegrationCredentials.key("juice"), !isConnected {
                Button { token = saved } label: { Label(CatalogLanguage.text("Использовать ключ из Keychain", "Use key from Keychain", "Використати ключ із Keychain"), systemImage: "key.icloud") }
            }

            Button {
                connect()
            } label: {
                IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.connect(saved: isConnected, token: false), busy: isSaving)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
            .disabled(
                isSaving || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )

            if isConnected {
                Button("Отмена") {
                    token = ""
                    showForm = false
                }
                .foregroundStyle(.secondary)
            }

            if let message = store.juiceError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
        } footer: {
            IntegrationCredentialHint(storage: .device, note: CatalogLanguage.text("Запросы дизайна отправляются напрямую tryjuice.ai.", "Design requests go directly to tryjuice.ai.", "Запити дизайну надсилаються напряму tryjuice.ai."))
        }
    }

    private var statusSection: some View {
        Section {
            LabeledContent("Ключ") {
                Label("Подключён", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(AppTheme.success)
            }

            if !store.juiceAccountName.isEmpty {
                LabeledContent("Аккаунт") {
                    Text(store.juiceAccountName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if !store.juiceKeyPrefix.isEmpty {
                LabeledContent("Префикс") {
                    Text(store.juiceKeyPrefix)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            if store.juiceMaxActiveJobs > 0 {
                LabeledContent("Одновременно") {
                    Text("до \(store.juiceMaxActiveJobs) дизайнов")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                verify()
            } label: {
                HStack {
                    if isVerifying {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Label("Проверить ключ", systemImage: "checkmark.shield")
                }
            }
            .disabled(isVerifying)

            if !showForm {
                Button {
                    showForm = true
                    token = ""
                } label: {
                    Label("Заменить ключ", systemImage: "arrow.triangle.2.circlepath")
                }
            }
        } header: {
            Text("Подключение")
        } footer: {
            Text("Один дизайн обычно занимает 1–3 минуты. Карточка в чате показывает статус и переживает закрытие чата.")
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Отключить tryjuice.ai", role: .destructive) {
                showDeleteConfirm = true
            }
        }
    }

    private var infoSection: some View {
        Section {
            IntegrationDocumentationLink(title: "tryjuice.ai", destination: siteURL)
            IntegrationDocumentationLink(title: CatalogLanguage.text("Документация API", "API documentation", "Документація API"), destination: docsURL)
        } header: {
            Text("Документация")
        } footer: {
            Text("Попросите агента: «сделай дизайн экрана…» — он добавит маркер [[juice: описание]], приложение создаст дизайн на tryjuice.ai и покажет карточку с превью и ссылкой. Без прямой просьбы агент дизайн не запускает.")
        }
    }

    private func connect() {
        guard !isSaving else { return }
        confirmation = nil
        isSaving = true

        Task { @MainActor in
            let ok = await store.connectJuice(key: token)
            isSaving = false
            if ok {
                confirmation = .init(kind: .verified)
                token = ""
                showForm = false
            }
        }
    }

    private func verify() {
        guard !isVerifying else { return }
        isVerifying = true

        Task { @MainActor in
            await store.verifyJuice()
            isVerifying = false
        }
    }
}
