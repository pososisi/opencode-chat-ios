import SwiftUI

struct CodexTabs: View {
    @EnvironmentObject private var api: CodexGateway
    @Environment(\.scenePhase) private var scenePhase
    @State private var projectFolder = ""
    @State private var selectedTab = 0
    let disconnect: () -> Void

    var body: some View {
        TabView(selection: $selectedTab) {
            CodexDesk(folder: $projectFolder)
                .modifier(TabContentFade(index: 0, selection: selectedTab))
                .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right").symbolVariant(.fill) }
                .tag(0)
            NavigationStack { CodexFiles(path: projectFolder.isEmpty ? api.cwd : projectFolder) }
                .modifier(TabContentFade(index: 2, selection: selectedTab))
                .tabItem { Label("Файлы", systemImage: "folder").symbolVariant(.fill) }
                .tag(2)
            NavigationStack { CodexConsole(directory: projectFolder.isEmpty ? api.cwd : projectFolder) }
                .modifier(TabContentFade(index: 3, selection: selectedTab))
                .tabItem { Label("Терминал", systemImage: "terminal").symbolVariant(.fill) }
                .tag(3)
            NavigationStack {
                CodexSettings(directory: projectFolder.isEmpty ? api.cwd : projectFolder, disconnect: disconnect)
            }.modifier(TabContentFade(index: 4, selection: selectedTab))
                .tabItem { Label("Настройки", systemImage: "gearshape").symbolVariant(.fill) }
                .tag(4)
        }
        .background { AppBackdrop().ignoresSafeArea() }
        .tint(AppTheme.accent)
        .foregroundStyle(AppTheme.primaryInk)
        .onAppear { RootView.applyTabBarAppearance() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                _ = try? await api.measureLatency()
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            }
        }
    }
}

struct CodexSettings: View {
    @EnvironmentObject private var api: CodexGateway
    let directory: String
    let disconnect: () -> Void

    @ObservedObject private var theme = ThemeStore.shared
    @State private var latency: Int?
    @State private var quality: ConnectionQuality = .unknown
    @State private var checking = false
    @State private var confirmLogout = false
    @State private var confirmDisconnect = false

    var body: some View {
        List {
            Section {
                SettingsIdentityCard(name: api.engineName, subtitle: api.serverAddress.isEmpty ? "Собственный сервер" : api.serverAddress,
                                     symbol: "terminal")
                    .listRowBackground(AppTheme.cardBackground)
                    .listRowSeparatorTint(AppTheme.glassStroke)
                NavigationLink { connectionSettings } label: {
                    SettingsConnectionStatus(quality: quality, latency: latency)
                }.listRowBackground(AppTheme.cardBackground)
            }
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
                NavigationLink { CodexIntegrations(directory: directory) } label: {
                    SettingsRow(title: "Интеграции", subtitle: api.engineID == "codex" ? L10n.text("GPT-плагины, сборка приложений") : L10n.text("Инструменты агента и сборка приложений"), symbol: "square.grid.2x2")
                }
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                NavigationLink {
                    DiagnosticsView(engine: DiagnosticsEngine(rawValue: api.engineID) ?? .codex, api: api)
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
        .task {
            while !Task.isCancelled {
                await measureConnection()
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            }
        }

    }

    private func measureConnection() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let measured = try await api.measureLatency()
            guard !Task.isCancelled else { return }
            latency = measured
            switch measured {
            case ..<300: quality = .excellent
            case ..<700: quality = .good
            case ..<1400: quality = .fair
            default: quality = .poor
            }
        } catch {
            guard !Task.isCancelled else { return }
            latency = nil
            quality = .offline
        }
    }

    private var connectionSettings: some View {
        List {
            Section("Аккаунт") {
                LabeledContent("Адрес") {
                    Text(api.serverAddress).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                if !api.email.isEmpty { LabeledContent(api.email, value: api.plan) }
                LabeledContent("Рабочая папка", value: directory)
                if !api.projectsEnabled {
                    Text("Для выбора папок обновите сервер.").foregroundStyle(.secondary)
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
