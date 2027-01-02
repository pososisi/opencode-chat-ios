import SwiftUI

struct GitHubSettingsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared

    @State private var confirmation: IntegrationConfirmation?
    @State private var tokenField = ""
    @State private var labelField = ""
    @State private var showOAuth = false
    @State private var showManual = false
    @State private var confirmDisconnect = false

    private let classicURL = URL(string: "https://github.com/settings/tokens")!
    private let fineGrainedURL = URL(string: "https://github.com/settings/tokens?type=beta")!

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: "GitHub", detail: CatalogLanguage.text("Сборка и артефакты", "Builds and artifacts", "Збірки та артефакти"), symbol: "arrow.triangle.branch", metadata: .service("github"), confirmation: github.isConfigured ? confirmation : nil)
            }
            if github.isConnected {
                Section {
                    Toggle(CatalogLanguage.text("Использовать интеграцию", "Use integration", "Використовувати інтеграцію"), isOn: $github.integrationEnabled)
                        .tint(AppTheme.accent)
                    NavigationLink { ServiceBuildLauncher(useActions: true) } label: {
                        Label(CatalogLanguage.text("Запустить сборку", "Run a build", "Запустити збірку"), systemImage: "hammer.fill")
                    }
                    .disabled(!github.isConfigured)
                }
            }
            if github.isConnected { accountSection }
            else { oauthSection }
            connectSection

            if github.isConnected {
                projectsSection
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Как это работает", systemImage: "lock.shield")
                        .font(.footnote.weight(.semibold))
                    Text(verbatim: CatalogLanguage.text("Учётные данные хранятся в Keychain. Они используются только для GitHub API и официального входа/обновления. Агенту токены не передаются.", "Credentials are stored in Keychain and used only for GitHub API and official sign-in/renewal. Tokens are not sent to the agent.", "Облікові дані зберігаються у Keychain і використовуються лише для GitHub API й офіційного входу/оновлення. Токени не передаються агенту."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Link(destination: URL(string: "https://github.com/settings/applications")!) {
                        Label(CatalogLanguage.text("Управлять разрешениями GitHub", "Manage GitHub authorizations", "Керувати дозволами GitHub"), systemImage: "arrow.up.right.square")
                    }.font(.caption2)
                    Text(verbatim: CatalogLanguage.text("Для git push агенту нужен отдельный SSH-ключ или доступ git на сервере. Интеграция приложения работает с репозиториями, Actions и артефактами.", "For git push, the agent needs separate SSH or Git credentials on its server. The app integration handles repositories, Actions and artifacts.", "Для git push агенту потрібен окремий SSH-ключ або доступ git на сервері. Інтеграція застосунку працює з репозиторіями, Actions та артефактами."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .integrationSurface()
        .navigationTitle("GitHub")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showOAuth) {
            GitHubDeviceLoginView { confirmation = .init(kind: .verified) }
        }
        .confirmationDialog(CatalogLanguage.text("Отключить GitHub? Привязки репозиториев и история сборок в приложении будут очищены.", "Disconnect GitHub? Local repository bindings and build history will be cleared.", "Відключити GitHub? Прив’язки репозиторіїв та історію збірок у застосунку буде очищено."), isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button(CatalogLanguage.text("Отключить", "Disconnect", "Відключити"), role: .destructive) { github.disconnect(); confirmation = nil }
            Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        }
        .onDisappear { tokenField = "" }
        .task {
            if github.isConfigured && github.repos.isEmpty {
                await github.refreshRepos()
            }
        }
    }

    private var oauthSection: some View {
        Section {
            IntegrationCredentialStatus(configured: github.isConnected)
            Button { showOAuth = true } label: {
                Label(CatalogLanguage.text("Войти через GitHub", "Sign in with GitHub", "Увійти через GitHub"), systemImage: "person.crop.circle")
                    .frame(maxWidth: .infinity)
            }.nativeStretchActionButton().tint(AppTheme.accent).disabled(github.isBusy)
        } header: { Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення")) }
        footer: { Text(verbatim: CatalogLanguage.text("Вход по коду на официальном сайте GitHub.", "Sign in with a code on the official GitHub website.", "Вхід за кодом на офіційному сайті GitHub.")) }
    }

    private var connectSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showManual) {
                IntegrationCredentialTextField(title: CatalogLanguage.text("Название токена", "Token label", "Назва токена"), symbol: "tag", text: $labelField)
                IntegrationCredentialField(text: $tokenField, token: true, saved: false)
                Button {
                    let submitted = tokenField; tokenField = ""
                    let label = labelField.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { @MainActor in
                        if await github.connect(token: submitted, label: label) { confirmation = .init(kind: .verified); labelField = ""; showManual = false }
                    }
                } label: {
                    IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.connect(saved: github.isConnected, token: true), busy: github.isBusy)
                }.nativeStretchActionButton().tint(AppTheme.accent)
                    .disabled(github.isBusy || tokenField.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                IntegrationCredentialHint(storage: .device, note: CatalogLanguage.text("Fine-grained: Contents, Pull requests и Metadata — read; Actions — read/write для сборки. Classic: repo, workflow, project.", "Fine-grained: Contents, Pull requests and Metadata — read; Actions — read/write for builds. Classic: repo, workflow, project.", "Fine-grained: Contents, Pull requests і Metadata — read; Actions — read/write для збірки. Classic: repo, workflow, project."))
                Link(destination: fineGrainedURL) { Label(CatalogLanguage.text("Создать fine-grained token", "Create fine-grained token", "Створити fine-grained token"), systemImage: "arrow.up.right.square") }
                Link(destination: classicURL) { Text(verbatim: CatalogLanguage.text("Токены classic", "Classic tokens", "Токени classic")) }
            } label: {
                Label(CatalogLanguage.text("Войти вручную по токену", "Sign in manually with token", "Увійти вручну за токеном"), systemImage: "key")
            }
            if let error = github.errorMessage { Text(verbatim: error).font(.caption).foregroundStyle(AppTheme.danger) }
        }
        .onChange(of: showManual) { if !$0 { tokenField = "" } }
    }

    private var accountSection: some View {
        Section {
            LabeledContent("Аккаунт") {
                Text(github.login ?? "GitHub")
                    .foregroundStyle(.secondary)
            }

            LabeledContent(CatalogLanguage.text("Способ входа", "Sign-in method", "Спосіб входу")) {
                Text(github.credentialKind == "oauth" ? "GitHub OAuth" : github.tokenLabel).foregroundStyle(.secondary)
            }
            if github.credentialKind == "oauth" {
                ForEach(["repo", "workflow", "project"], id: \.self) { scope in
                    HStack {
                        Text(verbatim: scope); Spacer()
                        Text(verbatim: github.grantedScopes.contains(scope) ? CatalogLanguage.text("Разрешено", "Granted", "Дозволено") : CatalogLanguage.text("Не подтверждено", "Not confirmed", "Не підтверджено"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if github.credentialExpired {
                    Text(verbatim: CatalogLanguage.text("Требуется повторный вход в GitHub.", "GitHub sign-in needs to be renewed.", "Потрібно повторно увійти в GitHub."))
                        .font(.footnote).foregroundStyle(AppTheme.danger)
                }
            }
            Button { showOAuth = true } label: {
                Label(CatalogLanguage.text(github.credentialKind == "oauth" ? "Войти заново через GitHub" : "Перейти на вход через GitHub", github.credentialKind == "oauth" ? "Sign in again with GitHub" : "Switch to GitHub sign-in", github.credentialKind == "oauth" ? "Увійти знову через GitHub" : "Перейти на вхід через GitHub"), systemImage: "person.crop.circle")
            }.disabled(github.isBusy)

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
            .disabled(github.isBusy || !github.isConfigured)

            Button(role: .destructive) {
                confirmDisconnect = true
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

            repositoryMenu(project)
        }
        .padding(.vertical, 2)
        .disabled(!github.isConfigured)
    }

    private func repositoryMenu(_ project: Project) -> some View {
        let server = store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        tree.item("repo.none", L10n.text("Не подключён"), symbol: "minus.circle") { bind(project, repo: nil) }
        if github.repos.isEmpty {
            tree.text(L10n.text("Репозитории не загружены"))
        } else {
            tree.section { section in
                for name in Array(Set(github.repos.map(\.fullName))).sorted(by: { menuNameOrder($0, $0, $1, $1) }) {
                    section.item("repo." + name, name, checked: github.repo(for: project) == name) {
                        guard github.repos.contains(where: { $0.fullName == name }) else { return }
                        bind(project, repo: name)
                    }
                }
            }
        }
        return PersistentNativeMenu(scope: server + "|github|" + project.scopedID, tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && store.menuReceiptScope == server && github.isConfigured &&
            store.projects.contains(where: { $0.scopedID == project.scopedID && $0.canonical == project.canonical })
        }, accessibilityTitle: L10n.text("Выбрать"), enabled: github.isConfigured) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.branch")
                Text(github.repo(for: project) ?? L10n.text("Выбрать")).lineLimit(1)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(github.repo(for: project) == nil ? Color.secondary : AppTheme.accent)
        }
    }

    private func bind(_ project: Project, repo: String?) {
        github.bind(project: project, repo: repo)
        Task { await store.syncProjectInstructions(project: project) }
    }
}
