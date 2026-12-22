import SwiftUI

struct BuildSettingsLabel: View {
    @ObservedObject private var github = GitHubStore.shared
    @AppStorage("opened.build.provider") private var provider = ""

    var body: some View {
        SettingsRow(title: "Сборка приложений",
                    subtitle: provider.isEmpty || (provider == "GitHub Actions" && !github.isConfigured)
                        ? (github.isConfigured ? "GitHub Actions · Codemagic · xtool" : "Codemagic · xtool")
                        : provider,
                    symbol: "hammer.fill")
    }

}

struct CodexIntegrations: View {
    let directory: String
    @EnvironmentObject private var api: CodexGateway
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var magic = CodemagicStore.shared
    @State private var search = ""
    @State private var plugins: [CodexJSON] = []
    @State private var status = "Загрузка…"

    private func matches(_ value: String) -> Bool {
        search.isEmpty || value.localizedCaseInsensitiveContains(search)
    }

    private var filtered: [CodexJSON] {
        plugins.filter { plugin in
            let name = plugin["name"] as? String ?? ""
            let info = plugin["interface"] as? CodexJSON
            return matches(name + " " + (info?["category"] as? String ?? "") + " GPT плагины")
        }
    }

    var body: some View {
        List {
            Section("Установленные плагины GPT") {
                if plugins.isEmpty { Text(status).foregroundStyle(.secondary) }
                else if filtered.isEmpty { Text("Нет совпадений").foregroundStyle(.secondary) }
                ForEach(filtered.indices, id: \.self) { index in
                    let plugin = filtered[index]
                    let enabled = plugin["enabled"] as? Bool == true
                    HStack {
                        Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(AppTheme.accent)
                        Text(plugin["name"] as? String ?? "Плагин")
                        Spacer()
                        Text(enabled ? "Включён" : "Выключен").font(.caption).foregroundStyle(.secondary)
                    }
                }
                NavigationLink("Каталог плагинов") { CodexPlugins().navigationTitle("Плагины") }
            }
            Section("Интеграции") {
                if matches("Речь и голос OpenAI Groq Speechmatics Deepgram") {
                    NavigationLink { VoiceSettingsView() } label: {
                        SettingsRow(title: "Речь и голос", subtitle: store.voiceSettingsSubtitle, symbol: "waveform")
                    }
                }
                if matches("Exa поиск web search") {
                    NavigationLink { CodexAgentIntegrationSettings(name: "exa", title: "Exa") } label: {
                        SettingsRow(title: "Exa", subtitle: "Веб-поиск агента", symbol: "globe")
                    }
                }
                if matches("OpenAI изображения image фото") {
                    NavigationLink { CodexAgentIntegrationSettings(name: "openai", title: "OpenAI · изображения") } label: {
                        SettingsRow(title: "OpenAI", subtitle: "Изображения для проекта", symbol: "photo")
                    }
                }
                if matches("Cloudflare фото image") {
                    NavigationLink { CodexAgentIntegrationSettings(name: "cloudflare", title: "Cloudflare") } label: {
                        SettingsRow(title: "Cloudflare", subtitle: "Изображения для проекта", symbol: "cloud")
                    }
                }
                if matches("Juice дизайн design") {
                    NavigationLink { CodexAgentIntegrationSettings(name: "juice", title: "Juice") } label: {
                        SettingsRow(title: "Juice", subtitle: "Дизайн интерфейсов", symbol: "paintbrush")
                    }
                }

                if matches("Сборки приложений GitHub Actions workflow Codemagic xtool CI IPA") {
                    NavigationLink {
                        BuildCenter(host: .codex(api), initialDirectory: directory)
                    } label: { BuildSettingsLabel() }
                }
                if matches("Разработка GitHub git") {
                    NavigationLink { GitHubSettingsView() } label: {
                        SettingsRow(title: "GitHub", subtitle: github.isConfigured ? (github.login ?? "Подключён") : "Подключить", symbol: "chevron.left.forwardslash.chevron.right")
                    }
                }
                if matches("Сборки Codemagic CI") {
                    NavigationLink { CodemagicSettingsView() } label: {
                        SettingsRow(title: "Codemagic", subtitle: magic.isConnected ? "Подключён" : "Подключить", symbol: "hammer.fill")
                    }
                }
            }
        }
        .navigationTitle("Интеграции")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Название или категория")
        .settingsSurface()
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private func refresh() async {
        do {
            let response = try await api.call("plugin/list")
            let markets = response["marketplaces"] as? [CodexJSON] ?? []
            let all = markets.flatMap { $0["plugins"] as? [CodexJSON] ?? [] }
            plugins = all.filter { $0["installed"] as? Bool == true }.sorted {
                ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "")
            }
            status = "На сервере пока нет установленных плагинов"
        } catch {
            if !Task.isCancelled {
                plugins = []
                status = error.localizedDescription
            }
        }
    }
}
