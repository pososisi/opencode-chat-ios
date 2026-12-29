import SwiftUI

struct CodexTabs: View {
    @EnvironmentObject private var api: CodexGateway
    @ObservedObject private var theme = ThemeStore.shared
    @State private var projectFolder = ""
    @State private var selectedTab = 0
    let disconnect: () -> Void

    var body: some View {
        TabView(selection: $selectedTab) {
            CodexDesk(folder: $projectFolder)
                .modifier(TabContentFade(index: 0, selection: selectedTab))
                .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right").symbolVariant(.fill) }
                .tag(0)
            WorkspaceSections {
                CodexFiles(path: projectFolder.isEmpty ? ProjectLayout.defaultPath(root: api.cwd) : projectFolder)
            } terminal: {
                CodexConsole(directory: projectFolder.isEmpty ? ProjectLayout.defaultPath(root: api.cwd) : projectFolder)
            }
            .modifier(TabContentFade(index: 2, selection: selectedTab))
            .tabItem { WorkspaceTabLabel() }
            .tag(2)
            NavigationStack {
                CodexSettings(directory: projectFolder.isEmpty ? ProjectLayout.defaultPath(root: api.cwd) : projectFolder, disconnect: disconnect)
            }.modifier(TabContentFade(index: 4, selection: selectedTab))
                .tabItem { Label("Настройки", systemImage: "gearshape").symbolVariant(.fill) }
                .tag(4)
        }
        .background { AppBackdrop().ignoresSafeArea() }
        .tint(AppTheme.accent)
        .foregroundStyle(AppTheme.primaryInk)
        .onAppear { RootView.applyTabBarAppearance() }
        .onChange(of: theme.revision) { _ in RootView.applyTabBarAppearance() }
    }
}

struct CodexSettings: View {
    @EnvironmentObject private var api: CodexGateway
    let directory: String
    let disconnect: () -> Void

    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var engines = EngineRegistry.shared
    @State private var checking = false
    @State private var confirmLogout = false
    @State private var confirmDisconnect = false
    @State private var showClaudeAPIForm = false
    @State private var claudeAPIKey = ""
    @State private var confirmClaudeKeyRemoval = false

    var body: some View {
        List {
            Section {
                SettingsIdentityCard(name: engines.activeProfile?.name ?? api.engineName, subtitle: api.serverAddress.isEmpty ? "Собственный сервер" : api.serverAddress,
                                     symbol: engines.activeProfile?.kind.symbol ?? "terminal")
                    .listRowBackground(AppTheme.cardBackground)
                    .listRowSeparatorTint(AppTheme.glassStroke)
                NavigationLink { connectionSettings } label: {
                    LiveSettingsConnectionStatus(name: engines.activeProfile?.name ?? api.engineName, profileID: engines.activeProfile?.id)
                }.listRowBackground(AppTheme.cardBackground)
            }
            Section { EngineConnectionRows() }
            Section("Основные") {
                NavigationLink { AccentColorView() } label: {
                    SettingsRow(title: "Внешний вид", subtitle: theme.preset.name, symbol: "paintpalette.fill")
                }
                LanguageSettingsRow()
            }.listRowBackground(AppTheme.cardBackground)
            Section("Рабочее пространство") {
                if api.supportsLimits {
                    NavigationLink { CodexLimitsView() } label: {
                        SettingsRow(title: "Лимиты Codex", subtitle: "Использование и время сброса", symbol: "gauge")
                    }
                }
                NavigationLink { CloudMemorySettings(api: api) } label: {
                    SettingsRow(title: "Облачная память", subtitle: CatalogLanguage.text("Keychain, проекты и чаты", "Keychain, projects and chats", "Keychain, проєкти й чати"), symbol: "icloud")
                }
                NavigationLink { CodexIntegrations(directory: directory) } label: {
                    SettingsRow(title: "Интеграции", subtitle: api.engineID == "codex" ? L10n.text("GPT-плагины, сборка приложений") : L10n.text("Инструменты агента и сборка приложений"), symbol: "square.grid.2x2")
                }
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                NavigationLink {
                    DiagnosticsView(engine: DiagnosticsEngine(rawValue: api.engineID) ?? .codex, api: api, profileID: api.diagnosticsProfileID)
                } label: {
                    SettingsRow(title: CatalogLanguage.text("Логи", "Logs", "Журнали"),
                                subtitle: CatalogLanguage.text("Диагностика запросов", "Request diagnostics", "Діагностика запитів"),
                                symbol: "doc.text.magnifyingglass")
                }
            }.listRowBackground(AppTheme.cardBackground)
            Section { SettingsAbout() }
        }
        .settingsSurface()
        .navigationTitle(Text("Настройки"))
        .refreshable {
            await measureConnection()
        }
    }

    private func measureConnection() async {
        guard !checking, let selected = engines.activeProfile,
              !selected.kind.usesOpenCode, selected.storageScope == api.profileScope, api.isNetworkActive else { return }
        checking = true
        let profileID: UUID? = selected.id
        defer { checking = false }
        do {
            let measured = try await api.measureLatency()
            guard !Task.isCancelled else { return }
            if let id = profileID, id == engines.activeProfile?.id {
                let quality: ConnectionQuality = measured < 300 ? .excellent : measured < 700 ? .good : measured < 1400 ? .fair : .poor
                engines.measure(quality, latency: measured, for: id)
                engines.report(.idle, for: id)
            }
        } catch {
            guard !Task.isCancelled else { return }
            if let id = profileID, id == engines.activeProfile?.id {
                engines.measure(.offline, latency: nil, for: id)
                engines.report(.offline, for: id)
            }
        }
    }

    private var connectionSettings: some View {
        List {
            Section("Аккаунт") {
                if let profile = engines.activeProfile {
                    EngineRenameRow(profileID: profile.id)
                }
                LabeledContent("Адрес") {
                    Text(api.serverAddress).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                if !api.email.isEmpty { LabeledContent(api.email, value: api.plan) }
                if api.engineID == "claude" {
                    if api.claudeAccountLoginSupported {
                        Button(CatalogLanguage.text("Войти через аккаунт Claude", "Sign in with Claude account", "Увійти через акаунт Claude")) {
                            api.presentClaudeAccountLogin()
                        }.disabled(api.busy)
                    }
                    if api.claudeAPIKeyConfigured {
                        Label("Anthropic API", systemImage: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                    }
                    if showClaudeAPIForm {
                        ClaudeAPIKeyField(key: $claudeAPIKey)
                        Button(ClaudeAPIKeyField.loginTitle) {
                            api.error = nil
                            api.run {
                                try await api.loginClaudeAPIKey(claudeAPIKey)
                                claudeAPIKey = ""; showClaudeAPIForm = false
                            }
                        }.disabled(api.busy || claudeAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Отмена") { claudeAPIKey = ""; showClaudeAPIForm = false }
                    } else {
                        Button(api.claudeAPIKeyConfigured ? CatalogLanguage.text("Заменить API-ключ", "Replace API key", "Замінити API-ключ") : ClaudeAPIKeyField.loginTitle) { showClaudeAPIForm = true }
                            .disabled(api.busy)
                    }
                    if api.claudeAPIKeyConfigured {
                        Button(CatalogLanguage.text("Удалить API-ключ", "Remove API key", "Видалити API-ключ"), role: .destructive) { confirmClaudeKeyRemoval = true }
                            .disabled(api.busy)
                            .confirmationDialog(CatalogLanguage.text("Удалить API-ключ с сервера?", "Remove the API key from the server?", "Видалити API-ключ із сервера?"), isPresented: $confirmClaudeKeyRemoval, titleVisibility: .visible) {
                                Button(CatalogLanguage.text("Удалить API-ключ", "Remove API key", "Видалити API-ключ"), role: .destructive) {
                                    api.run { try await api.removeClaudeAPIKey() }
                                }
                                Button("Отмена", role: .cancel) {}
                            }
                    }
                    if let error = api.error { Text(verbatim: L10n.diagnostic(error)).font(.footnote).foregroundStyle(.secondary) }
                }
                LabeledContent("Рабочая папка", value: directory)
                if !api.projectsEnabled {
                    Text("Для выбора папок обновите сервер.").foregroundStyle(.secondary)
                }
                LiveSettingsConnectionStatus(
                    name: CatalogLanguage.text("Статус", "Status", "Статус"),
                    profileID: engines.activeProfile?.id
                )
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                DisclosureGroup(CatalogLanguage.text("Команды сервера", "Server commands", "Команди сервера")) {
                    ServerLifecycleCommands(kind: engines.activeProfile?.kind ?? .codex)
                }
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                Button("Отключиться", role: .destructive) { confirmDisconnect = true }
                if api.engineID == "codex" {
                    Button("Выйти из ChatGPT на сервере", role: .destructive) { confirmLogout = true }
                        .disabled(api.busy)
                }
            }
        }
        .settingsSurface()
        .navigationTitle(Text("Подключение"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await measureConnection() }
        .alert(confirmLogout ? L10n.text("Выйти из ChatGPT на сервере?") : L10n.text("Отключиться от сервера?"),
               isPresented: Binding(get: { confirmLogout || confirmDisconnect }, set: { shown in
                   if !shown { confirmLogout = false; confirmDisconnect = false }
               }), presenting: confirmLogout ? true : (confirmDisconnect ? false : nil)) { logout in
            if logout {
                Button("Выйти", role: .destructive) {
                    api.run {
                        _ = try await api.call("account/logout")
                        disconnect()
                    }
                }
            } else {
                Button("Отключиться", role: .destructive) { disconnect() }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Ссылку можно будет ввести заново.")
        }
    }

}
