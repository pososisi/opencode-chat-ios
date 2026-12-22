import SwiftUI

struct CodexTabs: View {
    @EnvironmentObject private var api: CodexGateway
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var projectFolder = ""
    @State private var selectedTab = 0
    @State private var attemptedJob = ""
    @State private var deferredURL: URL?
    @State private var validUntil = Date.distantPast
    let disconnect: () -> Void

    private var watchID: UUID? {
        phase == .active && api.xtoolEnabled && api.featherAvailable ? api.buildWatch : nil
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            CodexDesk(folder: $projectFolder)
                .modifier(TabContentNudge(index: 0, selection: selectedTab))
                .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right").symbolVariant(.fill) }
                .tag(0)
            NavigationStack { CodexModelsView() }
                .modifier(TabContentNudge(index: 1, selection: selectedTab))
                .tabItem { Label("Модели", systemImage: "cpu").symbolVariant(.fill) }
                .tag(1)
            NavigationStack { CodexFiles(path: projectFolder.isEmpty ? api.cwd : projectFolder) }
                .modifier(TabContentNudge(index: 2, selection: selectedTab))
                .tabItem { Label("Файлы", systemImage: "folder").symbolVariant(.fill) }
                .tag(2)
            NavigationStack { CodexConsole(directory: projectFolder.isEmpty ? api.cwd : projectFolder) }
                .modifier(TabContentNudge(index: 3, selection: selectedTab))
                .tabItem { Label("Терминал", systemImage: "terminal").symbolVariant(.fill) }
                .tag(3)
            NavigationStack {
                CodexSettings(directory: projectFolder.isEmpty ? api.cwd : projectFolder, disconnect: disconnect)
            }.modifier(TabContentNudge(index: 4, selection: selectedTab))
                .tabItem { Label("Настройки", systemImage: "gearshape").symbolVariant(.fill) }
                .tag(4)
        }
        .background(AppBackdrop())
        .tint(AppTheme.accent)
        .foregroundStyle(AppTheme.primaryInk)
        .onAppear { RootView.applyTabBarAppearance() }
        .task(id: watchID) {
            guard watchID != nil else { return }
            await checkForBuilds()
        }
    }

    private func presentFeather(_ url: URL) {
        openURL(url) { accepted in
            if !accepted { api.error = "Установите Feather или скачайте IPA в разделе сборок." }
        }
    }

    // Keep the transfer alive across tabs, and stop polling when the server is idle.
    @MainActor private func checkForBuilds() async {
        if let url = deferredURL {
            deferredURL = nil
            if Date() < validUntil { presentFeather(url); return }
            api.error = "Ссылка истекла. Откройте IPA в разделе сборок."
        }
        var failures = 0
        while !Task.isCancelled && watchID != nil {
            do {
                let result = try await api.call("xtool/pending")
                try Task.checkCancellation()
                if let job = result["id"] as? String, let path = result["path"] as? String,
                   job != attemptedJob, !job.isEmpty {
                    let url = try await api.featherURL(job: job, path: path)
                    guard api.ready, api.xtoolEnabled else { return }
                    attemptedJob = job
                    if phase != .active {
                        deferredURL = url
                        validUntil = Date().addingTimeInterval(110)
                        return
                    }
                    presentFeather(url)
                }
                failures = 0
                if result["watch"] as? Bool != true { return }
            } catch {
                if Task.isCancelled { return }
                failures += 1
                if failures >= 3 {
                    api.error = "Не удалось проверить сборку. Результат доступен в меню xtool."
                    return
                }
            }
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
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
                SettingsIdentityCard(name: "Codex", subtitle: api.serverAddress.isEmpty ? "Собственный сервер" : api.serverAddress,
                                     symbol: "terminal")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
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
                NavigationLink {
                    CodexModelsView()
                } label: {
                    SettingsRow(title: "Модель и рассуждение", subtitle: api.model, symbol: "cpu")
                }
                NavigationLink { CodexLimitsView() } label: {
                    SettingsRow(title: "Лимиты Codex", subtitle: "Использование и время сброса", symbol: "gauge")
                }
                NavigationLink { CodexIntegrations(directory: directory) } label: {
                    SettingsRow(title: "Интеграции", subtitle: "GPT-плагины, сборка приложений", symbol: "square.grid.2x2")
                }
            }.listRowBackground(AppTheme.cardBackground)
            Section { SettingsAbout() }
        }
        .settingsSurface()
        .navigationTitle("Настройки")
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
                Button("Выйти из ChatGPT на сервере", role: .destructive) { confirmLogout = true }
                    .disabled(api.busy)
            }
        }
        .settingsSurface()
        .navigationTitle("Подключение")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Отключиться от сервера?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Отключиться", role: .destructive) { disconnect() }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Выйти из ChatGPT на сервере?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) {
                api.run {
                    _ = try await api.call("account/logout")
                    disconnect()
                }
            }
            Button("Отмена", role: .cancel) {}
        }
    }

}
