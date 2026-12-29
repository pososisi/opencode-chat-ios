import SwiftUI
import UIKit

private struct CloudflareTestImage: Identifiable {
    let id = UUID()
    let url: URL
}

struct CloudflareSettingsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore

    @State private var confirmation: IntegrationConfirmation?
    @State private var token = ""
    @State private var accountID = ""
    @State private var showForm = false
    @State private var isSaving = false
    @State private var isTesting = false
    @State private var testPrompt = "Тёплый закат над морем, акварель, мягкий свет"
    @State private var testImage: UIImage?
    @State private var testShare: CloudflareTestImage?
    @State private var testError: String?
    @State private var showDeleteConfirm = false

    private let dashboardURL = URL(string: "https://dash.cloudflare.com/profile/api-tokens")!
    private let aiURL = URL(string: "https://developers.cloudflare.com/workers-ai/models/")!

    private var isConnected: Bool {
        store.cloudflareConnected
    }

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                header
            }

            if !isConnected || showForm {
                credentialsSection
            }

            if isConnected {
                statusSection
                modelSection
                testSection
                deleteSection
            }

            infoSection
        }
        .integrationSurface()
        .navigationTitle("Cloudflare")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Отключить Cloudflare?", isPresented: $showDeleteConfirm) {
            Button("Отключить", role: .destructive) {
                store.disconnectCloudflare()
                token = ""
                accountID = ""
                showForm = false
                testImage = nil
                testError = nil
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Генерация изображений перестанет работать, пока вы не подключите токен снова. Агент больше не будет получать маркер [[image: …]].")
        }
        .sheet(item: $testShare) { item in
            ActivityView(items: [item.url])
        }
    }

    private var header: some View {
        IntegrationDetailHeader(title: "Cloudflare", detail: CatalogLanguage.text("Генерация изображений прямо в чате", "Generate images directly in chat", "Генерація зображень безпосередньо в чаті"),
                                symbol: "cloud", metadata: .service("cloudflare"), confirmation: isConnected && store.cloudflareIntegrationEnabled ? confirmation : nil)
    }

    private var credentialsSection: some View {
        Section {
            IntegrationCredentialStatus(configured: isConnected)
            IntegrationCredentialField(text: $token, token: true, saved: isConnected)
            if let saved = SharedIntegrationCredentials.key("cloudflare"), !isConnected {
                Button { token = saved; accountID = SharedIntegrationCredentials.account("cloudflare") ?? accountID } label: { Label(CatalogLanguage.text("Использовать ключ из Keychain", "Use key from Keychain", "Використати ключ із Keychain"), systemImage: "key.icloud") }
            }

            IntegrationCredentialTextField(title: "Account ID", symbol: "person.text.rectangle", text: $accountID)

            Button {
                connect()
            } label: {
                IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.connect(saved: isConnected, token: true), busy: isSaving)
            }
            .nativeStretchActionButton()
            .tint(AppTheme.accent)
            .disabled(
                isSaving
                    || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || accountID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )

            if isConnected {
                Button("Отмена") {
                    token = ""
                    accountID = ""
                    showForm = false
                }
                .foregroundStyle(.secondary)
            }

            if let message = store.cloudflareError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
        } footer: {
            IntegrationCredentialHint(storage: .device, note: CatalogLanguage.text("Account ID определяет аккаунт Workers AI. Запросы отправляются напрямую Cloudflare.", "Account ID selects your Workers AI account. Requests go directly to Cloudflare.", "Account ID визначає обліковий запис Workers AI. Запити надсилаються напряму Cloudflare."))
        }
    }

    private var statusSection: some View {
        Section {
            LabeledContent("Токен") {
                Label("Подключён", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(AppTheme.success)
            }

            LabeledContent("Account ID") {
                Text(store.cloudflareAccountID)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            if !showForm {
                Button {
                    showForm = true
                    token = ""
                    accountID = store.cloudflareAccountID
                } label: {
                    Label("Заменить токен", systemImage: "arrow.triangle.2.circlepath")
                }
            }
        } header: {
            Text("Подключение")
        } footer: {
            Text("Запросы идут с iPhone напрямую на api.cloudflare.com. Токену достаточно права Workers AI: Read или Edit для выбранного аккаунта.")
        }
    }

    private var modelSection: some View {
        Section {
            ForEach(CloudflareImageModel.allCases) { model in
                Button {
                    store.cloudflareModel = model
                    AppHaptics.light()
                    Task { await store.syncCloudflareInstructions() }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: store.cloudflareModel == model
                            ? "largecircle.fill.circle"
                            : "circle")
                            .foregroundStyle(
                                store.cloudflareModel == model ? AppTheme.accent : .secondary
                            )
                            .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            Text(model.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Модель")
        } footer: {
            Text("Модель можно менять в любой момент. Уже сгенерированные изображения остаются в чате.")
        }
    }

    private var testSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "text.cursor")
                    .foregroundStyle(.secondary)
                TextField("Что нарисовать", text: $testPrompt, axis: .vertical)
                    .lineLimit(1...3)
            }

            Button {
                test()
            } label: {
                HStack {
                    if isTesting {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(LocalizedStringKey(isTesting ? "Рисуем…" : "Попробовать"))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .nativeStretchActionButton(prominent: false)
            .tint(AppTheme.accent)
            .disabled(
                isTesting
                    || testPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )

            if let testError {
                Text(testError)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let testImage {
                VStack(alignment: .leading, spacing: 8) {
                    Image(uiImage: testImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        shareTestImage()
                    } label: {
                        Label("Скачать", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(AppTheme.accent)
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Проверка")
        } footer: {
            Text("Пробный запрос использует выбранную модель. Готовое изображение можно сохранить через системное меню.")
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Отключить Cloudflare", role: .destructive) {
                showDeleteConfirm = true
            }
        }
    }

    private var infoSection: some View {
        Section {
            IntegrationDocumentationLink(title: CatalogLanguage.text("Получить API-токен", "Get API token", "Отримати API-токен"), destination: dashboardURL)
            IntegrationDocumentationLink(title: CatalogLanguage.text("Модели Workers AI", "Workers AI models", "Моделі Workers AI"), destination: aiURL)
        } header: {
            Text("Документация")
        } footer: {
            Text("Попросите агента: «нарисуй…» — он добавит маркер [[image: описание]], а приложение сгенерирует картинку и покажет её в чате с кнопкой скачивания. Без прямой просьбы агент изображения не создаёт.")
        }
    }

    private func connect() {
        guard !isSaving else { return }
        confirmation = nil
        isSaving = true

        Task { @MainActor in
            let ok = await store.connectCloudflare(token: token, accountID: accountID)
            isSaving = false
            if ok {
                confirmation = .init(kind: .verified)
                token = ""
                accountID = store.cloudflareAccountID
                showForm = false
            }
        }
    }

    private func test() {
        guard !isTesting else { return }
        let prompt = testPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        isTesting = true
        testError = nil
        testImage = nil

        Task { @MainActor in
            do {
                let result = try await store.generateCloudflareImage(prompt: prompt)
                if let image = UIImage(data: result.data) {
                    testImage = image
                } else {
                    testError = "Не удалось открыть сгенерированное изображение."
                }
            } catch {
                testError = error.localizedDescription
            }
            isTesting = false
        }
    }

    private func shareTestImage() {
        guard let testImage,
              let data = testImage.jpegData(compressionQuality: 0.95) else {
            return
        }

        do {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("Изображение Cloudflare-\(UUID().uuidString).jpg")
            try data.write(to: url, options: .atomic)
            testShare = CloudflareTestImage(url: url)
        } catch {
            testError = "Не удалось подготовить изображение для скачивания."
        }
    }
}
