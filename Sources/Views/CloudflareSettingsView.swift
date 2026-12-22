import SwiftUI
import UIKit

private struct CloudflareTestImage: Identifiable {
    let id = UUID()
    let url: URL
}

struct CloudflareSettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var token = ""
    @State private var accountID = ""
    @State private var showToken = false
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
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Изображения"))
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
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.98, green: 0.64, blue: 0.12),
                                Color(red: 0.92, green: 0.30, blue: 0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "photo.stack.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text("Cloudflare Workers AI")
                    .font(.headline)
                Text("Генерация изображений прямо в чате")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private var credentialsSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "key")
                    .foregroundStyle(.secondary)

                if showToken {
                    TextField("API-токен", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("API-токен", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Button {
                    showToken.toggle()
                } label: {
                    Image(systemName: showToken ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showToken ? "Скрыть токен" : "Показать токен")
            }

            HStack(spacing: 10) {
                Image(systemName: "person.text.rectangle")
                    .foregroundStyle(.secondary)
                TextField("Account ID", text: $accountID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
            }

            Button {
                connect()
            } label: {
                HStack {
                    if isSaving {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(LocalizedStringKey(isSaving ? "Проверяем…" : "Подключить Cloudflare"))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.93, green: 0.45, blue: 0.10))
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
            Text(LocalizedStringKey(isConnected ? "Новые данные" : "Доступ к Workers AI"))
        } footer: {
            Text("Токен хранится только в Keychain на iPhone. Account ID нужен, чтобы приложение обращалось к вашему аккаунту Cloudflare; на сервер OpenCode они не отправляются.")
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
            .buttonStyle(.bordered)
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
            Link(destination: dashboardURL) {
                Label("API-токены Cloudflare", systemImage: "key.horizontal")
            }
            Link(destination: aiURL) {
                Label("Модели Workers AI", systemImage: "sparkles")
            }
        } header: {
            Text("Документация")
        } footer: {
            Text("Попросите агента: «нарисуй…» — он добавит маркер [[image: описание]], а приложение сгенерирует картинку и покажет её в чате с кнопкой скачивания. Без прямой просьбы агент изображения не создаёт.")
        }
    }

    private func connect() {
        guard !isSaving else { return }
        isSaving = true

        Task { @MainActor in
            let ok = await store.connectCloudflare(token: token, accountID: accountID)
            isSaving = false
            if ok {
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
