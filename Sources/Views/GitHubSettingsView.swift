import SwiftUI

struct GitHubSettingsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared

    @State private var tokenField = ""
    @State private var labelField = ""
    @State private var showToken = false

    private let classicURL = URL(string: "https://github.com/settings/tokens")!
    private let fineGrainedURL = URL(string: "https://github.com/settings/tokens?type=beta")!

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: "GitHub", detail: CatalogLanguage.text("Сборка и артефакты", "Builds and artifacts", "Збірки та артефакти"), symbol: "arrow.triangle.branch", tags: ["api.github.com", "API"])
            }
            if github.isConnected {
                Section {
                    Toggle(CatalogLanguage.text("Использовать интеграцию", "Use integration", "Використовувати інтеграцію"), isOn: $github.integrationEnabled)
                        .tint(AppTheme.accent)
                    NavigationLink { ServiceBuildLauncher(useActions: true) } label: {
                        Label(CatalogLanguage.text("Запустить сборку", "Run a build", "Запустити збірку"), systemImage: "hammer.fill")
                    }
                    .disabled(!github.integrationEnabled)
                }
            }
            if github.isConnected {
                accountSection
            } else {
                connectSection
            }

            if github.isConnected {
                projectsSection
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Как это работает", systemImage: "lock.shield")
                        .font(.footnote.weight(.semibold))
                    Text("Токен хранится в Keychain на устройстве. Приложение отправляет его только на api.github.com, чтобы показать файлы, изменения и историю репозитория. Агенту токен не передаётся.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Пуш делает не приложение, а git на сервере OpenCode. Чтобы агент мог пушить, настройте там git-доступ: SSH-ключ или credential helper с отдельным GitHub-аккаунтом. Этот токен нужен только для чтения в интерфейсе.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .integrationSurface()
        .navigationTitle("GitHub")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if github.isConnected && github.repos.isEmpty {
                await github.refreshRepos()
            }
        }
    }

    private var connectSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .foregroundStyle(.secondary)
                TextField("Название токена, например Agent", text: $labelField)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            HStack(spacing: 10) {
                Image(systemName: "key")
                    .foregroundStyle(.secondary)
                if showToken {
                    TextField("github_pat_… или ghp_…", text: $tokenField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("github_pat_… или ghp_…", text: $tokenField)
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

            tokenWarning

            Button {
                Task { @MainActor in
                    let ok = await github.connect(token: tokenField, label: labelField)
                    if ok {
                        tokenField = ""
                        labelField = ""
                    }
                }
            } label: {
                HStack {
                    if github.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(LocalizedStringKey(github.isBusy ? "Проверяем…" : "Подключить GitHub"))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
            .disabled(github.isBusy || tokenField.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if let error = github.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
            }
        } header: {
            Text("Personal access token")
        } footer: {
            Text("Для fine-grained token включите доступ к нужным репозиториям: Contents — read, Pull requests — read, Metadata — read.")
        }
    }

    private var tokenWarning: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("!! ТОЛЬКО ДЛЯ ОПЫТНЫХ ПОЛЬЗОВАТЕЛЕЙ !!")
                .font(.caption2.weight(.bold))
                .foregroundStyle(AppTheme.warning)

            Text("Тут вы можете создать ключ GitHub:")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Link(destination: classicURL) {
                Text("• Personal access tokens (classic) — не рекомендуем")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.accent)
            }

            Link(destination: fineGrainedURL) {
                Text("• Fine-grained tokens — рекомендуем")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.accent)
            }

            Text("Также рекомендуем создать отдельный аккаунт для агента.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var accountSection: some View {
        Section {
            LabeledContent("Аккаунт") {
                Text(github.login ?? "GitHub")
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Токен") {
                Text(github.tokenLabel)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task { await github.refreshRepos() }
            } label: {
                HStack {
                    Label("Обновить репозитории", systemImage: "arrow.clockwise")
                    Spacer()
                    if github.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(github.isBusy)

            Button(role: .destructive) {
                github.disconnect()
            } label: {
                Label("Отключить GitHub", systemImage: "xmark.circle")
            }
        } header: {
            Text("Подключение")
        }
    }

    private var projectsSection: some View {
        Section {
            if store.projects.isEmpty {
                Text("Проекты OpenCode ещё не загружены.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.projects) { project in
                    projectBindingRow(project)
                }
            }
        } header: {
            Text("Репозитории проектов")
        } footer: {
            Text("Привяжите репозиторий к проекту OpenCode — в чате появится вкладка git с файлами, числом изменений и историей.")
        }
    }

    private func projectBindingRow(_ project: Project) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(project.displayName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(project.canonical)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Menu {
                Button {
                    bind(project, repo: nil)
                } label: {
                    Label("Не подключён", systemImage: "minus.circle")
                }

                if github.repos.isEmpty {
                    Text("Репозитории не загружены")
                } else {
                    Divider()
                    ForEach(github.repos) { repo in
                        Button {
                            bind(project, repo: repo.fullName)
                        } label: {
                            if github.repo(for: project) == repo.fullName {
                                Label(repo.fullName, systemImage: "checkmark")
                            } else {
                                Text(repo.fullName)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(github.repo(for: project) ?? "Выбрать")
                        .lineLimit(1)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(github.repo(for: project) == nil ? Color.secondary : AppTheme.accent)
            }
        }
        .padding(.vertical, 2)
    }

    private func bind(_ project: Project, repo: String?) {
        github.bind(project: project, repo: repo)
        Task { await store.syncProjectInstructions(project: project) }
    }
}
