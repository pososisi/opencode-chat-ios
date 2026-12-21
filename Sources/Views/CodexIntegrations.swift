import SwiftUI

struct BuildSettingsLabel: View {
    @ObservedObject private var github = GitHubStore.shared
    @AppStorage("opened.build.provider") private var provider = ""

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hammer.fill")
                .foregroundStyle(AppTheme.accent)
                .frame(width: 34, height: 34)
                .background(AppTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("Сборка приложений")
                Text(provider.isEmpty || (provider == "GitHub Actions" && !github.isConfigured)
                     ? (github.isConfigured ? "GitHub Actions · Codemagic · xtool" : "Codemagic · xtool")
                     : provider).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct CodexIntegrations: View {
    let cloud: Bool
    let directory: String
    @EnvironmentObject private var api: CodexGateway
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var magic = CodemagicStore.shared
    @State private var search = ""
    @State private var plugins: [CodexJSON] = []
    @State private var status = "Загрузка…"
    @State private var web = false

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
                if cloud {
                    Button("Открыть плагины в ChatGPT") { web = true }
                    Text("Список облачных плагинов доступен в аккаунте ChatGPT.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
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
            }
            Section("Интеграции") {
                if matches("Сборки приложений GitHub Actions workflow Codemagic xtool CI IPA") {
                    NavigationLink {
                        BuildCenter(host: cloud ? .cloud : .codex(api), initialDirectory: directory)
                    } label: { BuildSettingsLabel() }
                }
                if matches("Разработка GitHub git") {
                    NavigationLink { GitHubSettingsView() } label: {
                        LabeledContent("GitHub", value: github.isConfigured ? (github.login ?? "Подключён") : "Подключить")
                    }
                }
                if matches("Сборки Codemagic CI") {
                    NavigationLink { CodemagicSettingsView() } label: {
                        LabeledContent("Codemagic", value: magic.isConnected ? "Подключён" : "Подключить")
                    }
                }
            }
        }
        .navigationTitle("Интеграции")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Название или категория")
        .scrollContentBackground(.hidden).background(AppBackdrop())
        .task { await refresh() }
        .refreshable { await refresh() }
        .sheet(isPresented: $web) { CloudBrowser().ignoresSafeArea() }
    }

    private func refresh() async {
        guard !cloud else { return }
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
