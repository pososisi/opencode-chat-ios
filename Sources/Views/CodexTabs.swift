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
                .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right") }
            NavigationStack { CodexFiles(path: api.cwd) }
                .tabItem { Label("Файлы", systemImage: "folder") }
            NavigationStack { CodexConsole() }
                .tabItem { Label("Терминал", systemImage: "terminal") }
            NavigationStack {
                CodexSettings(directory: api.cwd, disconnect: disconnect)
            }.tabItem { Label("Настройки", systemImage: "gearshape") }
        }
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

    var body: some View {
        Form {
            NavigationLink {
                CodexIntegrations(directory: directory)
            } label: { Label("Интеграции", systemImage: "square.grid.2x2") }
            if !api.email.isEmpty {
                LabeledContent(api.email, value: api.plan)
            }
            NavigationLink { CodexLimitsView() } label: {
                Label("Лимиты Codex", systemImage: "gauge")
            }
            CodexModelControls()
            NavigationLink("Оформление") { AccentColorView() }
            LabeledContent("Рабочая папка", value: directory)
            if !api.projectsEnabled {
                Text("Для выбора папок обновите сервер.").foregroundStyle(.secondary)
            }
            Button("Отключиться") { disconnect() }
            Button("Выйти из ChatGPT на сервере", role: .destructive) {
                api.run {
                    _ = try await api.call("account/logout")
                    disconnect()
                }
            }.disabled(api.busy)
        }
        .scrollContentBackground(.hidden).background(AppBackdrop())
        .navigationTitle("Настройки")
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
