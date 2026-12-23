import SwiftUI

struct CodemagicSettingsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared

    @State private var tokenField = ""
    @State private var showToken = false

    private let docsURL = URL(string: "https://codemagic.io/api/v3/schema")!
    private let appsURL = URL(string: "https://codemagic.io/apps")!


    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: "Codemagic", detail: CatalogLanguage.text("Сборка и артефакты", "Builds and artifacts", "Збірки та артефакти"), symbol: "hammer.fill", tags: ["api.codemagic.io", "API"])
            }
            if codemagic.isConnected {
                Section {
                    Toggle(CatalogLanguage.text("Использовать интеграцию", "Use integration", "Використовувати інтеграцію"), isOn: $codemagic.integrationEnabled)
                        .tint(AppTheme.accent)
                    NavigationLink { ServiceBuildLauncher(useActions: false) } label: {
                        Label(CatalogLanguage.text("Запустить сборку", "Run a build", "Запустити збірку"), systemImage: "hammer.fill")
                    }
                    .disabled(!codemagic.integrationEnabled)
                }
            }
            if !github.isConfigured {
                githubRequiredSection
            }

            tokenSection

            if codemagic.isConnected {
                accountSection
            }

            if !codemagic.connections.isEmpty {
                connectedProjectsSection
            }

            howItWorksSection
        }
        .integrationSurface()
        .navigationTitle("Codemagic")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var githubRequiredSection: some View {
        Section {
            NavigationLink {
                GitHubSettingsView()
            } label: {
                Label("Подключить GitHub для привязки проектов", systemImage: "arrow.triangle.branch")
            }
        } footer: {
            Text("Для запуска по ID приложения достаточно токена Codemagic. GitHub нужен для привязки проекта к репозиторию из чата.")
        }
    }

    private var tokenSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "key")
                    .foregroundStyle(.secondary)
                if showToken {
                    TextField(codemagic.isConnected ? "Вставьте новый токен, чтобы заменить" : "Codemagic API token", text: $tokenField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField(codemagic.isConnected ? "Токен сохранён" : "Codemagic API token", text: $tokenField)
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


            Button {
                Task { @MainActor in
                    if await codemagic.connect(token: tokenField) {
                        tokenField = ""
                        await syncInstructions()
                    }
                }
            } label: {
                HStack {
                    if codemagic.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(codemagic.isBusy ? "Проверяем…" : (codemagic.isConnected ? "Обновить токен" : "Подключить Codemagic"))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
            .disabled(
                codemagic.isBusy
                    || tokenField.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )

            if let error = codemagic.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
            }
        } header: {
            Text("API token")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Создайте токен в Codemagic → Account settings → API token. В разделе «Сборка приложений» выберите приложение, ветку и workflow.")
                Link("Документация Codemagic API v3", destination: docsURL)
            }
            .font(.caption2)
        }
    }

    private var accountSection: some View {
        Section {
            LabeledContent("Codemagic") {
                Text("Подключён")
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Проектов подключено") {
                Text("\(codemagic.connections.count)")
                    .foregroundStyle(.secondary)
            }

            Button(role: .destructive) {
                codemagic.disconnect()
                Task { await syncInstructions() }
            } label: {
                Label("Отключить Codemagic", systemImage: "xmark.circle")
            }
        } header: {
            Text("Подключение")
        }
    }

    private var connectedProjectsSection: some View {
        Section {
            ForEach(codemagic.connections.values.sorted { $0.projectKey < $1.projectKey }) { connection in
                VStack(alignment: .leading, spacing: 3) {
                    Text(connection.appName.isEmpty ? connection.appID : connection.appName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)

                    Text(connection.repo)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(connection.workflows.map(\.id).joined(separator: ", "))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Подключённые проекты")
        } footer: {
            Text("Проект подключается из чата, когда агент предлагает сборки. При смене репозитория GitHub подключение сбрасывается.")
        }
    }

    private var howItWorksSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("Сборка в облаке", systemImage: "cloud")
                Text("Codemagic компилирует приложение у себя на машине. Opened chat отправляет запросы к Codemagic с вашего устройства.")
                Label("Ключ остаётся у вас", systemImage: "lock.shield")
                Text("API-токен хранится в Keychain на устройстве. Агент не получает ваш ключ и не может запускать сборки от вашего имени.")
                Label("Workflow из репозитория", systemImage: "doc.text")
                Text("Список workflow берётся из codemagic.yaml (или codemagic.yml) в ветке GitHub по умолчанию.")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.vertical, 2)

            Link(destination: appsURL) {
                Label("Открыть приложения Codemagic", systemImage: "arrow.up.right.square")
            }
        } header: {
            Text("Как это работает")
        }
    }

    private func syncInstructions() async {
        for project in store.projects {
            await store.syncProjectInstructions(project: project)
        }
    }
}
