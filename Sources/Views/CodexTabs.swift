import SwiftUI

struct CodexTabs: View {
    @EnvironmentObject private var api: CodexGateway
    let disconnect: () -> Void

    var body: some View {
        TabView {
            CodexDesk(cloud: false, disconnect: disconnect)
                .tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right") }
            NavigationStack { CodexFiles(path: api.cwd) }
                .tabItem { Label("Файлы", systemImage: "folder") }
            NavigationStack { CodexConsole() }
                .tabItem { Label("Терминал", systemImage: "terminal") }
            NavigationStack {
                settings.navigationTitle("Настройки")
            }.tabItem { Label("Настройки", systemImage: "gearshape") }
        }
    }

    private var settings: some View {
        Form {
            NavigationLink {
                CodexIntegrations(cloud: false, directory: api.cwd)
            } label: { Label("Интеграции", systemImage: "square.grid.2x2") }
            if !api.email.isEmpty {
                LabeledContent(api.email, value: api.plan)
            }
            NavigationLink { CodexLimitsView() } label: {
                Label("Лимиты Codex", systemImage: "gauge")
            }
            CodexModelControls()
            NavigationLink("Оформление") { AccentColorView() }
            Button("Отключиться") { disconnect() }
            Button("Выйти из ChatGPT на сервере", role: .destructive) {
                api.run {
                    _ = try await api.call("account/logout")
                    disconnect()
                }
            }.disabled(api.busy)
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
