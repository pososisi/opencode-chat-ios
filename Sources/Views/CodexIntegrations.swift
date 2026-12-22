import SwiftUI

enum CatalogLanguage {
    static func text(_ ru: String, _ en: String, _ uk: String) -> String {
        switch AppLanguage.current.code {
        case "ru": return ru
        case "uk": return uk
        default: return en
        }
    }
}

private func tr(_ ru: String, _ en: String, _ uk: String) -> String {
    CatalogLanguage.text(ru, en, uk)
}

struct IntegrationCatalogRow: View {
    let title: String
    let detail: String
    let symbol: String
    let tags: [String]
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 42, height: 42)
                .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title).font(.body.weight(.semibold)).foregroundStyle(AppTheme.primaryInk)
                Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !tags.isEmpty {
                    Text(verbatim: tags.joined(separator: "  ·  "))
                        .font(.caption2.weight(.medium)).foregroundStyle(AppTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 4).accessibilityElement(children: .combine)
    }
}

struct BuildSettingsLabel: View {
    var body: some View {
        IntegrationCatalogRow(title: L10n.text("Сборка приложений"),
                              detail: tr("Запуск CI и получение артефактов", "Run CI and retrieve artifacts", "Запуск CI та отримання артефактів"),
                              symbol: "hammer.fill", tags: ["GitHub Actions", "Codemagic", "API"])
    }
}

struct OpenCodeIntegrations: View {
    var body: some View { IntegrationCatalogView(api: nil, directory: "") }
}

struct CodexIntegrations: View {
    let directory: String
    @EnvironmentObject private var api: CodexGateway
    var body: some View { IntegrationCatalogView(api: api, directory: directory) }
}

private enum IntegrationCategory: String, CaseIterable, Identifiable {
    case voice, search, images, design, development, plugins
    var id: String { rawValue }

    var title: String {
        switch self {
        case .voice: return tr("Речь и голос", "Speech & voice", "Мовлення і голос")
        case .search: return tr("Поиск и исследования", "Search & research", "Пошук і дослідження")
        case .images: return tr("Изображения", "Images", "Зображення")
        case .design: return tr("Дизайн", "Design", "Дизайн")
        case .development: return tr("Разработка и сборка", "Development & builds", "Розробка і збірка")
        case .plugins: return tr("Плагины и инструменты", "Plugins & tools", "Плагіни та інструменти")
        }
    }

    var detail: String {
        switch self {
        case .voice: return "OpenAI · Groq · Speechmatics · Deepgram"
        case .search: return "Exa · Brave · Tavily · Perplexity · Firecrawl"
        case .images: return "OpenAI · Cloudflare · Stability AI · Recraft · Gemini · OpenRouter"
        case .design: return "Juice"
        case .development: return "GitHub · Codemagic · xtool"
        case .plugins: return "GPT · MCP"
        }
    }

    var symbol: String {
        switch self {
        case .voice: return "waveform"
        case .search: return "magnifyingglass"
        case .images: return "photo.stack"
        case .design: return "paintbrush.pointed"
        case .development: return "hammer"
        case .plugins: return "puzzlepiece.extension"
        }
    }
}

private struct ResearchProvider: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let host: String
    let detail: String
    let docs: URL

    static var images: [Self] {
        [
            .init(id: "stability", title: "Stability AI", symbol: "wand.and.stars", host: "api.stability.ai",
                  detail: tr("Генерация PNG через Stable Image Core.", "Generate PNGs with Stable Image Core.", "Генерація PNG через Stable Image Core."),
                  docs: URL(string: "https://platform.stability.ai/docs/api-reference/")!),
            .init(id: "recraft", title: "Recraft", symbol: "paintpalette", host: "external.api.recraft.ai",
                  detail: tr("Иллюстрации и графика проекта через Recraft V4.1.", "Project illustrations and graphics via Recraft V4.1.", "Ілюстрації та графіка проєкту через Recraft V4.1."),
                  docs: URL(string: "https://www.recraft.ai/docs")!),
            .init(id: "gemini", title: "Google Gemini", symbol: "sparkles", host: "generativelanguage.googleapis.com",
                  detail: tr("Генерация PNG с моделью Nano Banana.", "Generate PNGs with Nano Banana.", "Генерація PNG з моделлю Nano Banana."),
                  docs: URL(string: "https://aistudio.google.com/docs/image-generation")!),
            .init(id: "openrouter-images", title: "OpenRouter Images", symbol: "arrow.triangle.branch", host: "openrouter.ai",
                  detail: tr("Генерация изображений через GPT Image 2.6 Flare.", "Image generation using GPT Image 2.6 Flare.", "Генерація зображень через GPT Image 2.6 Flare."),
                  docs: URL(string: "https://openrouter.ai/blog/tutorials/image-generation/")!)
        ]
    }

    static var all: [Self] {
        [
            .init(id: "brave", title: "Brave Search", symbol: "shield.lefthalf.filled", host: "api.search.brave.com",
                  detail: tr("Поиск по независимому веб-индексу.", "Search an independent web index.", "Пошук за незалежним вебіндексом."),
                  docs: URL(string: "https://api-dashboard.search.brave.com/documentation/services/web-search")!),
            .init(id: "tavily", title: "Tavily", symbol: "magnifyingglass.circle", host: "api.tavily.com",
                  detail: tr("Поиск с выдержками из страниц для агентов.", "Search with page excerpts for agents.", "Пошук із витягами зі сторінок для агентів."),
                  docs: URL(string: "https://docs.tavily.com/")!),
            .init(id: "perplexity", title: "Perplexity", symbol: "sparkle.magnifyingglass", host: "api.perplexity.ai",
                  detail: tr("Ранжированный веб-поиск с текстом и источниками.", "Ranked web search with text and sources.", "Ранжований вебпошук із текстом та джерелами."),
                  docs: URL(string: "https://docs.perplexity.ai/docs/search/quickstart")!),
            .init(id: "firecrawl", title: "Firecrawl", symbol: "flame", host: "api.firecrawl.dev",
                  detail: tr("Веб-поиск с результатами в структурированном формате.", "Web search with structured results.", "Вебпошук зі структурованими результатами."),
                  docs: URL(string: "https://docs.firecrawl.dev/features/search")!)
        ]
    }
}

private struct IntegrationCatalogView: View {
    let api: CodexGateway?
    let directory: String
    @State private var search = ""

    var body: some View {
        List {
            ForEach(IntegrationCategory.allCases.filter {
                (api == nil || api?.engineID == "codex" || $0 != .plugins)
                    && (search.isEmpty || ($0.title + " " + $0.detail).localizedCaseInsensitiveContains(search))
            }) { category in
                NavigationLink {
                    switch category {
                    case .voice: VoiceSettingsView()
                    case .design:
                        if let api { CodexAgentIntegrationSettings(name: "juice", title: "Juice").environmentObject(api) }
                        else { JuiceSettingsView() }
                    case .plugins:
                        if let api { CodexPlugins().environmentObject(api) }
                        else { OpenCodeMCPList() }
                    default: IntegrationCategoryView(category: category, api: api, directory: directory)
                    }
                } label: {
                    IntegrationCatalogRow(title: category.title, detail: category.detail, symbol: category.symbol, tags: [])
                }
            }
        }
        .settingsSurface().navigationTitle(L10n.text("Интеграции"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: Text(verbatim: L10n.text("Название или категория")))
    }
}

private struct IntegrationCategoryView: View {
    let category: IntegrationCategory
    let api: CodexGateway?
    let directory: String
    @EnvironmentObject private var store: AppStore

    var body: some View {
        List {
            switch category {
            case .voice, .design, .plugins: EmptyView()
            case .search:
                NavigationLink {
                    if let api { CodexAgentIntegrationSettings(name: "exa", title: "Exa").environmentObject(api) }
                    else { ExaSettingsView() }
                } label: {
                    IntegrationCatalogRow(title: "Exa", detail: tr("Семантический поиск и тексты страниц", "Semantic search and page text", "Семантичний пошук і тексти сторінок"), symbol: "globe", tags: ["Exa", "api.exa.ai", "API"])
                }
                ForEach(ResearchProvider.all) { provider in
                    NavigationLink { ResearchSettings(provider: provider, api: api) } label: {
                        IntegrationCatalogRow(title: provider.title, detail: provider.detail, symbol: provider.symbol, tags: [provider.host, "API"])
                    }
                }
            case .images:
                NavigationLink {
                    if let api { CodexAgentIntegrationSettings(name: "openai", title: "OpenAI").environmentObject(api) }
                    else { OpenCodeImageToolsView() }
                } label: {
                    IntegrationCatalogRow(title: "OpenAI", detail: tr("Генерация изображений в проекте; можно скрыть предпросмотр.", "Generate project images; preview can be hidden.", "Генерація зображень у проєкті; можна приховати перегляд."), symbol: "photo.badge.plus", tags: ["OpenAI", "api.openai.com", "API"])
                }
                NavigationLink {
                    if let api { CodexAgentIntegrationSettings(name: "cloudflare", title: "Cloudflare").environmentObject(api) }
                    else { CloudflareSettingsView() }
                } label: {
                    IntegrationCatalogRow(title: "Cloudflare", detail: tr("Генерация изображений Workers AI.", "Generate images with Workers AI.", "Генерація зображень Workers AI."), symbol: "cloud", tags: ["Cloudflare", "api.cloudflare.com", "API"])
                }
                ForEach(ResearchProvider.images) { provider in
                    NavigationLink { ResearchSettings(provider: provider, api: api, image: true) } label: {
                        IntegrationCatalogRow(title: provider.title, detail: provider.detail, symbol: provider.symbol, tags: [provider.host, "API"])
                    }
                }
            case .development:
                NavigationLink {
                    if let api { BuildCenter(host: .codex(api), initialDirectory: directory) }
                    else { BuildCenter(host: .openCode) }
                } label: { BuildSettingsLabel() }
                NavigationLink { GitHubSettingsView() } label: {
                    IntegrationCatalogRow(title: "GitHub", detail: tr("Репозитории и сборки Actions.", "Repositories and Actions builds.", "Репозиторії та збірки Actions."), symbol: "arrow.triangle.branch", tags: ["GitHub", "api.github.com", "API"])
                }
                NavigationLink { CodemagicSettingsView() } label: {
                    IntegrationCatalogRow(title: "Codemagic", detail: tr("Облачный CI для приложений и IPA.", "Cloud CI for apps and IPAs.", "Хмарний CI для застосунків та IPA."), symbol: "hammer.fill", tags: ["Codemagic", "api.codemagic.io", "API"])
                }
                IntegrationCatalogRow(title: "xtool", detail: tr("Попросите агента в чате установить инструмент или собрать проект.", "Ask the agent in chat to install the tool or build the project.", "Попросіть агента в чаті встановити інструмент або зібрати проєкт."), symbol: "terminal", tags: ["Swift", tr("Сервер", "Server", "Сервер"), tr("Из чата", "From chat", "З чату")])
            }
        }
        .settingsSurface().navigationTitle(category.title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct ResearchSettings: View {
    let provider: ResearchProvider
    let api: CodexGateway?
    var image = false
    @EnvironmentObject private var store: AppStore
    @State private var key = ""
    @State private var connected = false
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                IntegrationCatalogRow(title: provider.title, detail: provider.detail, symbol: provider.symbol, tags: [provider.host, "API"])
                Link(destination: provider.docs) {
                    Label(tr("Документация и ключи", "Documentation and keys", "Документація та ключі"), systemImage: "arrow.up.right.square")
                }
            }
            Section {
                Label(connected ? tr("Подключено", "Connected", "Підключено") : tr("Не подключено", "Not connected", "Не підключено"), systemImage: connected ? "checkmark.circle.fill" : "key")
                HStack(spacing: 12) {
                    Image(systemName: "key.fill").foregroundStyle(AppTheme.accent).frame(width: 24)
                    SecureField("API key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Button {
                    let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    key = ""
                    update(secret)
                } label: {
                    Label(tr("Сохранить ключ", "Save key", "Зберегти ключ"), systemImage: "checkmark.seal").foregroundStyle(AppTheme.accent)
                }.disabled(saving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if connected {
                    Button(tr("Отключить", "Disconnect", "Відключити"), role: .destructive) { update(nil) }
                        .disabled(saving)
                }
                if saving { ProgressView() }
            }
            Section {
                Text(verbatim: image
                     ? tr("Ключ хранится на сервере. Агент отправляет промпт провайдеру и сохраняет новый PNG в проекте; hide скрывает только предпросмотр, вызовы могут быть платными.", "The key is stored on the server. The agent sends a prompt to the provider and saves a new PNG in the project; hide suppresses the preview only. Requests may be billed.", "Ключ зберігається на сервері. Агент надсилає промпт провайдеру та зберігає новий PNG у проєкті; hide приховує лише перегляд, виклики можуть бути платними.")
                     : tr("Ключ хранится на сервере. Провайдер получает поисковый запрос; использование может быть платным.", "The key is stored on the server. The provider receives the search query; usage may be billed.", "Ключ зберігається на сервері. Провайдер отримує пошуковий запит; використання може бути платним."))
                Text(verbatim: tr("Для Codex после изменения начните новый чат, а OpenCode требует Node.js.", "Start a new Codex chat after configuration; OpenCode requires Node.js.", "Для Codex після зміни почніть новий чат, а OpenCode потребує Node.js."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let failure { Text(verbatim: failure).foregroundStyle(.red) }
        }.settingsSurface().navigationTitle(provider.title)
        .task {
            do {
                if let api { connected = try await api.call("integration/status")[provider.id] as? Bool == true }
                else { connected = await store.openCodeResearchConnected(provider.id, image: image) }
            } catch { failure = L10n.error(error) }
        }
    }

    private func update(_ secret: String?) {
        saving = true
        failure = nil
        Task {
            defer { saving = false }
            do {
                if let api {
                    var args: CodexJSON = ["name": provider.id]
                    if let secret { args["key"] = secret }
                    connected = try await api.call(secret == nil ? "integration/delete" : "integration/save", args)[provider.id] as? Bool == true
                } else {
                    connected = try await store.configureOpenCodeResearch(provider: provider.id, key: secret, image: image)
                }
            } catch { failure = L10n.error(error) }
        }
    }
}

private struct OpenCodeMCPList: View {
    @EnvironmentObject private var store: AppStore
    @State private var entries: [MCPServerInfo] = []
    @State private var status = ""

    var body: some View {
        List {
            if entries.isEmpty { Text(verbatim: status).foregroundStyle(.secondary) }
            ForEach(entries) { entry in
                NavigationLink {
                    OpenCodeMCPDetail(entry: entry)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        PluginBadge(name: entry.title ?? entry.name, category: "MCP")
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: entry.title ?? entry.name).font(.body.weight(.semibold))
                            Text(verbatim: entry.isConnected ? tr("Инструмент подключён", "Tool connected", "Інструмент підключено") : tr("Инструмент не подключён", "Tool disconnected", "Інструмент не підключено")).font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: ["MCP", "OpenCode", entry.integrationID ?? entry.name].joined(separator: " · ")).font(.caption2).foregroundStyle(AppTheme.accent)
                        }
                    }
                }
            }
        }.settingsSurface().navigationTitle(tr("Плагины и инструменты", "Plugins & tools", "Плагіни та інструменти"))
            .navigationBarTitleDisplayMode(.inline)
            .task { await reload() }
            .refreshable { await reload() }
    }

    private func reload() async {
        status = tr("Загрузка…", "Loading…", "Завантаження…")
        do {
            entries = try await store.openCodeMCPEntries()
            status = tr("На сервере нет MCP-инструментов.", "No MCP tools on the server.", "На сервері немає MCP-інструментів.")
        } catch { status = L10n.error(error) }
    }
}

private struct OpenCodeMCPDetail: View {
    let entry: MCPServerInfo
    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    PluginBadge(name: entry.title ?? entry.name, category: "MCP", size: 64)
                    VStack(alignment: .leading) {
                        Text(verbatim: entry.title ?? entry.name).font(.title2.weight(.semibold))
                        Label(entry.isConnected ? tr("Подключён", "Connected", "Підключено") : tr("Не подключён", "Disconnected", "Не підключено"), systemImage: entry.isConnected ? "checkmark.circle" : "exclamationmark.circle").foregroundStyle(AppTheme.accent)
                    }
                }
                Text(verbatim: tr("Инструмент MCP в конфигурации вашего сервера OpenCode. Сервер не передал описание или автора.", "An MCP tool configured on your OpenCode server. The server did not provide a description or developer.", "Інструмент MCP в конфігурації вашого сервера OpenCode. Сервер не передав опис або автора."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                Label(entry.name, systemImage: "tag").foregroundStyle(AppTheme.accent)
                Label("MCP · OpenCode", systemImage: "server.rack").foregroundStyle(AppTheme.accent)
                if let id = entry.integrationID { Label(id, systemImage: "link").foregroundStyle(AppTheme.accent) }
                if let error = entry.status?.error { Text(verbatim: L10n.diagnostic(error)).font(.footnote).foregroundStyle(.secondary) }
            }
        }.settingsSurface().navigationTitle(entry.title ?? entry.name).navigationBarTitleDisplayMode(.inline)
    }
}
