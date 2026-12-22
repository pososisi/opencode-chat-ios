import SwiftUI

struct JuiceSettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var token = ""
    @State private var showToken = false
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
        .listStyle(.insetGrouped)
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
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.36, green: 0.30, blue: 0.92),
                                Color(red: 0.86, green: 0.32, blue: 0.62)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "paintpalette.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text("tryjuice.ai")
                    .font(.headline)
                Text("Juice-1 создаёт дизайн экранов и страниц")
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
                    TextField("API-ключ", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("API-ключ", text: $token)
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
                .accessibilityLabel(showToken ? "Скрыть ключ" : "Показать ключ")
            }

            Button {
                connect()
            } label: {
                HStack {
                    if isSaving {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(LocalizedStringKey(isSaving ? "Проверяем…" : "Подключить tryjuice.ai"))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.50, green: 0.32, blue: 0.86))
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
            Text(LocalizedStringKey(isConnected ? "Новый ключ" : "API-ключ"))
        } footer: {
            Text("Ключ ms_live_… хранится только в Keychain на iPhone. На сервер OpenCode он не отправляется: запросы к tryjuice.ai делает приложение.")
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
            Link(destination: siteURL) {
                Label("tryjuice.ai", systemImage: "safari")
            }
            Link(destination: docsURL) {
                Label("Документация Juice API", systemImage: "book")
            }
        } header: {
            Text("Документация")
        } footer: {
            Text("Попросите агента: «сделай дизайн экрана…» — он добавит маркер [[juice: описание]], приложение создаст дизайн на tryjuice.ai и покажет карточку с превью и ссылкой. Без прямой просьбы агент дизайн не запускает.")
        }
    }

    private func connect() {
        guard !isSaving else { return }
        isSaving = true

        Task { @MainActor in
            let ok = await store.connectJuice(key: token)
            isSaving = false
            if ok {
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
