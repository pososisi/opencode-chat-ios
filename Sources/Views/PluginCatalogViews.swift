import SwiftUI

// OpenAI documents this exact universal directory for ChatGPT and Codex:
// https://developers.openai.com/plugins/quickstart
// Web install does not guarantee deployment on the attached Codex host.
private struct OfficialPluginDirectoryLink: View {
    @Environment(\.paletteRevision) private var paletteRevision
    var body: some View {
        let _ = paletteRevision
        Link(destination: URL(string: "https://chatgpt.com/plugins")!) {
            Label(pt("Открыть каталог GPT", "Browse GPT plugins", "Відкрити каталог GPT"),
                  systemImage: "arrow.up.right.square")
                .foregroundStyle(AppTheme.accent)
        }
    }
}

private func pt(_ ru: String, _ en: String, _ uk: String) -> String {
    CatalogLanguage.text(ru, en, uk)
}

struct PluginBadge: View {
    let name: String
    let category: String
    var brandColor = ""
    var size: CGFloat = 46

    private var seed: Int {
        name.utf8.reduce(0) { ($0 * 31 + Int($1)) % 65521 }
    }

    var color: Color {
        let hex = brandColor.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if hex.count == 6, let n = UInt32(hex, radix: 16) {
            return Color(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
        }
        return Color(hue: Double(seed % 360) / 360, saturation: 0.72, brightness: 0.76)
    }

    var symbol: String {
        let value = (name + " " + category).lowercased()
        let mapping: [([String], String)] = [
            (["git", "code", "developer"], "chevron.left.forwardslash.chevron.right"),
            (["figma", "design", "canva"], "paintbrush.pointed.fill"),
            (["image", "photo"], "photo.fill"), (["video", "sora"], "play.rectangle.fill"),
            (["mail", "outlook"], "envelope.fill"), (["calendar", "schedule"], "calendar"),
            (["search", "research"], "magnifyingglass"), (["drive", "storage", "file"], "folder.fill"),
            (["finance", "sheet", "chart"], "chart.bar.fill"), (["voice", "audio"], "waveform"),
            (["slack", "teams", "chat"], "bubble.left.and.bubble.right.fill"),
            (["notion", "document", "office"], "doc.text.fill")
        ]
        return mapping.first(where: { pair in pair.0.contains(where: { value.contains($0) }) })?.1 ?? "puzzlepiece.extension.fill"
    }

    private var initials: String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        let letters = words.prefix(2).compactMap(\.first).map { String($0) }.joined()
        return letters.isEmpty ? "?" : (letters.count == 1 ? String(name.prefix(2)) : letters).uppercased()
    }

    var body: some View {
        IntegrationBrandBadge(name: name, symbol: symbol, colorOverride: color, size: size)
    }
}

private struct CatalogPlugin: Identifiable {
    let key: String
    let pluginID: String
    let name: String
    let displayName: String
    let description: String
    let fullDescription: String
    let developer: String
    let category: String
    let marketplace: String
    let source: String
    let brandColor: String
    let version: String
    let capabilities: [String]
    let keywords: [String]
    let installed: Bool
    let enabled: Bool
    let available: Bool
    let canInstall: Bool
    let canUninstall: Bool
    let canToggle: Bool
    let requiresInterstitial: Bool
    let authPolicy: String
    let disabledReason: String

    var id: String { key }
    var title: String { displayName.isEmpty ? name : displayName }
    var about: String { description.isEmpty ? pt("Описание не предоставлено", "No description provided", "Опис не надано") : description }
    var status: String {
        if enabled && installed { return pt("Включён", "Enabled", "Увімкнено") }
        if installed { return pt("Установлен", "Installed", "Встановлено") }
        return available ? pt("Доступен", "Available", "Доступно") : pt("Недоступен", "Unavailable", "Недоступно")
    }
    var metadata: IntegrationMetadata {
        let normalized = category.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
        var tags = ["#plugin"]
        if !normalized.isEmpty && normalized.count <= 40 && normalized != "plugin" { tags.append("#" + normalized) }
        return .init(hashtags: tags)
    }

    init?(_ raw: CodexJSON) {
        guard let key = raw["key"] as? String, let name = raw["name"] as? String else { return nil }
        self.key = key
        self.pluginID = raw["id"] as? String ?? key
        self.name = name
        func string(_ key: String) -> String { raw[key] as? String ?? "" }
        displayName = string("displayName")
        description = string("description")
        fullDescription = string("fullDescription")
        developer = string("developer")
        category = string("category")
        marketplace = string("marketplace")
        source = string("source")
        brandColor = string("brandColor")
        version = string("version")
        capabilities = raw["capabilities"] as? [String] ?? []
        keywords = raw["keywords"] as? [String] ?? []
        installed = raw["installed"] as? Bool == true
        enabled = raw["enabled"] as? Bool == true
        available = raw["available"] as? Bool == true
        canInstall = raw["canInstall"] as? Bool == true
        canUninstall = raw["canUninstall"] as? Bool == true
        canToggle = raw["canToggle"] as? Bool == true
        requiresInterstitial = raw["requiresInterstitial"] as? Bool == true
        authPolicy = string("authPolicy")
        disabledReason = string("disabledReason")
    }
}

private func verifiedAppLink(_ raw: Any?) -> URL? {
    guard let value = raw as? String, let c = URLComponents(string: value),
          c.scheme == "https", c.host == "chatgpt.com", c.port == nil || c.port == 443,
          c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
          c.path.range(of: "^/apps/[A-Za-z0-9_-]+/[A-Za-z0-9_-]+/?$", options: .regularExpression) != nil else { return nil }
    return c.url
}

private struct PluginAuthorizationApp: Identifiable {
    let id: String
    let name: String
    let link: URL?
    let accessible: Bool?
    let callable: Bool
    let verified: Bool
    init?(_ raw: CodexJSON) {
        guard let id = raw["id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        let name = raw["name"] as? String ?? ""
        self.name = name.isEmpty || name == id || name.hasPrefix("asdk_app_") ? "" : name
        link = verifiedAppLink(raw["installUrl"])
        accessible = raw["accessible"] as? Bool
        callable = raw["callable"] as? Bool == true
        verified = raw["verified"] as? Bool == true
    }
}

private struct NativeCodexApp: Identifiable {
    let id: String
    let name: String
    let accessible: Bool?
    let installURL: URL?
    let enabled: Bool
    let installed: Bool
    let callable: Bool
    let verified: Bool

    init?(_ raw: CodexJSON) {
        guard let id = raw["id"] as? String, let name = raw["name"] as? String else { return nil }
        self.id = id
        self.name = name.hasPrefix("asdk_app_") ? pt("Приложение", "App", "Застосунок") : name
        installURL = verifiedAppLink(raw["installUrl"])
        accessible = raw["accessible"] as? Bool
        enabled = raw["enabled"] as? Bool == true
        installed = raw["installed"] as? Bool == true
        callable = raw["callable"] as? Bool == true
        verified = raw["verified"] as? Bool == true
    }

    var status: String {
        if !enabled { return pt("Выключено", "Disabled", "Вимкнено") }
        if callable && verified { return pt("Инструменты доступны в Codex", "Tools available in Codex", "Інструменти доступні в Codex") }
        if verified { return pt("Нет доступных инструментов", "No callable tools", "Немає доступних інструментів") }
        if accessible == true { return pt("Аккаунт имеет доступ · инструменты не проверены", "Account has access · tools unverified", "Обліковий запис має доступ · інструменти не перевірено") }
        if accessible == false { return pt("Требуется подключение", "Connection required", "Потрібне підключення") }
        return pt("Доступ не проверен", "Access unverified", "Доступ не перевірено")
    }
}

struct NativeCodexMCP: Identifiable {
    let name: String
    let pluginID: String
    let auth: String
    let runtime: String?
    let toolCount: Int
    let discoveryFailed: Bool
    let canLogin: Bool
    var id: String { name + "|" + pluginID }

    init?(_ raw: CodexJSON) {
        guard let name = raw["name"] as? String else { return nil }
        self.name = name
        pluginID = raw["pluginId"] as? String ?? ""
        auth = raw["auth"] as? String ?? "unknown"
        runtime = raw["runtime"] as? String
        toolCount = raw["toolCount"] as? Int ?? 0
        discoveryFailed = raw["discoveryFailed"] as? Bool == true
        canLogin = raw["canLogin"] as? Bool == true
    }

    var status: String {
        if auth == "notLoggedIn" || runtime == "authenticationRequired" { return pt("Требуется авторизация", "Authentication required", "Потрібна авторизація") }
        if runtime == "disabled" { return pt("Выключен", "Disabled", "Вимкнено") }
        if discoveryFailed || runtime == "failed" || runtime == "cancelled" { return pt("Не удалось проверить инструменты", "Tool discovery failed", "Не вдалося перевірити інструменти") }
        if toolCount > 0 { return pt("Найдено инструментов: ", "Tools discovered: ", "Знайдено інструментів: ") + String(toolCount) }
        return pt("Инструменты не обнаружены", "No tools discovered", "Інструменти не виявлено")
    }
}

private let nativeCodexUpgradeCommand = #"OPENED_CODEX_UPDATE=1 bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/codex-setup.sh)" -- restart"#

struct CodexPlugins: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var api: CodexGateway
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var pendingAppAuth = Set<String>()
    @State private var appConfirmations: [String: IntegrationConfirmation] = [:]
    @State private var local: [CatalogPlugin] = []
    @State private var remote: [CatalogPlugin] = []
    @State private var localState = "loading"
    @State private var remoteState = "loading"
    @State private var apps: [NativeCodexApp] = []
    @State private var appState = "loading"
    @State private var runtimeState = "loading"
    @State private var appWarning = false
    @State private var localWarning = false
    @State private var remoteWarning = false
    @State private var failure: String?
    @State private var search = ""
    @State private var reloadToken = UUID()
    @State private var forceReload = false
    @State private var changing: String?

    private var entries: [CatalogPlugin] {
        var unique: [String: CatalogPlugin] = [:]
        // An uninstalled remote record must never hide an installed local package.
        // Prefer installed records, then actionable records over stale entries.
        for item in remote + local {
            if let existing = unique[item.pluginID] {
                if existing.installed && !item.installed { continue }
                if existing.installed == item.installed && existing.canToggle && !item.canToggle { continue }
            }
            unique[item.pluginID] = item
        }
        return unique.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var query: CatalogQuery { CatalogQuery(search) }

    private var matchingPackages: [CatalogPlugin] {
        entries.filter { item in
            let fields = [item.title, item.name, item.pluginID, item.about, item.fullDescription,
                          item.developer, item.marketplace, item.category, item.source, item.status]
            let tags = item.metadata.hashtags + item.keywords + item.capabilities
            return query.matches(fields + tags)
        }
    }

    private var visible: [CatalogPlugin] { matchingPackages.filter { !$0.installed } }
    private var visibleInstalled: [CatalogPlugin] { matchingPackages.filter { $0.installed } }

    private var activeAppRows: [NativeCodexApp] {
        apps.filter { $0.installed || $0.accessible == true }
    }
    private var discoverableAppRows: [NativeCodexApp] {
        apps.filter { !$0.installed && $0.accessible != true }
    }
    private var matchingApps: [NativeCodexApp] {
        (activeAppRows + discoverableAppRows).filter { app in
            query.matches([app.name, app.status, app.installURL?.path ?? "",
                           pt("Приложение аккаунта", "Account app", "Застосунок облікового запису")])
        }
    }
    private var catalogLoading: Bool {
        [localState, remoteState, appState, runtimeState].contains("loading")
    }
    private var catalogIncomplete: Bool {
        [localState, remoteState, appState, runtimeState].contains { $0 != "ready" }
            || localWarning || remoteWarning || appWarning
    }

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                OfficialPluginDirectoryLink()
                Text(verbatim: pt("Установите плагин, подключите его аккаунт и откройте новый чат.", "Install a plugin, connect its account, then open a new chat.", "Встановіть плагін, підключіть його обліковий запис і відкрийте новий чат."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let failure {
                Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            }
            if localState != "ready" || remoteState != "ready" || localWarning || remoteWarning {
                Section {
                    catalogStatus(title: pt("Локальные плагины", "Local plugins", "Локальні плагіни"), state: localState, warning: localWarning)
                    catalogStatus(title: pt("Каталог OpenAI", "OpenAI catalog", "Каталог OpenAI"), state: remoteState, warning: remoteWarning)
                }
            }
            packageSections
            nativeSections
            if [appState, runtimeState].contains("unsupported") || !api.supportsPluginCatalog {
                upgradeSection
            }
        }
        .integrationSurface().navigationTitle(pt("GPT-плагины", "GPT plugins", "GPT-плагіни"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar { ToolbarItem(placement: .primaryAction) {
            Button { forceReload = true; reloadToken = UUID() } label: { Image(systemName: "arrow.clockwise").foregroundStyle(AppTheme.accent) }
                .accessibilityLabel(pt("Обновить каталог", "Refresh catalog", "Оновити каталог"))
        } }
        .task(id: reloadToken) {
            let force = forceReload
            forceReload = false
            await refresh(force: force)
        }
        .refreshable { await refresh(force: true) }
        .onChange(of: scenePhase) { phase in
            guard phase == .active, api.engineID == "codex" else { return }
            forceReload = true
            reloadToken = UUID()
        }
    }

    @ViewBuilder private var nativeSections: some View {
        if api.providerID != "chatgpt" {
            Section {
                Text(verbatim: pt("Сейчас выбран сторонний API-провайдер. Показанные приложения относятся к основному аккаунту ChatGPT и не передаются стороннему API.", "A third-party API provider is selected. These apps belong to the primary ChatGPT account and are not shared with the third-party API.", "Зараз обрано сторонній API-провайдер. Ці застосунки належать основному обліковому запису ChatGPT і не передаються сторонньому API."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if query.isEmpty {
            Section {
                DisclosureGroup {
                    nativeAppsSection
                } label: {
                    Label(pt("Приложения аккаунта", "Account apps", "Застосунки облікового запису") + " · " + String(activeAppRows.count), systemImage: "person.crop.circle")
                }
            } header: { Text(verbatim: pt("Дополнительно", "More", "Додатково")) }
        } else if !matchingApps.isEmpty {
            // Search exposes both connected and discoverable apps directly,
            // without requiring the user to expand two disclosure groups.
            Section(pt("Приложения аккаунта", "Account apps", "Застосунки облікового запису")) {
                ForEach(matchingApps) { app in nativeAppRow(app) }
            }
        }
        if !query.isEmpty && matchingPackages.isEmpty && matchingApps.isEmpty {
            Section {
                if catalogLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if catalogIncomplete {
                    Text(verbatim: pt("Нет совпадений в загруженной части каталога.", "No matches in the loaded catalog.", "Немає збігів у завантаженій частині каталогу."))
                        .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: pt("Ничего не найдено", "No matches", "Нічого не знайдено")).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var nativeAppsSection: some View {
        Group {
            if (appState != "ready" || appWarning) && activeAppRows.isEmpty {
                catalogStatus(title: pt("Каталог приложений", "App catalog", "Каталог застосунків"), state: appState, warning: appWarning)
            }
            if runtimeState != "ready" {
                catalogStatus(title: pt("Инструменты Codex", "Codex runtime tools", "Інструменти Codex"), state: runtimeState, warning: false)
            }
            ForEach(activeAppRows) { app in nativeAppRow(app) }
            if activeAppRows.isEmpty && appState == "ready" && runtimeState == "ready" {
                Text(verbatim: pt("Подключённые приложения не обнаружены.", "No connected apps found.", "Підключені застосунки не виявлено.")).foregroundStyle(.secondary)
            }
            if !discoverableAppRows.isEmpty {
                DisclosureGroup(pt("Доступные для подключения", "Available to connect", "Доступні для підключення")) {
                    ForEach(discoverableAppRows) { app in nativeAppRow(app) }
                    OfficialPluginDirectoryLink()
                }
            }
        }
    }

    private func nativeAppRow(_ app: NativeCodexApp) -> some View {
        HStack(spacing: 10) {
            PluginBadge(name: app.name, category: "", size: 36)
                .modifier(IntegrationSuccessPulse(event: app.callable && app.verified && !appWarning && runtimeState == "ready" ? appConfirmations[app.id] : nil, size: 36))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: app.name)
                Text(verbatim: app.status).font(.caption).foregroundStyle(.secondary)
                if app.callable && app.verified && !appWarning && runtimeState == "ready", let confirmation = appConfirmations[app.id] { IntegrationConfirmationLabel(event: confirmation) }
            }
            Spacer()
            if app.callable && app.verified { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
            else if let link = app.installURL {
                Button {
                    pendingAppAuth.insert(app.id)
                    appConfirmations[app.id] = nil
                    openURL(link)
                } label: { Image(systemName: "arrow.up.right.square").foregroundStyle(AppTheme.accent) }
                    .buttonStyle(.borderless).accessibilityLabel(pt("Подключить", "Connect", "Підключити"))
            }
        }
    }

    @ViewBuilder private var packageSections: some View {
        if query.isEmpty || !visibleInstalled.isEmpty {
            Section(pt("Установленные плагины", "Installed plugins", "Встановлені плагіни")) {
                ForEach(visibleInstalled) { plugin in row(plugin) }
                if visibleInstalled.isEmpty && localState == "ready" && remoteState == "ready" {
                    Text(verbatim: pt("Установленные пакеты не обнаружены.", "No installed packages found.", "Встановлені пакунки не виявлено.")).foregroundStyle(.secondary)
                }
            }
        }
        // The clear search row belongs to its own section. Combining it
        // with opaque result rows removes the latter's native top corners.
        Section(pt("Каталоги плагинов", "Plugin catalog", "Каталоги плагінів")) {
            CatalogSearchField(text: $search, placeholder: pt("Название или категория", "Name or category", "Назва або категорія"))
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
        if !visible.isEmpty || query.isEmpty {
            Section {
                if visible.isEmpty {
                    if localState == "loading" || remoteState == "loading" {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text(verbatim: pt("Нет доступных плагинов", "No available plugins", "Немає доступних плагінів")).foregroundStyle(.secondary)
                    }
                }
                ForEach(visible) { plugin in
                    NavigationLink { CodexPluginDetail(plugin: plugin) { reloadToken = UUID() } } label: {
                        HStack(spacing: 10) {
                            PluginBadge(name: plugin.title, category: plugin.category, brandColor: plugin.brandColor, size: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: plugin.title)
                                Text(verbatim: plugin.status).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private var upgradeSection: some View {
        Section(pt("Обновление сервера", "Server update", "Оновлення сервера")) {
            Text(verbatim: pt("Если ваш Codex не поддерживает эти операции, обновите управляемый CLI и сервер этой командой в терминале VPS, затем повторите проверку. Не переносите авторизацию из другого аккаунта.", "If Codex does not support these operations, update the managed CLI and server with this command in your VPS terminal, then retry. Do not transfer authorization from another account.", "Якщо Codex не підтримує ці операції, оновіть керований CLI та сервер цією командою в терміналі VPS, потім повторіть перевірку. Не переносьте авторизацію з іншого облікового запису.")).font(.caption)
            Text(verbatim: nativeCodexUpgradeCommand).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }

    private func row(_ plugin: CatalogPlugin) -> some View {
        let badge = PluginBadge(name: plugin.title, category: plugin.category, brandColor: plugin.brandColor)
        return IntegrationServiceRow(title: plugin.title, detail: plugin.about,
            symbol: badge.symbol, metadata: plugin.metadata,
            activation: Binding(get: { plugin.enabled && plugin.installed },
                                set: { enabled in change(plugin, enabled: enabled) }),
            canToggle: plugin.canToggle && changing == nil, busy: changing == plugin.key,
            colorOverride: IntegrationBrand.fallback(plugin.title) ?? badge.color,
            onClose: { reloadToken = UUID() }) {
                CodexPluginDetail(plugin: plugin) { reloadToken = UUID() }
            }
    }

    private func change(_ plugin: CatalogPlugin, enabled: Bool) {
        guard plugin.canToggle, changing == nil else { return }
        changing = plugin.key
        failure = nil
        Task {
            defer { changing = nil }
            do {
                var result = try await api.call("plugin/action", ["key": plugin.key, "confirmed": true, "action": enabled ? "enable" : "disable"])
                guard let id = result["id"] as? String else { throw GatewayError("Invalid plugin operation") }
                for _ in 0..<100 {
                    let state = result["state"] as? String ?? "failed"
                    if state != "loading" {
                        if state == "ready" { await refresh(force: false) }
                        else { failure = pluginStateText(state) }
                        return
                    }
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    result = try await api.call("plugin/actionStatus", ["job": id])
                }
                failure = pluginStateText("timeout")
            } catch { failure = L10n.error(error) }
        }
    }

    private func catalogStatus(title: String, state: String, warning: Bool) -> some View {
        HStack(spacing: 10) {
            if state == "loading" { ProgressView() }
            else { Image(systemName: state == "ready" && !warning ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(AppTheme.accent) }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                Text(verbatim: warning && state == "ready" ? pt("Часть источников недоступна", "Some sources are unavailable", "Частина джерел недоступна") : pluginStateText(state)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func refresh(force: Bool) async {
        failure = nil
        guard api.engineID == "codex", api.supportsPluginCatalog else {
            failure = pt("Обновите сервер Opened Chat для каталога GPT.", "Update the Opened Chat server to use the GPT catalog.", "Оновіть сервер Opened Chat для каталогу GPT.")
            localState = "unsupported"
            remoteState = "unsupported"
            appState = "unsupported"; runtimeState = "unsupported"
            return
        }
        do {
            for attempt in 0..<90 {
                let response = try await api.call("plugin/catalog", ["refresh": force && attempt == 0])
                guard !Task.isCancelled else { return }
                guard let l = response["local"] as? CodexJSON, let r = response["remote"] as? CodexJSON else {
                    failure = pt("Обновите сервер Opened Chat для каталога GPT.", "Update the Opened Chat server to use the GPT catalog.", "Оновіть сервер Opened Chat для каталогу GPT.")
                    return
                }
                local = (l["entries"] as? [CodexJSON] ?? []).compactMap(CatalogPlugin.init)
                remote = (r["entries"] as? [CodexJSON] ?? []).compactMap(CatalogPlugin.init)
                localState = l["state"] as? String ?? "failed"
                remoteState = r["state"] as? String ?? "failed"
                localWarning = l["warning"] as? Bool == true
                remoteWarning = r["warning"] as? Bool == true
                if let appResults = response["apps"] as? CodexJSON {
                    apps = (appResults["entries"] as? [CodexJSON] ?? []).compactMap(NativeCodexApp.init)
                    appState = appResults["state"] as? String ?? "failed"
                    runtimeState = appResults["runtimeState"] as? String ?? "failed"
                    appWarning = appResults["warning"] as? Bool == true
                    if appState == "ready" && runtimeState == "ready" && !appWarning {
                        for app in apps where app.callable && app.verified && app.accessible != false && pendingAppAuth.contains(app.id) {
                            pendingAppAuth.remove(app.id)
                            appConfirmations[app.id] = .init(kind: .authorized)
                        }
                    }
                } else { appState = "unsupported"; runtimeState = "unsupported" }
                if ![localState, remoteState, appState, runtimeState].contains("loading") { return }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if localState == "loading" { localState = "timeout" }
            if remoteState == "loading" { remoteState = "timeout" }
            if appState == "loading" { appState = "timeout" }
            if runtimeState == "loading" { runtimeState = "timeout" }
        } catch {
            if !Task.isCancelled { failure = L10n.error(error) }
        }
    }
}

private func pluginStateText(_ state: String) -> String {
    switch state {
    case "ready": return pt("Загружено", "Loaded", "Завантажено")
    case "loading": return pt("Загрузка…", "Loading…", "Завантаження…")
    case "timeout": return pt("Сервер не ответил вовремя. Повторите позже.", "The server did not respond in time. Try again later.", "Сервер не відповів вчасно. Спробуйте пізніше.")
    case "unsupported": return pt("Эта версия Codex не поддерживает операцию.", "This Codex version does not support the operation.", "Ця версія Codex не підтримує операцію.")
    case "auth": return pt("Проверьте вход и доступ к каталогу в Codex.", "Check your Codex sign-in and catalog access.", "Перевірте вхід і доступ до каталогу в Codex.")
    default: return pt("Не удалось получить данные. Проверьте сервер и соединение.", "Could not retrieve data. Check the server and connection.", "Не вдалося отримати дані. Перевірте сервер і з'єднання.")
    }
}

@MainActor
private struct CodexPluginDetail: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let plugin: CatalogPlugin
    let onChanged: () -> Void
    @EnvironmentObject private var api: CodexGateway
    @State private var confirm = false
    @State private var observedEnabled: Bool?
    @State private var activationUnverified = false
    @State private var working = false
    @State private var status: String?
    @State private var complete = false
    @State private var justInstalled = false
    @State private var authApps: [PluginAuthorizationApp] = []
    @State private var authRequired = false
    @State private var authLoading = false
    @State private var authUnknown = false
    @State private var authConfirmation: IntegrationConfirmation?
    @State private var awaitingAuth = Set<String>()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    private var activationConnectionReady: Bool {
        guard let profileID = api.diagnosticsProfileID else { return false }
        return api.ready && api.isNetworkActive && api.integrationIsolationSupported && EngineRegistry.shared.activeProfile?.id == profileID
    }

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: plugin.title,
                    detail: String(plugin.about.prefix(140)) + (plugin.about.count > 140 ? "…" : ""),
                    symbol: PluginBadge(name: plugin.title, category: plugin.category, brandColor: plugin.brandColor).symbol,
                    metadata: plugin.metadata, status: justInstalled ? pt("Установлен", "Installed", "Встановлено") : plugin.status,
                    colorOverride: PluginBadge(name: plugin.title, category: plugin.category, brandColor: plugin.brandColor).color,
                    confirmation: authUnknown ? nil : authConfirmation)
            }
            if plugin.canToggle && plugin.installed {
                Section {
                    if activationUnverified {
                        Label(pt("Состояние не подтверждено", "State not confirmed", "Стан не підтверджено"), systemImage: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                    } else {
                        Toggle(isOn: Binding(get: { observedEnabled ?? plugin.enabled }, set: { wanted in
                            guard !working, !complete, !activationUnverified, activationConnectionReady else { return }
                            Task { await perform(action: wanted ? "enable" : "disable") }
                        })) {
                            Label(pt("Включено для агента", "Enabled for agent", "Увімкнено для агента"), systemImage: "switch.2")
                        }.tint(AppTheme.accent).disabled(working || complete || !activationConnectionReady)
                    }
                    Text(verbatim: pt("Нативная активация. Файлы сохраняются; откройте новую сессию.", "Native activation. Files remain; start a new session.", "Нативна активація. Файли збережено; відкрийте нову сесію.")).font(.caption).foregroundStyle(.secondary)
                    if working { ProgressView() }
                    if let status { Text(verbatim: status).foregroundStyle(.secondary) }
                }
            }
            // Primary actions immediately follow the compact plugin header.
            // Destructive removal remains below the informational details.
            if plugin.installed || justInstalled {
                authorizationSection
            } else if plugin.canInstall {
                Section {
                    Button { confirm = true } label: {
                        Label(pt("Установить", "Install", "Встановити"), systemImage: "arrow.down.circle")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                    }.disabled(working || complete)
                    if working { ProgressView() }
                    if let status { Text(verbatim: status).foregroundStyle(.secondary) }
                }
            } else {
                Section {
                    OfficialPluginDirectoryLink()
                    Text(verbatim: pt("Найдите этот плагин в официальном каталоге. Установка на сервер Codex не гарантируется; после подключения проверьте статус.", "Find this plugin in the official directory. Installation on this Codex server is not guaranteed; verify its status afterward.", "Знайдіть цей плагін в офіційному каталозі. Встановлення на сервер Codex не гарантоване; після підключення перевірте стан."))
                        .foregroundStyle(.secondary)
                }
            }
            if !plugin.fullDescription.isEmpty && plugin.fullDescription != plugin.about || plugin.about.count > 140 {
                Section(pt("Описание", "Description", "Опис")) {
                    Text(verbatim: plugin.fullDescription.isEmpty ? plugin.about : plugin.fullDescription)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Section(pt("Сведения", "Details", "Відомості")) {
                detailRow(pt("Автор", "Developer", "Автор"), plugin.developer, "person.crop.circle")
                detailRow(pt("Каталог", "Marketplace", "Каталог"), plugin.marketplace, "square.grid.2x2")
                detailRow(pt("Источник", "Source", "Джерело"), plugin.source, "server.rack")
                detailRow(pt("Версия", "Version", "Версія"), plugin.version, "number")
                detailRow(pt("Категория", "Category", "Категорія"), plugin.category, "tag")
                detailRow(pt("Возможности", "Capabilities", "Можливості"), plugin.capabilities.joined(separator: ", "), "wand.and.stars")
                detailRow(pt("Теги", "Tags", "Теги"), plugin.keywords.joined(separator: ", "), "tag.fill")
            }
            if plugin.installed && plugin.canUninstall {
                Section {
                    Button(role: .destructive) { confirm = true } label: {
                        Label(pt("Удалить", "Remove", "Видалити"), systemImage: "trash")
                    }.disabled(working || complete)
                    if working { ProgressView() }
                    if let status { Text(verbatim: status).foregroundStyle(.secondary) }
                }
            }
        }
        .integrationSurface().navigationTitle(plugin.title).navigationBarTitleDisplayMode(.inline)
        .task { if plugin.installed { await inspectAuthorization() } }
        .onChange(of: api.nativeAuthScope) { _ in
            activationUnverified = true
            observedEnabled = nil
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active && (plugin.installed || justInstalled) {
                Task { await inspectAuthorization(allowConfirmation: true); onChanged() }
            }
        }
        .alert(pt("Подтвердите действие", "Confirm action", "Підтвердіть дію"), isPresented: $confirm) {
            Button(plugin.installed ? pt("Удалить", "Remove", "Видалити") : pt("Установить", "Install", "Встановити"), role: plugin.installed ? .destructive : nil) { Task { await perform() } }
            Button(pt("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: plugin.installed
                 ? pt("Плагин будет удалён с вашего сервера Codex.", "The plugin will be removed from your Codex server.", "Плагін буде видалено з вашого сервера Codex.")
                 : pt("Плагин может добавлять инструменты, код и внешние подключения на сервере. Устанавливайте только доверенные плагины.", "A plugin can add tools, code and external connections on the server. Install only plugins you trust.", "Плагін може додавати інструменти, код та зовнішні підключення на сервері. Встановлюйте лише довірені плагіни."))
        }
    }

    @ViewBuilder private var authorizationSection: some View {
        Section(pt("Подключение аккаунта", "Account connection", "Підключення облікового запису")) {
            if authLoading { ProgressView() }
            if authRequired {
                Label(pt("Плагин установлен. Требуется авторизация.", "Plugin installed. Sign-in required.", "Плагін встановлено. Потрібна авторизація."), systemImage: "person.badge.key")
                    .foregroundStyle(AppTheme.accent)
            }
            ForEach(authApps) { app in
                let title = app.name.isEmpty ? plugin.title : app.name
                if app.callable && app.verified && app.accessible != false && !authUnknown {
                    Label(title + " · " + pt("Доступ есть", "Access available", "Доступ є"), systemImage: "checkmark.circle")
                } else if let url = app.link {
                    Button {
                        awaitingAuth.insert(app.id)
                        authConfirmation = nil
                        openURL(url)
                    } label: {
                        Label(pt("Подключить ", "Connect ", "Підключити ") + title, systemImage: "arrow.up.right.square")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                    }
                } else {
                    Text(verbatim: title + " · " + pt("Откройте каталог приложений", "Open the app directory", "Відкрийте каталог застосунків"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if authUnknown || authRequired || authApps.contains(where: { !$0.callable || !$0.verified || $0.accessible == false }) {
                Button {
                    awaitingAuth.formUnion(authApps.filter { !$0.verified || !$0.callable || $0.accessible == false }.map(\.id))
                    authConfirmation = nil
                    openURL(URL(string: "https://chatgpt.com/apps")!)
                } label: {
                    Label(pt("Подключить в ChatGPT", "Connect in ChatGPT", "Підключити в ChatGPT"), systemImage: "arrow.up.right.square")
                }
                Text(verbatim: pt("Войдите в тот же аккаунт ChatGPT, подключите приложение и вернитесь. Подключение проверяется отдельно от установки.", "Use the same ChatGPT account, connect the app and return. Connection is checked separately from installation.", "Увійдіть в той самий обліковий запис ChatGPT, підключіть застосунок і поверніться. Підключення перевіряється окремо від встановлення."))
                    .font(.caption).foregroundStyle(.secondary)
                Button(pt("Проверить подключение", "Check connection", "Перевірити підключення")) {
                    Task { await inspectAuthorization(allowConfirmation: true); onChanged() }
                }.disabled(authLoading)
            } else if authApps.isEmpty && !authLoading {
                Text(verbatim: pt("Отдельные приложения не указаны.", "No separate apps listed.", "Окремі застосунки не вказані.")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @MainActor private func inspectAuthorization(allowConfirmation: Bool = false) async {
        guard !authLoading else { return }
        authLoading = true
        defer { authLoading = false }
        do {
            let result = try await api.call("plugin/details", ["key": plugin.key])
            guard let rows = result["apps"] as? [CodexJSON] else { throw GatewayError("App details unavailable") }
            let fresh = rows.compactMap(PluginAuthorizationApp.init)
            if !fresh.isEmpty || !authRequired { authApps = fresh }
            // A missing or unverified runtime never clears a pending auth request.
            let confirmed = !fresh.isEmpty && fresh.allSatisfy { $0.verified && $0.callable && $0.accessible != false }
            if confirmed {
                authRequired = false
                if allowConfirmation && !awaitingAuth.isEmpty && awaitingAuth.isSubset(of: Set(fresh.map(\.id))) {
                    authConfirmation = .init(kind: .authorized)
                }
                awaitingAuth.removeAll()
            } else {
                authConfirmation = nil
                awaitingAuth.formUnion(fresh.filter { $0.accessible == false || ($0.verified && !$0.callable) }.map(\.id))
                if !fresh.isEmpty { authRequired = true }
            }
            authUnknown = false
        } catch { authUnknown = true; authConfirmation = nil }
    }

    @ViewBuilder private func detailRow(_ title: String, _ value: String, _ icon: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).foregroundStyle(AppTheme.accent).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: value).font(.body)
                }
            }
        }
    }

    private func perform(action: String? = nil) async {
        let actualAction = action ?? (plugin.installed ? "uninstall" : "install")
        let activation = actualAction == "enable" || actualAction == "disable"
        guard !working, !complete, !activation || (activationConnectionReady && !activationUnverified) else { return }
        let originalScope = api.nativeAuthScope, originalProfile = api.diagnosticsProfileID
        func current() -> Bool {
            !Task.isCancelled && api.nativeAuthScope == originalScope && api.diagnosticsProfileID == originalProfile &&
                (!activation || activationConnectionReady)
        }
        func invalidateActivation() {
            if activation {
                activationUnverified = true
                observedEnabled = nil
                status = pt("Состояние не подтверждено. Вернитесь в каталог и обновите.", "State not confirmed. Return to the catalog and refresh.", "Стан не підтверджено. Поверніться до каталогу й оновіть.")
            }
        }
        working = true
        authConfirmation = nil
        defer { working = false }
        status = pt("Выполняется…", "Working…", "Виконується…")
        do {
            guard current() else { throw CancellationError() }
            var result = try await api.call("plugin/action", ["key": plugin.key, "confirmed": true, "action": actualAction], allowWakeRetry: !activation)
            guard current() else { throw CancellationError() }
            guard let id = result["id"] as? String else { throw GatewayError("Invalid plugin operation") }
            for _ in 0..<100 {
                guard current() else { throw CancellationError() }
                let state = result["state"] as? String ?? "failed"
                if state != "loading" {
                    if state == "ready" {
                        if !activation { complete = true }
                        if actualAction == "install" {
                            justInstalled = true
                            authApps = (result["authorizationApps"] as? [CodexJSON] ?? []).compactMap(PluginAuthorizationApp.init)
                            authRequired = !authApps.isEmpty || !(result["appsNeedingAuth"] as? [String] ?? []).isEmpty
                            awaitingAuth = Set(authApps.map(\.id))
                            await inspectAuthorization()
                            status = pt("Установлено", "Installed", "Встановлено")
                        } else if actualAction == "enable" || actualAction == "disable" {
                            guard let actual = result["enabled"] as? Bool, actual == (actualAction == "enable") else { throw GatewayError("Plugin activation unverified") }
                            observedEnabled = actual
                            activationUnverified = false
                            status = pt("Настройка подтверждена. Откройте новую сессию.", "Configuration confirmed. Start a new session.", "Налаштування підтверджено. Відкрийте нову сесію.")
                            complete = false
                        } else { status = pt("Готово. Вернитесь в каталог.", "Done. Return to the catalog.", "Готово. Поверніться до каталогу.") }
                        onChanged()
                    } else { status = pluginStateText(state); invalidateActivation() }
                    return
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
                guard current() else { throw CancellationError() }
                result = try await api.call("plugin/actionStatus", ["job": id], allowWakeRetry: !activation)
            }
            status = pluginStateText("timeout")
            invalidateActivation()
        } catch {
            if activation { invalidateActivation() }
            else if current() { status = L10n.error(error) }
        }
    }
}

/// Exact read-only matching by public catalog name, not the server's opaque
/// action key. Existing detail performs its own owner-confirmed actions.
@MainActor
enum OpenedNamedPluginLookup {
    fileprivate static func find(_ slug: String, api: CodexGateway) async -> CatalogPlugin? {
        guard OpenedMenuRequest.validPluginSlug(slug), api.engineID == "codex", api.supportsPluginCatalog else { return nil }
        for attempt in 0..<12 {
            guard let response = try? await api.call("plugin/catalog", ["refresh": attempt == 0]),
                  let local = response["local"] as? CodexJSON,
                  let remote = response["remote"] as? CodexJSON else { return nil }
            let states = [local["state"] as? String, remote["state"] as? String]
            if states.contains("loading") {
                try? await Task.sleep(nanoseconds: 650_000_000)
                if Task.isCancelled { return nil }
                continue
            }
            var entries: [CatalogPlugin] = []
            for scope in [remote, local] {
                if scope["state"] as? String == "ready" && scope["warning"] as? Bool != true {
                    entries += (scope["entries"] as? [CodexJSON] ?? []).compactMap(CatalogPlugin.init)
                }
            }
            var matches: [String: CatalogPlugin] = [:]
            for plugin in entries where plugin.name == slug {
                if matches[plugin.pluginID]?.installed == true && !plugin.installed { continue }
                matches[plugin.pluginID] = plugin
            }
            guard matches.count == 1 else { return nil }
            return matches.values.first
        }
        return nil
    }

    static func state(_ slug: String, api: CodexGateway) async -> OpenedMenuReceipt.State? {
        guard let plugin = await find(slug, api: api) else { return nil }
        return state(plugin)
    }

    fileprivate static func state(_ plugin: CatalogPlugin) -> OpenedMenuReceipt.State {
        if plugin.installed { return plugin.enabled ? .enabled : .installed }
        return plugin.available ? .notConfigured : .unsupported
    }
}

struct OpenedNamedPluginSettings: View {
    let slug: String
    let api: CodexGateway
    let onMatched: (OpenedMenuReceipt.State) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var plugin: CatalogPlugin?
    @State private var loading = true
    @State private var generation = UUID()

    var body: some View {
        content
            .task(id: generation) { await reloadPlugin() }
            .onChange(of: scenePhase) { phase in
                if phase == .active { generation = UUID() }
            }
    }

    @ViewBuilder private var content: some View {
        if let plugin {
            pluginDetail(plugin)
        } else if loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            missingPlugin
        }
    }

    private func pluginDetail(_ plugin: CatalogPlugin) -> some View {
        let identity = plugin.key + ":" + String(plugin.installed) + ":" + String(plugin.enabled)
        return CodexPluginDetail(plugin: plugin, onChanged: { generation = UUID() })
            .id(identity)
            .environmentObject(api)
    }

    private var missingPlugin: some View {
        VStack(spacing: 12) {
            Text(verbatim: pt("Точный плагин не найден или каталог недоступен.", "Exact plugin not found or catalog unavailable.", "Точний плагін не знайдено або каталог недоступний."))
                .foregroundStyle(.secondary)
            Button(pt("Повторить", "Retry", "Повторити")) { generation = UUID() }
        }.padding()
    }

    private func reloadPlugin() async {
        loading = true
        let match = await OpenedNamedPluginLookup.find(slug, api: api)
        guard !Task.isCancelled else { return }
        plugin = match
        loading = false
        if let match { onMatched(OpenedNamedPluginLookup.state(match)) }
    }
}
