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
    case accounts, voice, search, images, design, development, builds, mcp, cli, plugins
    var id: String { rawValue }

    var title: String {
        switch self {
        case .accounts: return tr("Аккаунты", "Accounts", "Акаунти")
        case .voice: return tr("Речь и голос", "Speech & voice", "Мовлення і голос")
        case .search: return tr("Веб-поиск и браузер", "Web search & browser", "Вебпошук і браузер")
        case .images: return tr("Изображения", "Images", "Зображення")
        case .design: return tr("Дизайн", "Design", "Дизайн")
        case .development: return tr("Разработка", "Development", "Розробка")
        case .builds: return tr("Сборка", "Builds", "Збірка")
        case .cli: return "CLI"
        case .mcp: return tr("Инструменты MCP", "MCP tools", "Інструменти MCP")
        case .plugins: return tr("GPT-плагины", "GPT plugins", "GPT-плагіни")
        }
    }

    var detail: String {
        switch self {
        case .accounts: return "Telegram"
        case .voice: return "TinyASR · Apple · Supertonic · Azure · ElevenLabs"
        case .search: return "Exa · Brave · Tavily · Perplexity · Firecrawl · Steel"
        case .images: return "OpenAI · Cloudflare · Stability AI · Recraft · Gemini · OpenRouter"
        case .design: return "Juice · Open UI"
        case .development: return "Context Mode · Graphify · Obsidian · Agent Skills · Context7"
        case .builds: return "GitHub · Codemagic · xtool"
        case .mcp: return tr("Единый каталог · нативные и сохранённые MCP", "Unified catalog · native and saved MCP", "Єдиний каталог · нативні й збережені MCP")
        case .cli: return "Blender · Shotcut · LibreOffice · Reverse API Engineer"
        case .plugins: return "GPT"
        }
    }

    var symbol: String {
        switch self {
        case .accounts: return "person.crop.circle"
        case .voice: return "mic.fill"
        case .search: return "magnifyingglass"
        case .images: return "photo.stack"
        case .design: return "paintbrush.pointed"
        case .development: return "chevron.left.forwardslash.chevron.right"
        case .builds: return "hammer"
        case .cli: return "terminal"
        case .mcp: return "puzzlepiece.extension"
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
    @EnvironmentObject private var store: AppStore
    @State private var search = ""

    private func title(_ category: IntegrationCategory) -> String {
        guard category == .plugins else { return category.title }
        return api == nil ? tr("Инструменты MCP", "MCP tools", "Інструменти MCP") : tr("GPT-плагины", "GPT plugins", "GPT-плагіни")
    }

    private func detail(_ category: IntegrationCategory) -> String {
        category == .plugins && api != nil ? tr("Пакеты · приложения аккаунта", "Packages · account apps", "Пакунки · застосунки облікового запису") : category.detail
    }

    var body: some View {
        let query = CatalogQuery(search)
        let categories = IntegrationCategory.allCases.filter {
            (api?.engineID == "codex" || $0 != .plugins)
                && query.matches([title($0), detail($0), $0.title, $0.rawValue] +
                    ($0 == .mcp ? ["Память агента", "Agent memory", "Пам’ять агента", "custom", "MCP Hub", "API"] : []))
        }
        let showOmniRoute = api == nil && store.isOpenCodeFree && query.matches(["OmniRoute", "OpenCode FREE", "routing", "маршрутизация", "модели"])
        List {
            CatalogSearchRow(text: $search, placeholder: L10n.text("Название или категория"))
            if categories.isEmpty && !showOmniRoute {
                Text("Ничего не найдено")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            if showOmniRoute {
                Section {
                    NavigationLink { OmniRouteSettingsView() } label: {
                        IntegrationCatalogRow(title: "OmniRoute",
                            detail: tr("Автоматический выбор модели", "Automatic model routing", "Автоматичний вибір моделі"),
                            symbol: "arrow.triangle.branch",
                            metadata: .init(address: "omniroute.online", hashtags: ["#api", "#free"]))
                    }
                }.listRowBackground(AppTheme.cardBackground)
            }
            Section {
                ForEach(categories) { category in
                    NavigationLink {
                        switch category {
                        case .accounts: AccountsSettingsView(api: api, directory: directory)
                        case .voice: VoiceSettingsView()
                        case .cli: CLIHubSettings(api: api, directory: directory)
                        case .mcp: AgentMemorySettings(api: api)
                        case .plugins:
                            if let api { CodexPlugins().environmentObject(api) }
                            else { AgentMemorySettings(api: nil) }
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
    @State private var confirmations: [String: IntegrationConfirmation] = [:]
    @State private var working: String?
    @State private var error: String?
    @State private var loading = false
    @StateObject private var dependency = IntegrationDependencyGate()

    var body: some View {
        List {
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            Section {
                switch category {
                case .accounts, .voice, .plugins, .mcp, .cli: EmptyView()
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
                    NavigationLink {
                        OpenUIReferenceSettings(api: api)
                    } label: {
                        IntegrationCatalogRow(title: "Open UI", detail: tr("Бесплатные референсы интерфейсов и анимаций.", "Free UI and interaction references.", "Безкоштовні референси інтерфейсів та анімацій."), symbol: "rectangle.on.rectangle.angled", metadata: .service("open-ui"))
                    }
                    service("Juice", detail: tr("Генерация дизайна экранов и страниц.", "Generate UI and page designs.", "Генерація дизайну екранів і сторінок."), symbol: "paintpalette.fill", id: "juice") {
                        if let api { CodexAgentIntegrationSettings(name: "juice", title: "Juice").environmentObject(api) }
                        else { JuiceSettingsView() }
                    }
                case .development:
                    NavigationLink {
                        ContextModeSettings(api: api, directory: directory)
                    } label: {
                        IntegrationCatalogRow(title: "Context Mode", detail: tr("Сокращает объём вывода инструментов в контексте агента.", "Reduces tool output in the agent context.", "Зменшує обсяг виводу інструментів у контексті агента."), symbol: "brain.head.profile", metadata: .service("context-mode"))
                    }
                    NavigationLink {
                        GraphifySettings(api: api, directory: directory)
                    } label: {
                        IntegrationCatalogRow(title: "Graphify", detail: tr("Граф архитектуры и связей кода проекта.", "Project code architecture and dependency graph.", "Граф архітектури та зв’язків коду проєкту."), symbol: "point.3.connected.trianglepath.dotted", metadata: .service("graphify"))
                    }
                    NavigationLink {
                        ObsidianSettings(api: api, directory: directory)
                    } label: {
                        IntegrationCatalogRow(title: "Obsidian", detail: tr("Встроен · проект как книга с оглавлением.", "Built in · project as a book with an index.", "Вбудований · проєкт як книга зі змістом."), symbol: "note.text", metadata: .service("obsidian"))
                    }
                    NavigationLink {
                        AgentSkillsSettings(api: api, directory: directory)
                    } label: {
                        IntegrationCatalogRow(title: "Agent Skills", detail: tr("29 навыков и методик, чтение по запросу.", "29 skills and reference workflows, read on demand.", "29 навичок і методик, читання за запитом."), symbol: "list.bullet.rectangle", metadata: .service("agent-skills"))
                    }
                    NavigationLink { Context7Settings(api: api) } label: {
                        IntegrationCatalogRow(title: "Context7", detail: tr("Документация библиотек через MCP.", "Library documentation via MCP.", "Документація бібліотек через MCP."), symbol: "books.vertical", metadata: .service("context7"))
                    }
                    NavigationLink { BrowserDevelopmentCLISettings(tool: .playwright, api: api, directory: directory) } label: {
                        IntegrationCatalogRow(title: "Playwright CLI", detail: tr("Инструменты тестового браузера.", "Test browser tools.", "Інструменти тестового браузера."), symbol: "terminal", metadata: .service("playwright-cli"))
                    }
                    NavigationLink { BrowserDevelopmentCLISettings(tool: .chrome, api: api, directory: directory) } label: {
                        IntegrationCatalogRow(title: "Chrome DevTools", detail: tr("Диагностика тестового браузера.", "Test browser diagnostics.", "Діагностика тестового браузера."), symbol: "wrench.and.screwdriver", metadata: .service("chrome-devtools"))
                    }
                case .builds:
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
        }
        .integrationSurface().navigationTitle(category.title).navigationBarTitleDisplayMode(.inline)
        // A sheet dismissal reloads activation state. Keep the List's row
        // geometry unchanged: a trailing ProgressView becomes a gray card
        // under the floating native tab bar on iOS 26.
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if loading { ProgressView().controlSize(.small) }
            }
        }
        .integrationDependencyCard(dependency)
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
        case "github": return .init(configured: github.isConnected, enabled: github.isConfigured)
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
            activation: Binding(get: { state(id).enabled }, set: { enabled in
                let ownsNodeWrapper = id == "openai" || ResearchProvider.all.contains { $0.id == id } || ResearchProvider.images.contains { $0.id == id }
                if enabled && api == nil && ownsNodeWrapper {
                    dependency.request(store: store, name: title) { change(id, enabled: true) }
                } else { change(id, enabled: enabled) }
            }),
            canToggle: value.configured && working == nil && !loading && !dependency.busy, busy: working == id,
            confirmation: value.enabled && value.connected != false ? confirmations[id] : nil,
            onClose: { Task { await reload() } }, destination: destination)
    }

    private func change(_ id: String, enabled: Bool) {
        guard state(id).configured && working == nil else { return }
        working = id
        confirmations[id] = nil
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
                await reload(clearError: false)
                // A local or server-confirmed enable is not proof of API authentication.
                let current = state(id)
                if enabled, self.error == nil, current.enabled, current.configured, current.connected != false {
                    confirmations[id] = .init(kind: current.connected == true ? .connected : .enabled)
                }
            } catch { self.error = L10n.error(error); await reload(clearError: false) }
        }
    }

    private func reload(clearError: Bool = true) async {
        guard category != .development && category != .builds else { return }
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
    @State private var confirmation: IntegrationConfirmation?
    @State private var saving = false
    @State private var failure: String?
    @State private var confirmBrowserUpdate = false
    @StateObject private var dependency = IntegrationDependencyGate()

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: provider.title, detail: provider.detail, symbol: provider.symbol, metadata: .service(provider.id), confirmation: connected ? confirmation : nil)
            }
            Section {
                IntegrationCredentialStatus(configured: connected)
                IntegrationCredentialField(text: $key, saved: connected, keychainService: provider.id)
                Button {
                    let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    if api == nil {
                        dependency.request(store: store, name: provider.title) { key = ""; update(secret) }
                    } else { key = ""; update(secret) }
                } label: {
                    IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.save, busy: saving)
                }.nativeStretchActionButton().tint(AppTheme.accent)
                    .disabled(saving || dependency.busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if connected {
                    if provider.id == "steel", api == nil {
                        Button { confirmBrowserUpdate = true } label: {
                            Label(tr("Обновить браузер", "Update browser", "Оновити браузер"), systemImage: "arrow.clockwise")
                        }.disabled(saving)
                    }
                    Button(tr("Отключить", "Disconnect", "Відключити"), role: .destructive) { update(nil) }
                        .disabled(saving)
                }
            } header: {
                Text(verbatim: tr("Подключение", "Connection", "Підключення"))
            } footer: {
                IntegrationCredentialHint(storage: .deviceAndServer, note: provider.id == "steel"
                    ? tr("Сессии браузера до пяти минут, могут расходовать платную квоту.", "Browser sessions last up to five minutes and may use paid quota.", "Сесії браузера до п’яти хвилин, можуть витрачати платну квоту.")
                    : image
                    ? tr("Промпт отправляется провайдеру; PNG сохраняется в проекте. Запросы могут быть платными.", "Prompts go to the provider; PNG is saved in the project. Requests may be billed.", "Промпт надсилається провайдеру; PNG зберігається в проєкті. Запити можуть бути платними.")
                    : tr("Поисковые запросы отправляются провайдеру; использование может быть платным.", "Search queries go to the provider; usage may be billed.", "Пошукові запити надсилаються провайдеру; використання може бути платним."))
            }
            Section {
                if provider.id == "steel" {
                    IntegrationDocumentationLink(title: tr("Создать ключ Steel", "Create Steel key", "Створити ключ Steel"), destination: URL(string: "https://app.steel.dev/settings/api-keys")!)
                }
                IntegrationDocumentationLink(title: tr("Документация и ключи", "Documentation and keys", "Документація та ключі"), destination: provider.docs)
            } header: {
                Text(verbatim: tr("Документация", "Documentation", "Документація"))
            } footer: {
                Text(verbatim: tr("После изменения может потребоваться новый чат. OpenCode требует Node.js.", "A new chat may be needed after changes. OpenCode requires Node.js.", "Після змін може знадобитися новий чат. OpenCode потребує Node.js."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let failure { Text(verbatim: failure).foregroundStyle(.red) }
        }.integrationSurface().navigationTitle(provider.title)
        .integrationDependencyCard(dependency)
        .confirmationDialog(tr("Обновить браузер", "Update browser", "Оновити браузер"),
                            isPresented: $confirmBrowserUpdate, titleVisibility: .visible) {
            Button(tr("Обновить", "Update", "Оновити")) {
                saving = true; failure = nil
                Task {
                    defer { saving = false }
                    do { connected = try await store.updateOpenCodeSteelTool(); confirmation = .init(kind:.connected) }
                    catch { failure = L10n.error(error) }
                }
            }
            Button(tr("Отмена", "Cancel", "Скасувати"), role:.cancel) {}
        } message: {
            Text(verbatim: tr("Завершите текущую сессию браузера перед обновлением. Ключ и настройки сохранятся.",
                "Finish the current browser session before updating. Your key and settings will be preserved.",
                "Завершіть поточну сесію браузера перед оновленням. Ключ і налаштування збережуться."))
        }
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
        confirmation = nil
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
                if secret != nil && connected { confirmation = .init(kind: api == nil ? .connected : .enabled) }
            } catch { failure = L10n.error(error) }
        }
    }
}

/// Exact public slug matching against the current OpenCode tool catalog. The
/// underlying server identifier is kept on device and never put in a receipt.
@MainActor
enum OpenedNamedOpenCodePluginLookup {
    struct Catalog {
        let entries: [MCPServerInfo]
        let activations: [String: IntegrationActivation]
    }

    static func isCatalogIntegration(_ name: String) -> Bool {
        let value = name.lowercased()
        return value == "opened_agent_memory" || value == "openedchat-exa" || value == "exa" || value == "opened_images" ||
            value.hasPrefix("opened_image_") || value.hasPrefix("opened_search_")
    }

    static func load(store: AppStore, requireConfig: Bool, includeManaged: Bool = false) async throws -> Catalog {
        func shown(_ name: String) -> Bool {
            // The internal catalog/approval broker is not a user-toggleable integration.
            // Installed first-party integrations can be shown read-only in the hub.
            name.lowercased() != "opened_agent_memory" && (includeManaged || !isCatalogIntegration(name))
        }
        var entries = try await store.openCodeMCPEntries().filter {
            shown($0.name) && ($0.integrationID.map(shown) ?? true)
        }
        let activations: [String: IntegrationActivation]
        if requireConfig { activations = try await store.catalogMCPActivations() }
        else { activations = (try? await store.catalogMCPActivations()) ?? [:] }
        for (name, state) in activations where state.configured && shown(name)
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
    @State private var confirmations: [String: IntegrationConfirmation] = [:]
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
                    confirmation: entry.isConnected ? confirmations[entry.name] : nil,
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
        confirmations[entry.name] = nil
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
                if enabled, entries.contains(where: { $0.name == entry.name && $0.isConnected }),
                   activations[entry.name]?.connected == true {
                    confirmations[entry.name] = .init(kind: .connected)
                }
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

struct OpenCodeMCPDetail: View {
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
    @EnvironmentObject private var store: AppStore
    let service: String
    let api: CodexGateway?
    let directory: String
    var plugin: String? = nil
    var onPluginMatched: ((OpenedMenuReceipt.State) -> Void)? = nil
    var onXtoolObserved: ((OpenedMenuReceipt.State) -> Void)? = nil

    @ViewBuilder var body: some View {
        switch service {
        case "telegram": TelegramAccountSettings(api: api, directory: directory, onObserved: onXtoolObserved)
        case "accounts": AccountsSettingsView(api: api, directory: directory)
        case "github": GitHubSettingsView()
        case "codemagic": CodemagicSettingsView()
        case "open-ui": OpenUIReferenceSettings(api: api)
        case "agent-skills": AgentSkillsSettings(api: api, directory: directory)
        case "egm-review":
            if let api, ["codex", "claude", "ensemble"].contains(api.engineID) { EGMIntegrationSettings(api: api) }
            else { AgentSkillsSettings(api: api, directory: directory) }
        case "context7": Context7Settings(api: api, onObserved: onXtoolObserved)
        case "playwright-cli": BrowserDevelopmentCLISettings(tool: .playwright, api: api, directory: directory, onObserved: onXtoolObserved)
        case "chrome-devtools": BrowserDevelopmentCLISettings(tool: .chrome, api: api, directory: directory, onObserved: onXtoolObserved)
        case "obsidian": ObsidianSettings(api: api, directory: directory, onObserved: onXtoolObserved)
        case "graphify": GraphifySettings(api: api, directory: directory, onObserved: onXtoolObserved)
        case "context-mode": ContextModeSettings(api: api, directory: directory, onObserved: onXtoolObserved)
        case "cli-hub": CLIHubSettings(api: api, directory: directory, requested: plugin, onObserved: onXtoolObserved)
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
        case "tinyasr": TinyASRVoiceSettings()
        case "apple-voice": AppleVoiceSettings()
        case "elevenlabs": ElevenLabsVoiceSettings()
        case "supertonic": SupertonicVoiceSettings()
        case "azure-speech": AzureSpeechVoiceSettings()
        case "assemblyai": TinyASRVoiceSettings() // Legacy menu card; transcription is now TinyASR only.
        case "voicestudio": VoiceStudioSettings()
        case "models":
            if let api { CodexModelsView().environmentObject(api) }
            else if store.isOpenCodeFree { OmniRouteProviderListView() }
            else { ModelsView() }
        case "integrations": IntegrationCatalogView(api: api, directory: directory)
        case "mcp": AgentMemorySettings(api: api)
        case "voice": VoiceSettingsView()
        case "plugins":
            if let api, api.engineID == "codex" {
                if let plugin { OpenedNamedPluginSettings(slug: plugin, api: api, onMatched: { onPluginMatched?($0) }) }
                else { CodexPlugins().environmentObject(api) }
            } else if api == nil {
                if let plugin { OpenCodeMCPList(requestedSlug: plugin, onMatched: onPluginMatched) }
                else { AgentMemorySettings(api: nil) }
            }
            else { Text(tr("Недоступно для этого движка", "Unavailable for this engine", "Недоступно для цього рушія")) }
        case "search", "images", "design", "development", "builds":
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
