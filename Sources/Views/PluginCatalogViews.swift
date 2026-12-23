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
    var tags: [String] { [developer, marketplace, category, source, status].filter { !$0.isEmpty } }

    init?(_ raw: CodexJSON) {
        guard let key = raw["key"] as? String, let name = raw["name"] as? String else { return nil }
        self.key = key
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

struct CodexPlugins: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var api: CodexGateway
    @Environment(\.scenePhase) private var scenePhase
    @State private var local: [CatalogPlugin] = []
    @State private var remote: [CatalogPlugin] = []
    @State private var localState = "loading"
    @State private var remoteState = "loading"
    @State private var localWarning = false
    @State private var remoteWarning = false
    @State private var failure: String?
    @State private var search = ""
    @State private var reloadToken = UUID()
    @State private var forceReload = false
    @State private var changing: String?

    private var entries: [CatalogPlugin] {
        var unique: [String: CatalogPlugin] = [:]
        for item in local + remote { unique[item.id] = item }
        return unique.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var visible: [CatalogPlugin] {
        entries.filter { item in
            item.installed && (search.isEmpty || ([item.title, item.about] + item.tags + item.keywords).joined(separator: " ").localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                OfficialPluginDirectoryLink()
                Text(verbatim: pt("Устанавливайте плагины в официальном каталоге. Здесь отображаются только плагины, установленные на подключённом сервере Codex. После возвращения список обновится; локальные компоненты могут потребовать настройки в Codex.",
                                  "Install plugins in the official directory. Only installed plugins reported by this Codex server appear here. The list refreshes on return; local components may need Codex setup.",
                                  "Встановлюйте плагіни в офіційному каталозі. Тут показані лише плагіни, встановлені на підключеному сервері Codex. Після повернення список оновиться; локальні компоненти можуть потребувати налаштування в Codex."))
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
            if visible.isEmpty && localState == "ready" && remoteState == "ready" && !localWarning && !remoteWarning {
                Text(verbatim: search.isEmpty ? pt("На сервере нет установленных плагинов", "No installed plugins on this server", "На сервері немає встановлених плагінів") : pt("Ничего не найдено", "Nothing found", "Нічого не знайдено"))
                    .foregroundStyle(.secondary)
            }
            if !visible.isEmpty {
                Section(pt("Установленные", "Installed", "Встановлені")) {
                    ForEach(visible) { plugin in row(plugin) }
                }
            }
        }
        .integrationSurface().navigationTitle(pt("GPT-плагины", "GPT plugins", "GPT-плагіни"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: Text(verbatim: pt("Название или категория", "Name or category", "Назва або категорія")))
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

    private func row(_ plugin: CatalogPlugin) -> some View {
        let badge = PluginBadge(name: plugin.title, category: plugin.category, brandColor: plugin.brandColor)
        return IntegrationServiceRow(title: plugin.title, detail: plugin.about,
            symbol: badge.symbol, tags: plugin.tags,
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
                if localState != "loading" && remoteState != "loading" { return }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if localState == "loading" { localState = "timeout" }
            if remoteState == "loading" { remoteState = "timeout" }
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

private struct CodexPluginDetail: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let plugin: CatalogPlugin
    let onChanged: () -> Void
    @EnvironmentObject private var api: CodexGateway
    @State private var confirm = false
    @State private var confirmToggle = false
    @State private var working = false
    @State private var status: String?
    @State private var complete = false

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: plugin.title,
                    detail: plugin.fullDescription.isEmpty ? plugin.about : plugin.fullDescription,
                    symbol: PluginBadge(name: plugin.title, category: plugin.category, brandColor: plugin.brandColor).symbol,
                    status: plugin.status,
                    colorOverride: PluginBadge(name: plugin.title, category: plugin.category, brandColor: plugin.brandColor).color)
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
            if plugin.canToggle && plugin.installed {
                Section {
                    Button {
                        confirmToggle = true
                    } label: {
                        Label(plugin.enabled ? pt("Выключить", "Disable", "Вимкнути") : pt("Включить", "Enable", "Увімкнути"),
                              systemImage: plugin.enabled ? "power" : "checkmark.circle")
                    }.disabled(working || complete)
                    if working { ProgressView() }
                    if let status { Text(verbatim: status).foregroundStyle(.secondary) }
                }
            }
            if plugin.installed && plugin.canUninstall {
                Section {
                    Button(role: plugin.installed ? .destructive : nil) { confirm = true } label: {
                        Label(plugin.installed ? pt("Удалить", "Remove", "Видалити") : pt("Установить", "Install", "Встановити"), systemImage: plugin.installed ? "trash" : "arrow.down.circle")
                    }.disabled(working || complete)
                    if working { ProgressView() }
                    if let status { Text(verbatim: status).foregroundStyle(.secondary) }
                }
            } else if !plugin.installed {
                Section {
                    OfficialPluginDirectoryLink()
                    Text(verbatim: pt("Найдите этот плагин в официальном каталоге. Установка на сервер Codex не гарантируется; после подключения проверьте статус.", "Find this plugin in the official directory. Installation on this Codex server is not guaranteed; verify its status afterward.", "Знайдіть цей плагін в офіційному каталозі. Встановлення на сервер Codex не гарантоване; після підключення перевірте стан."))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .integrationSurface().navigationTitle(plugin.title).navigationBarTitleDisplayMode(.inline)
        .alert(pt("Изменить состояние плагина?", "Change plugin activation?", "Змінити стан плагіна?"), isPresented: $confirmToggle) {
            Button(plugin.enabled ? pt("Выключить", "Disable", "Вимкнути") : pt("Включить", "Enable", "Увімкнути")) {
                Task { await perform(action: plugin.enabled ? "disable" : "enable") }
            }
            Button(pt("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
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
        working = true
        defer { working = false }
        status = pt("Выполняется…", "Working…", "Виконується…")
        do {
            var result = try await api.call("plugin/action", ["key": plugin.key, "confirmed": true, "action": action ?? (plugin.installed ? "uninstall" : "install")])
            guard let id = result["id"] as? String else { throw GatewayError("Invalid plugin operation") }
            for _ in 0..<100 {
                let state = result["state"] as? String ?? "failed"
                if state != "loading" {
                    if state == "ready" {
                        complete = true
                        let apps = result["appsNeedingAuth"] as? [String] ?? []
                        status = apps.isEmpty
                            ? pt("Готово. Вернитесь в каталог, чтобы увидеть новое состояние.", "Done. Return to the catalog to see the updated state.", "Готово. Поверніться до каталогу, щоб побачити новий стан.")
                            : pt("Установлен. Требуют авторизацию в Codex: ", "Installed. Authentication required in Codex: ", "Встановлено. Потребують авторизації в Codex: ") + apps.joined(separator: ", ")
                        onChanged()
                    } else { status = pluginStateText(state) }
                    return
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
                result = try await api.call("plugin/actionStatus", ["job": id])
            }
            status = pluginStateText("timeout")
        } catch { status = L10n.error(error) }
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
            guard states.allSatisfy({ $0 == "ready" }),
                  local["warning"] as? Bool != true, remote["warning"] as? Bool != true else { return nil }
            let entries = ((local["entries"] as? [CodexJSON] ?? []) + (remote["entries"] as? [CodexJSON] ?? [])).compactMap(CatalogPlugin.init)
            let matches = entries.filter { $0.name == slug }
            guard matches.count == 1 else { return nil }
            return matches[0]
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
