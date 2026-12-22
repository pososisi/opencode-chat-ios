import SwiftUI

struct CodexTabs: View {
    @EnvironmentObject private var api: CodexGateway
    let disconnect: () -> Void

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
