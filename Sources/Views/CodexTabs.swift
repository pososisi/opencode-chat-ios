import SwiftUI

struct CodexTabs: View {
    @EnvironmentObject private var api: CodexGateway
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var attemptedJob = ""
    @State private var deferredURL: URL?
    @State private var validUntil = Date.distantPast
    let disconnect: () -> Void

    private var watchID: UUID? {
        phase == .active && api.xtoolEnabled && api.featherAvailable ? api.buildWatch : nil
    }

    var body: some View {
        TabView {
            CodexDesk(disconnect: disconnect)
                .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right").symbolVariant(.fill) }
            NavigationStack { CodexFiles(path: api.cwd) }
                .tabItem { Label("Файлы", systemImage: "folder").symbolVariant(.fill) }
            NavigationStack { CodexConsole() }
                .tabItem { Label("Терминал", systemImage: "terminal").symbolVariant(.fill) }
            NavigationStack {
                CodexSettings(directory: api.cwd, disconnect: disconnect)
            }.tabItem { Label("Настройки", systemImage: "gearshape").symbolVariant(.fill) }
        }
        .tint(AppTheme.accent)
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
    @State private var confirmLogout = false
    @State private var confirmDisconnect = false

    var body: some View {
        List {
            Section {
                SettingsIdentityCard(name: "Codex", subtitle: api.email.isEmpty ? "Собственный сервер" : api.email,
                                     symbol: "terminal")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section("Основные") {
                NavigationLink {
                    connectionSettings
                } label: {
                    SettingsRow(title: "Подключение", subtitle: "Аккаунт ChatGPT и рабочая папка", symbol: "server.rack")
                }
                NavigationLink { AccentColorView() } label: {
                    SettingsRow(title: "Внешний вид", subtitle: theme.preset.name, symbol: "paintpalette.fill")
                }
            }
            Section("Рабочее пространство") {
                NavigationLink {
                    Form { CodexModelControls() }
                        .settingsSurface().navigationTitle("Модель и рассуждение")
                } label: {
                    SettingsRow(title: "Модель и рассуждение", subtitle: api.model, symbol: "cpu")
                }
                NavigationLink { CodexLimitsView() } label: {
                    SettingsRow(title: "Лимиты Codex", subtitle: "Использование и время сброса", symbol: "gauge")
                }
                NavigationLink { CodexIntegrations(directory: directory) } label: {
                    SettingsRow(title: "Интеграции", subtitle: "GPT-плагины, сборка приложений", symbol: "square.grid.2x2")
                }
            }
            Section { SettingsAbout() }
        }
        .settingsSurface()
        .navigationTitle("Настройки")

    }

    private var connectionSettings: some View {
        List {
            Section("Аккаунт") {
                if !api.email.isEmpty { LabeledContent(api.email, value: api.plan) }
                LabeledContent("Рабочая папка", value: directory)
                if !api.projectsEnabled {
                    Text("Для выбора папок обновите сервер.").foregroundStyle(.secondary)
                }
            }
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

struct CodexModelControls: View {
    @EnvironmentObject private var api: CodexGateway
    var body: some View {
        Picker("Модель", selection: Binding(get: { api.model }, set: { api.select($0) })) {
            ForEach(api.models.compactMap { $0["model"] as? String }, id: \.self) { Text($0).tag($0) }
        }
        if !api.levels.isEmpty {
            Picker("Уровень рассуждения", selection: $api.effort) {
                ForEach(api.levels, id: \.self) { Text($0).tag($0) }
            }
        }
    }
}
