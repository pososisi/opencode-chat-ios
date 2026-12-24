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
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let detail: String
    let symbol: String
    var metadata = IntegrationMetadata()
    var body: some View {
        let _ = paletteRevision
        HStack(alignment: .top, spacing: 12) {
            IntegrationBrandBadge(name: title, symbol: symbol)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title).font(.body.weight(.semibold)).foregroundStyle(AppTheme.primaryInk)
                Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                IntegrationMetadataLines(metadata: metadata)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 4).accessibilityElement(children: .combine)
    }
}

struct BuildSettingsLabel: View {
    var body: some View {
        IntegrationCatalogRow(title: L10n.text("Сборка приложений"),
                              detail: tr("Запуск CI и получение артефактов", "Run CI and retrieve artifacts", "Запуск CI та отримання артефактів"),
                              symbol: "hammer.fill", metadata: .init(hashtags: ["#api/token", "#ci/cd", "#ipa"]))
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
    case voice, search, images, design, development, mcp, memory, plugins
    var id: String { rawValue }

    var title: String {
        switch self {
        case .voice: return tr("Речь и голос", "Speech & voice", "Мовлення і голос")
        case .search: return tr("Веб-поиск и браузер", "Web search & browser", "Вебпошук і браузер")
        case .images: return tr("Изображения", "Images", "Зображення")
        case .design: return tr("Дизайн", "Design", "Дизайн")
        case .development: return tr("Разработка и сборка", "Development & builds", "Розробка і збірка")
        case .mcp: return tr("Инструменты MCP", "MCP tools", "Інструменти MCP")
        case .memory: return tr("Память агента", "Agent memory", "Пам’ять агента")
        case .plugins: return tr("GPT-плагины", "GPT plugins", "GPT-плагіни")
        }
    }

    var detail: String {
        switch self {
        case .voice: return "OpenAI · Groq · Speechmatics · Deepgram"
        case .search: return "Exa · Brave · Tavily · Perplexity · Firecrawl · Steel"
        case .images: return "OpenAI · Cloudflare · Stability AI · Recraft · Gemini · OpenRouter"
        case .design: return "Juice"
        case .development: return "GitHub · Codemagic · xtool"
        case .mcp: return tr("Подключённые и добавленные агентом", "Connected and agent-added", "Підключені й додані агентом")
        case .memory: return tr("API-ключи · собственные команды", "API keys · reusable commands", "API-ключі · власні команди")
        case .plugins: return "GPT"
        }
    }

    var symbol: String {
        switch self {
        case .voice: return "waveform"
        case .search: return "magnifyingglass"
        case .images: return "photo.stack"
        case .design: return "paintbrush.pointed"
        case .development: return "hammer"
        case .mcp: return "puzzlepiece.extension"
        case .memory: return "brain.head.profile"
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
                  docs: URL(string: "https://docs.firecrawl.dev/features/search")!),
            .init(id: "steel", title: "Steel", symbol: "safari", host: "api.steel.dev",
                  detail: tr("Реальный облачный браузер: страницы, клики, ввод и просмотр работы агента.", "Real cloud browser: navigation, clicks, typing and live agent viewing.", "Реальний хмарний браузер: сторінки, кліки, введення й перегляд роботи агента."),
                  docs: URL(string: "https://steel.dev/docs")!)
        ]
    }
}

private struct IntegrationCatalogView: View {
    let api: CodexGateway?
    let directory: String
    @State private var search = ""

    private func title(_ category: IntegrationCategory) -> String {
        guard category == .plugins else { return category.title }
        return api == nil ? tr("Инструменты MCP", "MCP tools", "Інструменти MCP") : tr("GPT-плагины", "GPT plugins", "GPT-плагіни")
    }

    private func detail(_ category: IntegrationCategory) -> String {
        category == .plugins && api != nil ? tr("Пакеты · приложения · MCP", "Packages · apps · MCP", "Пакунки · застосунки · MCP") : category.detail
    }

    var body: some View {
        let query = CatalogQuery(search)
        let categories = IntegrationCategory.allCases.filter {
            (api?.engineID == "codex" || $0 != .plugins)
                && query.matches([title($0), detail($0), $0.title, $0.rawValue])
        }
        List {
            CatalogSearchRow(text: $search, placeholder: L10n.text("Название или категория"))
            if categories.isEmpty {
                Text("Ничего не найдено")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            Section {
                ForEach(categories) { category in
                    NavigationLink {
                        switch category {
                        case .voice: VoiceSettingsView()
                        case .mcp: AgentMemorySettings(api: api, mcpOnly: true)
                        case .memory: AgentMemorySettings(api: api)
                        case .plugins:
                            if let api { CodexPlugins().environmentObject(api) }
                            else { OpenCodeMCPList() }
                        default: IntegrationCategoryView(category: category, api: api, directory: directory)
                        }
                    } label: {
                        IntegrationCatalogRow(title: title(category), detail: detail(category),
                                              symbol: category.symbol)
                    }
                }
            }
        }
        .settingsSurface()
        .tint(AppTheme.accent)
        .navigationTitle(L10n.text("Интеграции"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .scrollDismissesKeyboard(.interactively)
    }
}

private struct IntegrationCategoryView: View {
    let category: IntegrationCategory
    let api: CodexGateway?
    let directory: String
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared
    @State private var states: [String: IntegrationActivation] = [:]
    @State private var working: String?
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        List {
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            Section {
                switch category {
                case .voice, .plugins, .mcp, .memory: EmptyView()
                case .search:
                    service("Exa", detail: tr("Семантический поиск и тексты страниц", "Semantic search and page text", "Семантичний пошук і тексти сторінок"), symbol: "globe", id: "exa") {
                        if let api { CodexAgentIntegrationSettings(name: "exa", title: "Exa").environmentObject(api) }
                        else { ExaSettingsView() }
                    }
                    ForEach(ResearchProvider.all) { provider in
                        service(provider.title, detail: provider.detail, symbol: provider.symbol, id: provider.id) {
                            ResearchSettings(provider: provider, api: api)
                        }
                    }
                case .images:
                    service("OpenAI", detail: tr("Генерация изображений в проекте; можно скрыть предпросмотр.", "Generate project images; preview can be hidden.", "Генерація зображень у проєкті; можна приховати перегляд."), symbol: "photo.badge.plus", id: "openai") {
                        if let api { CodexAgentIntegrationSettings(name: "openai", title: "OpenAI").environmentObject(api) }
                        else { OpenCodeImageToolsView() }
                    }
                    service("Cloudflare", detail: tr("Генерация изображений Workers AI.", "Generate images with Workers AI.", "Генерація зображень Workers AI."), symbol: "cloud", id: "cloudflare") {
                        if let api { CodexAgentIntegrationSettings(name: "cloudflare", title: "Cloudflare").environmentObject(api) }
                        else { CloudflareSettingsView() }
                    }
                    ForEach(ResearchProvider.images) { provider in
                        service(provider.title, detail: provider.detail, symbol: provider.symbol, id: provider.id) {
                            ResearchSettings(provider: provider, api: api, image: true)
                        }
                    }
                case .design:
                    service("Juice", detail: tr("Генерация дизайна экранов и страниц.", "Generate UI and page designs.", "Генерація дизайну екранів і сторінок."), symbol: "paintpalette.fill", id: "juice") {
                        if let api { CodexAgentIntegrationSettings(name: "juice", title: "Juice").environmentObject(api) }
                        else { JuiceSettingsView() }
                    }
                case .development:
                    service("GitHub", detail: tr("Репозитории и сборки Actions.", "Repositories and Actions builds.", "Репозиторії та збірки Actions."), symbol: "arrow.triangle.branch", id: "github") {
                        GitHubSettingsView()
                    }
                    service("Codemagic", detail: tr("Облачный CI для приложений и IPA.", "Cloud CI for apps and IPAs.", "Хмарний CI для застосунків та IPA."), symbol: "hammer.fill", id: "codemagic") {
                        CodemagicSettingsView()
                    }
                    // Installation is intentional here or through the chat card. Build actions stay in chat.
                    NavigationLink {
                        XtoolSettingsView(host: api.map { BuildHost.codex($0) } ?? .openCode, directory: directory)
                    } label: {
                        IntegrationCatalogRow(title: "xtool", detail: tr("Установка и проверка инструментов iOS на сервере.", "Install and check iOS tools on the server.", "Встановлення й перевірка інструментів iOS на сервері."), symbol: "terminal", metadata: .service("xtool"))
                    }
                }
            }
            if loading { ProgressView().frame(maxWidth: .infinity) }
        }
        .integrationSurface().navigationTitle(category.title).navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func mcpName(_ id: String) -> String {
        if id == "exa" { return "openedchat-exa" }
        if id == "openai" { return "opened_images" }
        return (category == .images ? "opened_image_" : "opened_search_") + id
    }

    private func state(_ id: String) -> IntegrationActivation {
        switch id {
        case "github": return .init(configured: github.isConnected, enabled: github.isConnected && github.integrationEnabled)
        case "codemagic": return .init(configured: codemagic.isConnected, enabled: codemagic.isConnected && codemagic.integrationEnabled)
        case "cloudflare" where api == nil: return .init(configured: store.cloudflareConnected, enabled: store.cloudflareConnected && store.cloudflareIntegrationEnabled)
        case "juice" where api == nil: return .init(configured: store.juiceConnected, enabled: store.juiceConnected && store.juiceIntegrationEnabled)
        default: return states[api == nil ? mcpName(id) : id] ?? .unavailable
        }
    }

    private func service<Destination: View>(_ title: String, detail: String, symbol: String, id: String, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        let value = state(id)
        let description = value.configured && value.enabled && value.connected == false
            ? detail + " · " + tr("Нет соединения", "Not connected", "Немає з’єднання") : detail
        return IntegrationServiceRow(title: title, detail: description, symbol: symbol, metadata: .service(id),
            activation: Binding(get: { state(id).enabled }, set: { enabled in change(id, enabled: enabled) }),
            canToggle: value.configured && working == nil && !loading, busy: working == id,
            onClose: { Task { await reload() } }, destination: destination)
    }

    private func change(_ id: String, enabled: Bool) {
        guard state(id).configured && working == nil else { return }
        working = id
        error = nil
        Task {
            defer { working = nil }
            do {
                switch id {
                case "github": github.integrationEnabled = enabled
                case "codemagic": codemagic.integrationEnabled = enabled
                case "cloudflare" where api == nil:
                    store.cloudflareIntegrationEnabled = enabled
                    await store.syncCloudflareInstructions()
                case "juice" where api == nil:
                    store.juiceIntegrationEnabled = enabled
                    await store.syncJuiceInstructions()
                default:
                    if let api { _ = try await api.call("integration/toggle", ["name": id, "enabled": enabled]) }
                    else { try await store.setCatalogMCPEnabled(mcpName(id), enabled: enabled) }
                }
            } catch { self.error = L10n.error(error) }
            await reload(clearError: false)
        }
    }

    private func reload(clearError: Bool = true) async {
        guard category != .development else { return }
        if api == nil && category == .design { return }
        guard !loading else { return }
        loading = true
        if clearError { error = nil }
        defer { loading = false }
        do {
            if let api {
                let result = try await api.call("integration/configuration")
                states = result.reduce(into: [:]) { values, item in
                    if let fields = item.value as? CodexJSON {
                        values[item.key] = .init(configured: fields["configured"] as? Bool == true,
                            enabled: fields["enabled"] as? Bool == true)
                    }
                }
            } else {
                states = try await store.catalogMCPActivations()
            }
        } catch {
            states = [:]
            if self.error == nil { self.error = L10n.error(error) }
        }
    }
}

private struct ResearchSettings: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let provider: ResearchProvider
    let api: CodexGateway?
    var image = false
    @EnvironmentObject private var store: AppStore
    @State private var key = ""
    @State private var connected = false
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        let _ = paletteRevision
        Form {
            Section {
                IntegrationDetailHeader(title: provider.title, detail: provider.detail, symbol: provider.symbol, metadata: .service(provider.id))
            }
            Section {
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
                if provider.id == "steel" {
                    Link(destination: URL(string: "https://app.steel.dev/settings/api-keys")!) {
                        Label(tr("Создать ключ Steel", "Create Steel key", "Створити ключ Steel"), systemImage: "key.horizontal")
                    }
                    Text(verbatim: tr("Используйте ключ проекта Steel. Агент управляет отдельным браузером; в чате можно наблюдать за ним. Сессия ограничена пятью минутами и может расходовать платную квоту. Ключ хранится на сервере.", "Use a Steel project key. The agent controls an isolated browser with live viewing in chat. Sessions are limited to five minutes and can use paid quota. The key stays on the server.", "Використовуйте ключ проєкту Steel. Агент керує окремим браузером із переглядом у чаті. Сесія обмежена п’ятьма хвилинами й може витрачати платну квоту. Ключ зберігається на сервері."))
                } else {
                Text(verbatim: image
                     ? tr("Ключ хранится на сервере. Агент отправляет промпт провайдеру и сохраняет новый PNG в проекте; hide скрывает только предпросмотр, вызовы могут быть платными.", "The key is stored on the server. The agent sends a prompt to the provider and saves a new PNG in the project; hide suppresses the preview only. Requests may be billed.", "Ключ зберігається на сервері. Агент надсилає промпт провайдеру та зберігає новий PNG у проєкті; hide приховує лише перегляд, виклики можуть бути платними.")
                     : tr("Ключ хранится на сервере. Провайдер получает поисковый запрос; использование может быть платным.", "The key is stored on the server. The provider receives the search query; usage may be billed.", "Ключ зберігається на сервері. Провайдер отримує пошуковий запит; використання може бути платним."))
                }
                Text(verbatim: tr("Для Codex после изменения начните новый чат, а OpenCode требует Node.js.", "Start a new Codex chat after configuration; OpenCode requires Node.js.", "Для Codex після зміни почніть новий чат, а OpenCode потребує Node.js."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let failure { Text(verbatim: failure).foregroundStyle(.red) }
        }.integrationSurface().navigationTitle(provider.title)
        .task {
            do {
                if let api {
                    let state = try await api.call("integration/configuration")[provider.id] as? CodexJSON
                    connected = state?["configured"] as? Bool == true
                } else {
                    let state = try await store.catalogMCPActivations()[(image ? "opened_image_" : "opened_search_") + provider.id]
                    connected = state?.configured == true
                }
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

/// Exact public slug matching against the current OpenCode tool catalog. The
/// underlying server identifier is kept on device and never put in a receipt.
@MainActor
enum OpenedNamedOpenCodePluginLookup {
    fileprivate struct Catalog {
        let entries: [MCPServerInfo]
        let activations: [String: IntegrationActivation]
    }

    fileprivate static func isCatalogIntegration(_ name: String) -> Bool {
        let value = name.lowercased()
        return value == "opened_agent_memory" || value == "openedchat-exa" || value == "exa" || value == "opened_images" ||
            value.hasPrefix("opened_image_") || value.hasPrefix("opened_search_")
    }

    fileprivate static func load(store: AppStore, requireConfig: Bool) async throws -> Catalog {
        var entries = try await store.openCodeMCPEntries().filter {
            !isCatalogIntegration($0.name) && !($0.integrationID.map(isCatalogIntegration) ?? false)
        }
        let activations: [String: IntegrationActivation]
        if requireConfig { activations = try await store.catalogMCPActivations() }
        else { activations = (try? await store.catalogMCPActivations()) ?? [:] }
        for (name, state) in activations where state.configured && !isCatalogIntegration(name)
            && !entries.contains(where: { $0.name == name }) {
            entries.append(MCPServerInfo(name: name,
                status: MCPServerStatus(status: state.enabled ? "disconnected" : "disabled", error: nil),
                title: nil, integrationID: nil))
        }
        return Catalog(entries: entries, activations: activations)
    }

    fileprivate static func match(_ slug: String, in catalog: Catalog) -> MCPServerInfo? {
        guard OpenedMenuRequest.validPluginSlug(slug) else { return nil }
        // Match exactly one existing name or title. Never accept URLs,
        // integration IDs, fuzzy matching or supplied configuration paths.
        let candidates = catalog.entries.map { (name: $0.name, title: $0.title) }
        guard let index = OpenedMenuRequest.exactPluginMatchIndex(slug, candidates: candidates) else { return nil }
        return catalog.entries[index]
    }

    fileprivate static func state(_ entry: MCPServerInfo, in catalog: Catalog) -> OpenedMenuReceipt.State {
        let activation = catalog.activations[entry.name]
        if activation?.configured == true && activation?.enabled == false || entry.status?.status == "disabled" {
            return .disabled
        }
        if entry.isConnected { return .verified }
        if activation?.enabled == true { return .enabled }
        return .installed
    }

    static func state(_ slug: String, store: AppStore) async -> OpenedMenuReceipt.State? {
        guard let catalog = try? await load(store: store, requireConfig: true),
              let entry = match(slug, in: catalog) else { return nil }
        return state(entry, in: catalog)
    }
}

struct OpenCodeMCPList: View {
    var requestedSlug: String? = nil
    var onMatched: ((OpenedMenuReceipt.State) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var entries: [MCPServerInfo] = []
    @State private var activations: [String: IntegrationActivation] = [:]
    @State private var changing: String?
    @State private var status = ""
    @State private var confirmChange = false
    @State private var pendingChange: MCPServerInfo?
    @State private var pendingEnabled = false

    var body: some View {
        List {
            Text(verbatim: tr("Попросите агента подключить MCP-инструмент", "Ask the agent to connect an MCP tool", "Попросіть агента підключити MCP-інструмент"))
                .foregroundStyle(.secondary).listRowBackground(AppTheme.cardBackground)
            if entries.isEmpty || changing == nil && !status.isEmpty && status != tr("На сервере нет MCP-инструментов.", "No MCP tools on the server.", "На сервері немає MCP-інструментів.") {
                Text(verbatim: status).foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                let activation = activations[entry.name]
                IntegrationServiceRow(title: entry.title ?? entry.name,
                    detail: entry.isConnected ? tr("Инструмент подключён", "Tool connected", "Інструмент підключено") : tr("Инструмент не подключён", "Tool disconnected", "Інструмент не підключено"),
                    symbol: PluginBadge(name: entry.title ?? entry.name, category: "MCP").symbol,
                    metadata: .init(hashtags: ["#mcp"]),
                    activation: Binding(get: { activation?.enabled ?? entry.isConnected },
                        set: { enabled in change(entry, enabled: enabled) }),
                    canToggle: activation?.configured == true && changing == nil, busy: changing == entry.name,
                    colorOverride: IntegrationBrand.fallback(entry.title ?? entry.name) ?? PluginBadge(name: entry.title ?? entry.name, category: "MCP").color,
                    onClose: { Task { await reload() } }) {
                        OpenCodeMCPDetail(entry: entry)
                    }
            }
        }.integrationSurface().navigationTitle(tr("Инструменты MCP", "MCP tools", "Інструменти MCP"))
            .navigationBarTitleDisplayMode(.inline)
            .task { await reload() }
            .refreshable { await reload() }
            .alert(tr("Изменить состояние инструмента?", "Change tool activation?", "Змінити стан інструмента?"), isPresented: $confirmChange) {
                Button(pendingEnabled ? tr("Включить", "Enable", "Увімкнути") : tr("Выключить", "Disable", "Вимкнути")) {
                    if let entry = pendingChange { applyChange(entry, enabled: pendingEnabled) }
                    pendingChange = nil
                }
                Button(tr("Отмена", "Cancel", "Скасувати"), role: .cancel) { pendingChange = nil }
            }
    }

    private func change(_ entry: MCPServerInfo, enabled: Bool) {
        guard changing == nil else { return }
        if requestedSlug != nil {
            pendingChange = entry
            pendingEnabled = enabled
            confirmChange = true
        } else { applyChange(entry, enabled: enabled) }
    }

    private func applyChange(_ entry: MCPServerInfo, enabled: Bool) {
        guard changing == nil else { return }
        changing = entry.name
        Task {
            defer { changing = nil }
            do {
                if let slug = requestedSlug {
                    let catalog = try await OpenedNamedOpenCodePluginLookup.load(store: store, requireConfig: true)
                    guard let matched = OpenedNamedOpenCodePluginLookup.match(slug, in: catalog),
                          matched.name == entry.name, catalog.activations[matched.name]?.configured == true else {
                        status = tr("Инструмент изменился или недоступен. Обновите.", "Tool changed or is unavailable. Refresh first.", "Інструмент змінився або недоступний. Оновіть.")
                        return
                    }
                }
                try await store.setCatalogMCPEnabled(entry.name, enabled: enabled)
                await reload()
            } catch { status = L10n.error(error) }
        }
    }

    private func reload() async {
        status = tr("Загрузка…", "Loading…", "Завантаження…")
        do {
            let catalog = try await OpenedNamedOpenCodePluginLookup.load(store: store, requireConfig: requestedSlug != nil)
            activations = catalog.activations
            if let slug = requestedSlug {
                if let entry = OpenedNamedOpenCodePluginLookup.match(slug, in: catalog) {
                    entries = [entry]
                    status = ""
                    onMatched?(OpenedNamedOpenCodePluginLookup.state(entry, in: catalog))
                } else {
                    entries = []
                    status = tr("Точный инструмент не найден или неоднозначен.", "Exact tool not found or ambiguous.", "Точний інструмент не знайдено або неоднозначний.")
                }
            } else {
                entries = catalog.entries
                status = tr("На сервере нет MCP-инструментов.", "No MCP tools on the server.", "На сервері немає MCP-інструментів.")
            }
        } catch {
            if requestedSlug != nil { entries = []; activations = [:] }
            status = L10n.error(error)
        }
    }
}

private struct OpenCodeMCPDetail: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let entry: MCPServerInfo
    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: entry.title ?? entry.name,
                    detail: tr("Инструмент MCP в конфигурации вашего сервера OpenCode. Сервер не передал описание или автора.", "An MCP tool configured on your OpenCode server. The server did not provide a description or developer.", "Інструмент MCP в конфігурації вашого сервера OpenCode. Сервер не передав опис або автора."),
                    symbol: PluginBadge(name: entry.title ?? entry.name, category: "MCP").symbol,
                    metadata: .init(hashtags: ["#mcp"]),
                    status: entry.isConnected ? tr("Подключён", "Connected", "Підключено") : tr("Не подключён", "Disconnected", "Не підключено"),
                    colorOverride: PluginBadge(name: entry.title ?? entry.name, category: "MCP").color)
            }
            Section {
                Label(entry.name, systemImage: "tag").foregroundStyle(AppTheme.accent)
                Label("MCP · OpenCode", systemImage: "server.rack").foregroundStyle(AppTheme.accent)
                if let id = entry.integrationID { Label(id, systemImage: "link").foregroundStyle(AppTheme.accent) }
                if let error = entry.status?.error { Text(verbatim: L10n.diagnostic(error)).font(.footnote).foregroundStyle(.secondary) }
            }
        }.integrationSurface().navigationTitle(entry.title ?? entry.name).navigationBarTitleDisplayMode(.inline)
    }
}

/// Uses the same real settings destinations as the integration catalog.
struct OpenedMenuDestination: View {
    let service: String
    let api: CodexGateway?
    let directory: String
    var plugin: String? = nil
    var onPluginMatched: ((OpenedMenuReceipt.State) -> Void)? = nil
    var onXtoolObserved: ((OpenedMenuReceipt.State) -> Void)? = nil

    @ViewBuilder var body: some View {
        switch service {
        case "github": GitHubSettingsView()
        case "codemagic": CodemagicSettingsView()
        case "xtool": XtoolSettingsView(host: api.map { BuildHost.codex($0) } ?? .openCode, directory: directory, onObserved: onXtoolObserved)
        case "exa":
            if let api { CodexAgentIntegrationSettings(name: "exa", title: "Exa").environmentObject(api) }
            else { ExaSettingsView() }
        case "openai":
            if let api { CodexAgentIntegrationSettings(name: "openai", title: "OpenAI").environmentObject(api) }
            else { OpenCodeImageToolsView() }
        case "cloudflare":
            if let api { CodexAgentIntegrationSettings(name: "cloudflare", title: "Cloudflare").environmentObject(api) }
            else { CloudflareSettingsView() }
        case "juice":
            if let api { CodexAgentIntegrationSettings(name: "juice", title: "Juice").environmentObject(api) }
            else { JuiceSettingsView() }
        case "openai-voice": OpenAIVoiceSettings()
        case "groq": GroqSettingsView()
        case "speechmatics": SpeechmaticsSettingsView()
        case "deepgram": DeepgramSettingsView()
        case "models":
            if let api { CodexModelsView().environmentObject(api) }
            else { ModelsView() }
        case "integrations": IntegrationCatalogView(api: api, directory: directory)
        case "voice": VoiceSettingsView()
        case "plugins":
            if let api, api.engineID == "codex" {
                if let plugin { OpenedNamedPluginSettings(slug: plugin, api: api, onMatched: { onPluginMatched?($0) }) }
                else { CodexPlugins().environmentObject(api) }
            } else if api == nil {
                OpenCodeMCPList(requestedSlug: plugin, onMatched: onPluginMatched)
            }
            else { Text(tr("Недоступно для этого движка", "Unavailable for this engine", "Недоступно для цього рушія")) }
        case "search", "images", "design", "development":
            if let category = IntegrationCategory(rawValue: service) {
                IntegrationCategoryView(category: category, api: api, directory: directory)
            }
        default:
            if let provider = ResearchProvider.all.first(where: { $0.id == service }) {
                ResearchSettings(provider: provider, api: api)
            } else if let provider = ResearchProvider.images.first(where: { $0.id == service }) {
                ResearchSettings(provider: provider, api: api, image: true)
            }
        }
    }
}
