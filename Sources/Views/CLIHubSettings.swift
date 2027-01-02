import SwiftUI

private func cliText(_ ru: String, _ en: String, _ uk: String) -> String {
    CatalogLanguage.text(ru, en, uk)
}

private extension CLIHubTool {
    var badge: String {
        switch compatibility {
        case .cpu: return cliText("CPU", "CPU", "CPU")
        case .heavy: return cliText("CPU / тяжёлый", "CPU / demanding", "CPU / вимогливий")
        case .service: return cliText("Отдельный сервис", "External service", "Окремий сервіс")
        case .manual: return cliText("Нужна настройка", "Setup required", "Потрібне налаштування")
        case .platform: return cliText("Другая платформа", "Other platform", "Інша платформа")
        }
    }
    var localizedDetail: String {
        if isReverseAPIEngineer {
            return cliText("Создание API-клиентов из сетевых запросов разрешённого тестового сайта.", "Generate API clients from traffic of authorized test sites.", "Створення API-клієнтів із запитів дозволеного тестового сайту.")
        }
        if id == "browser" {
            return cliText("Управление Chrome через DOMShell MCP: страницы, элементы и действия браузера.", "Control Chrome through DOMShell MCP: pages, elements and browser actions.", "Керування Chrome через DOMShell MCP: сторінки, елементи й дії браузера.")
        }
        return detail
    }
    var localizedRequirements: String {
        if isReverseAPIEngineer {
            return cliText("Python 3.11+ с venv. Для агентского режима: Node.js 20.19+, npm/npx, поддерживаемый SDK и отдельный тестовый браузер.", "Python 3.11+ with venv. Agent mode: Node.js 20.19+, npm/npx, supported SDK and a separate test browser.", "Python 3.11+ з venv. Для агентського режиму: Node.js 20.19+, npm/npx, підтримуваний SDK та окремий тестовий браузер.")
        }
        if id == "browser" {
            return cliText("Node.js, npx и Chrome с расширением DOMShell.", "Node.js, npx and Chrome with the DOMShell extension.", "Node.js, npx і Chrome з розширенням DOMShell.")
        }
        return requirements
    }
    var privacyNotice: String {
        cliText("Устанавливается только CLI. Используйте лишь разрешённые тестовые сайты и новый изолированный браузер без настоящих сессий. HAR и настройки могут содержать cookies, ключи и персональные данные: маскирование неполное, в некоторых режимах отключено. Храните записи вне проектов, не выводите и не отправляйте их агенту, в чат или резервную копию. Не запускайте захват без отдельного согласия владельца. Нативный терминал с тем же UNIX-пользователем не изолирован.", "Only the CLI is installed. Use authorized test sites and a fresh isolated browser with no real login sessions. HAR and configuration may contain cookies, keys and personal data: masking is incomplete and disabled in some modes. Keep captures outside projects; never expose or send them to the agent, chat or backup. Do not capture without separate owner approval. A native terminal running as the same Unix user is not isolated.", "Встановлюється лише CLI. Використовуйте дозволені тестові сайти й новий ізольований браузер без справжніх сесій. HAR і налаштування можуть містити cookies, ключі та персональні дані: маскування неповне, у деяких режимах вимкнене. Зберігайте записи поза проєктами, не виводьте й не надсилайте їх агенту, у чат або резервну копію. Не запускайте захоплення без окремої згоди власника. Нативний термінал з тим самим UNIX-користувачем не ізольований.")
    }
    var symbol: String {
        switch category {
        case "video": return "film"
        case "audio": return "waveform"
        case "graphics", "design": return "paintbrush.pointed"
        case "3d": return "cube"
        case "office", "productivity": return "doc.text"
        case "ai", "generation": return "sparkles"
        case "database", "storage": return "externaldrive"
        default: return "terminal"
        }
    }
}

/// The upstream registry is searchable without contacting or waking a server.
/// A named agent proposal opens one exact detail page; it never installs.
struct CLIHubSettings: View {
    let api: CodexGateway?
    let directory: String
    var requested: String? = nil
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var query = ""
    @State private var readyOnly = false
    @State private var inventory: [String: ManagedCLIHubInventory.State] = [:]
    @State private var installedOnly = false
    @State private var inventoryChecked = false
    @State private var checkingInventory = false
    @State private var inventoryError = ""
    @State private var inventoryScope = ""
    @State private var selectedTool: CLIHubTool?
    @State private var toolPresented = false
    private var engine: String { api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode") }
    private var scope: String { api?.menuReceiptScope ?? store.menuReceiptScope }
    private var connected: Bool {
        let profileID = api?.diagnosticsProfileID ?? store.diagnosticsProfileID
        guard let profileID, EngineRegistry.shared.activeProfile?.id == profileID else { return false }
        return api.map { $0.ready && $0.isNetworkActive && $0.terminalToolsSupported } ?? (store.isNetworkActive && store.connection != nil)
    }

    private var scopedInventory: [String: ManagedCLIHubInventory.State] {
        inventoryScope == scope && connected ? inventory : [:]
    }
    private var inventoryVerified: Bool {
        inventoryScope == scope && connected && inventoryChecked
    }
    private var visible: [CLIHubTool] {
        let search = CatalogQuery(query)
        let inventorySnapshot = scopedInventory
        let filterInstalled = installedOnly && inventoryVerified
        return CLIHubCatalog.tools.filter {
            (!readyOnly || $0.canInstall) && (!filterInstalled || inventorySnapshot[$0.id]?.verifiedInstalled == true) &&
                search.matches([$0.id, $0.name, $0.detail, $0.requirements, $0.localizedDetail, $0.localizedRequirements, $0.category, $0.badge])
        }.sorted { a, b in
            if a.canInstall != b.canInstall { return a.canInstall }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    var body: some View {
        if let requested {
            if let selected = CLIHubCatalog.tool(requested) {
                CLIHubDetail(tool: selected, api: api, directory: directory, onObserved: onObserved)
            } else {
                Text(cliText("Инструмент не найден в проверенном каталоге.", "Tool not found in the reviewed catalog.", "Інструмент не знайдено в перевіреному каталозі."))
                    .foregroundStyle(.secondary)
                    .navigationTitle("CLI")
            }
        } else {
            let visibleTools = self.visible
            let inventorySnapshot = scopedInventory
            List {
                Section {
                    IntegrationDetailHeader(title: "CLI", detail: cliText("Программы и командные инструменты для агента. Устанавливаются отдельно на выбранный сервер.", "Apps and command-line tools for the agent. Install individually on the selected server.", "Програми й командні інструменти для агента. Встановлюються окремо на вибраний сервер."), symbol: "terminal", metadata: .init(address: "clianything.cc", hashtags: ["#cli", "#local", "#agent"]), embeddedInSection: true)
                    IntegrationDocumentationLink(title: cliText("Открыть каталог CLI-Hub", "Open CLI-Hub catalog", "Відкрити каталог CLI-Hub"), destination: URL(string: "https://clianything.cc/")!)
                }.listRowBackground(AppTheme.cardBackground)
                Section {
                    CatalogSearchField(text: $query, placeholder: cliText("Название или категория", "Name or category", "Назва або категорія"))
                    Toggle(cliText("Доступна установка в приложении", "Installable in the app", "Доступне встановлення в застосунку"), isOn: $readyOnly)
                        .tint(AppTheme.accent)
                    Toggle(cliText("Только установленные", "Installed only", "Лише встановлені"), isOn: $installedOnly)
                        .tint(AppTheme.accent).disabled(!inventoryVerified)
                }
                Section {
                    if checkingInventory { ProgressView().controlSize(.small) }
                    if inventoryVerified && !inventorySnapshot.values.contains(where: \.verifiedInstalled) {
                        Text(cliText("Установленных CLI не обнаружено.", "No managed CLIs found.", "Встановлених CLI не виявлено."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !inventoryError.isEmpty { Text(verbatim: inventoryError).font(.footnote).foregroundStyle(.secondary) }
                    ForEach(visibleTools.filter { inventorySnapshot[$0.id]?.verifiedInstalled == true }) { tool in row(tool, state: inventorySnapshot[tool.id]) }
                } header: {
                    Text(cliText("Установленные", "Installed", "Встановлені"))
                }
                Section {
                    ForEach(visibleTools.filter { $0.canInstall && inventorySnapshot[$0.id]?.verifiedInstalled != true }) { tool in row(tool, state: inventorySnapshot[tool.id]) }
                    if visibleTools.isEmpty {
                        Text(cliText("Ничего не найдено", "No results", "Нічого не знайдено"))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(inventoryVerified
                        ? cliText("Доступные для установки", "Available to install", "Доступні для встановлення")
                        : cliText("Каталог CLI", "CLI catalog", "Каталог CLI"))
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(cliText("Каталог не подтверждает совместимость или готовность внешнего сервиса. Перед запуском проверьте зависимости и разрешения.", "A catalog entry does not prove compatibility or external service readiness. Check dependencies and permissions before use.", "Каталог не підтверджує сумісність чи готовність зовнішнього сервісу. Перевірте залежності й дозволи перед запуском."))
                        Text(verbatim: cliText("Снимок CLI-Anything + проверенные инструменты: ", "CLI-Anything registry snapshot + reviewed tools: ", "Знімок CLI-Anything + перевірені інструменти: ") + CLIHubCatalog.registryDate)
                    }
                }
                if visibleTools.contains(where: { !$0.canInstall }) {
                    Section {
                        ForEach(visibleTools.filter { !$0.canInstall }) { tool in row(tool, state: inventorySnapshot[tool.id]) }
                    } header: {
                        Text(cliText("Ручная настройка / не поддерживается", "Manual setup / unsupported", "Ручне налаштування / не підтримується"))
                    }
                }
            }
            .settingsSurface()
            .refreshable { if connected && !checkingInventory && !toolPresented { await refreshInventory() } }
            .tint(AppTheme.accent)
            .navigationTitle("CLI")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .navigationDestination(isPresented: $toolPresented) {
                if let selectedTool {
                    CLIHubDetail(tool: selectedTool, api: api, directory: directory)
                        .id(selectedTool.id)
                }
            }
            .task(id: scope + "|" + String(connected) + "|" + String(toolPresented)) {
                guard !toolPresented else { return }
                if inventoryScope != scope {
                    inventoryScope = scope
                    self.inventory = [:]; inventoryChecked = false; installedOnly = false; inventoryError = ""
                }
                // Check real status on entry/return, never rely on a prior local
                // account's installation flag and never wake an inactive server.
                while checkingInventory && !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 200_000_000) }
                    catch { return }
                }
                if connected && !toolPresented && !Task.isCancelled { await refreshInventory() }
                else if !connected { installedOnly = false }
            }
        }
    }

    private func row(_ tool: CLIHubTool, state: ManagedCLIHubInventory.State?) -> some View {
        Button {
            guard !toolPresented else { return }
            selectedTool = tool
            toolPresented = true
        } label: {
            HStack(spacing: 8) {
                IntegrationCatalogRow(title: tool.name, detail: inventoryLabel(tool, state: state) + " · " + tool.badge + " · " + tool.localizedDetail,
                    symbol: tool.symbol, metadata: .init(hashtags: ["#" + tool.category, tool.canInstall ? "#cli" : "#manual"]))
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
    }

    private func inventoryLabel(_ tool: CLIHubTool, state: ManagedCLIHubInventory.State?) -> String {
        guard tool.canInstall else {
            return tool.compatibility == .platform
                ? cliText("Не поддерживается здесь", "Unsupported here", "Не підтримується тут")
                : cliText("Только ручная настройка", "Manual setup only", "Лише ручне налаштування")
        }
        switch state {
        case .installed: return cliText("Установлен · запуск доступен", "Installed · launcher available", "Встановлено · запуск доступний")
        case .networkShared: return cliText("Установлен · общая сеть", "Installed · shared network", "Встановлено · спільна мережа")
        case .disabled: return cliText("Установлен · выключен", "Installed · disabled", "Встановлено · вимкнено")
        case .unavailable: return cliText("Установлен · запуск недоступен", "Installed · launcher unavailable", "Встановлено · запуск недоступний")
        case .notInstalled: return cliText("Не установлен", "Not installed", "Не встановлено")
        case .unverified, nil: return cliText("Не проверен", "Unverified", "Не перевірено")
        }
    }

    @MainActor private func refreshInventory() async {
        guard connected && !toolPresented && !checkingInventory else { return }
        let original = scope
        let deadline = Date().addingTimeInterval(60)
        checkingInventory = true; inventoryError = ""
        if inventoryScope != original {
            inventoryScope = original
            inventory = [:]; inventoryChecked = false; installedOnly = false
        }
        defer { checkingInventory = false }
        var pending: (id: String, path: String)?
        do {
            var output = ""
            var completed = false
            if let api {
                let start = try await api.call("terminal/start", ["command": CLIHubCatalog.inventory(engine: engine), "cwd": directory.isEmpty ? api.cwd : directory, "direct": true, "fullAccess": false], allowWakeRetry: false)
                guard let id = start["id"] as? String else { throw GatewayError("No CLI inventory job") }
                pending = (id, directory)
                while scope == original && connected && !Task.isCancelled && Date() < deadline {
                    let state = try await api.call("terminal/status", ["id": id], allowWakeRetry: false)
                    output = state["output"] as? String ?? ""
                    if state["state"] as? String != "running" {
                        completed = state["state"] as? String == "finished" && state["exitCode"] as? Int == 0
                        pending = nil
                        break
                    }
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
            } else {
                let path: String
                if directory.isEmpty { path = try await store.openCodeProjectsRoot() }
                else { path = directory }
                guard scope == original, path.hasPrefix("/"), path != "/" else { throw CancellationError() }
                let job = try await store.createShell(command: CLIHubCatalog.inventory(engine: engine), directory: path)
                pending = (job.id, path)
                while scope == original && connected && !Task.isCancelled && Date() < deadline {
                    let state = try await store.shellStatus(id: job.id, directory: path)
                    if !state.isRunning && !["queued", "pending", "starting"].contains(state.status) {
                        guard scope == original && connected && !Task.isCancelled else { throw CancellationError() }
                        let page = try await store.shellOutput(id: job.id, directory: path, cursor: 0)
                        output = page.output
                        completed = !state.failed && (state.exit == nil || state.exit == 0)
                        if scope == original { try? await store.stopShell(id: job.id, directory: path) }
                        pending = nil
                        break
                    }
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            guard scope == original && connected && !Task.isCancelled else { throw CancellationError() }
            guard completed, Date() < deadline, let states = ManagedCLIHubInventory.parse(output) else { throw GatewayError("CLI inventory not verified") }
            inventory = states
            inventoryChecked = true
        } catch {
            if scope == original && connected, let job = pending {
                if let api { _ = try? await api.call("terminal/stop", ["id": job.id], allowWakeRetry: false) }
                else { try? await store.stopShell(id: job.id, directory: job.path) }
            }
            if scope == original && !Task.isCancelled {
                inventoryError = error.localizedDescription
                inventory = [:]; inventoryChecked = false; installedOnly = false
            }
        }
    }

}

private struct CLIHubInstallPreview: Identifiable {
    let id = UUID()
    let scope: String
    let requestedPackages: [String]
    let resolvedPackages: [String]
    let hash: String?
    let downloadBytes: Int64?
    let manualRequirements: [String]
    let note: String?
}

@MainActor
private struct CLIHubDetail: View {
    let tool: CLIHubTool
    let api: CodexGateway?
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @State private var credentialRefreshRevision: UUID?
    @State private var probe: CLIHubProbe?
    @State private var busy = false
    @State private var installPreview: CLIHubInstallPreview?
    @State private var status = ""
    @State private var log = ""
    @State private var jobID: String?
    @State private var jobDirectory = ""

    private var engine: String { api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode") }
    private var scope: String { api?.menuReceiptScope ?? store.menuReceiptScope }
    private var key: String { OpenCodeXtool.key(scope, "cli-hub." + tool.id) }
    private var connected: Bool {
        let profileID = api?.diagnosticsProfileID ?? store.diagnosticsProfileID
        guard let profileID, EngineRegistry.shared.activeProfile?.id == profileID else { return false }
        return api.map { $0.ready && $0.isNetworkActive && $0.terminalToolsSupported } ?? (store.isNetworkActive && store.connection != nil)
    }
    private var mayPrepare: Bool {
        connected && tool.canInstall && !busy && jobID == nil && probe?.state == .notInstalled && probe?.os == "Linux"
    }
    private var executablePath: String { ManagedIntegrationActivation.manager + " run " + engine + " cli-hub:" + tool.id + #" --workspace "$PWD" --"# }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: tool.name, detail: tool.localizedDetail, symbol: tool.symbol, metadata: .init(address: tool.isReverseAPIEngineer ? "reverseapi.dev" : "clianything.cc", hashtags: ["#" + tool.category, "#cli"]), embeddedInSection: true)
                Label(tool.badge, systemImage: "cpu")
                if !tool.localizedRequirements.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: cliText("Для работы нужно", "Requirements", "Для роботи потрібно"))
                            .font(.subheadline.weight(.semibold))
                        Text(verbatim: tool.localizedRequirements).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if tool.isReverseAPIEngineer {
                    Text(verbatim: tool.privacyNotice).font(.footnote).foregroundStyle(AppTheme.warning)
                }
                Text(verbatim: "CLI " + tool.version)
                    .font(.caption).foregroundStyle(.secondary)
            }.listRowBackground(AppTheme.cardBackground)
            if probe?.installed == true { ManagedIntegrationToggle(activation: .cli(tool), api: api, directory: directory, parentBusy: busy || jobID != nil) }
            Section {
                if let probe {
                    Label(probe.os + " · " + probe.arch, systemImage: "server.rack")
                    Text(verbatim: probe.cores + " CPU" + (probe.ramKiB.map { " · " + ByteCountFormatter.string(fromByteCount: $0 * 1024, countStyle: .memory) + " RAM" } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if probe.installed {
                        Label(cliText("CLI установлен на сервере", "CLI installed on server", "CLI встановлено на сервері"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(AppTheme.mint)
                        if !tool.isReverseAPIEngineer {
                        Text(verbatim: cliText("Команда запуска из папки проекта (перед использованием проверьте статус и зависимости).", "Launcher from the project directory (check status and dependencies before use).", "Команда запуску з папки проєкту (перевірте стан і залежності перед використанням)."))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: executablePath).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        Text(cliText("Наличие CLI не гарантирует готовность внешней программы или API.", "CLI presence does not guarantee that the software or API is ready.", "Наявність CLI не гарантує готовність зовнішньої програми або API."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    dependencyRows(probe)
                } else if !busy && status.isEmpty {
                    Text(cliText("Состояние CLI не проверено.", "CLI status unverified.", "Стан CLI не перевірено."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if tool.canInstall {
                    if probe?.state == .notInstalled && probe?.os == "Linux" {
                        Button { Task { await prepareInstall() } } label: {
                            IntegrationCredentialActionLabel(title: cliText("Установить", "Install", "Встановити"), busy: busy)
                        }.nativeStretchActionButton().tint(AppTheme.accent).disabled(!mayPrepare)
                    }
                } else {
                    Text(cliText("Автоматическая установка этого инструмента пока недоступна. Требования указаны выше.", "Automatic installation is not available for this entry. See the requirements above.", "Автоматичне встановлення цього інструмента поки недоступне. Вимоги наведено вище."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if jobID != nil {
                    Button(role: .destructive) { Task { await stop() } } label: {
                        Label(cliText("Остановить установку", "Stop installation", "Зупинити встановлення"), systemImage: "stop.circle")
                    }.disabled(!connected)
                }
                if !status.isEmpty {
                    HStack {
                        if busy { ProgressView().controlSize(.small) }
                        Text(verbatim: status).font(.footnote)
                    }
                }
                if !log.isEmpty {
                    DisclosureGroup(cliText("Журнал", "Log", "Журнал")) {
                        Text(verbatim: log).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            } header: {
                Text(cliText("Выбранный сервер", "Selected server", "Вибраний сервер"))
            }.listRowBackground(AppTheme.cardBackground)
            if tool.hasCredentialFields { CLICredentialsSection(tool: tool, api: api) }
            Section {
                if tool.isReverseAPIEngineer {
                    IntegrationDocumentationLink(title: "Reverse API Engineer", destination: URL(string: "https://reverseapi.dev/")!)
                    IntegrationDocumentationLink(title: "PyPI · 0.20.0", destination: URL(string: "https://pypi.org/project/reverse-api-engineer/0.20.0/")!)
                } else {
                    IntegrationDocumentationLink(title: "GitHub · CLI-Anything", destination: URL(string: "https://github.com/HKUDS/CLI-Anything")!)
                    IntegrationDocumentationLink(title: "CLI-Hub", destination: URL(string: "https://clianything.cc/")!)
                }
                Text(cliText("Установка в отдельное окружение Python. Дополнительная программа, API или GPU могут понадобиться отдельно. Установки не синхронизируются между серверами.", "Installs in an isolated Python environment. The underlying application, API or GPU may be needed separately. Installations are not synced between servers.", "Встановлюється в окреме Python-оточення. Додаткова програма, API або GPU можуть знадобитися окремо. Встановлення не синхронізуються між серверами."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .integrationSurface()
        .environment(\.openedPullRefreshRevision, credentialRefreshRevision)
        .refreshable {
            guard connected, !busy else { return }
            credentialRefreshRevision = UUID()
            if jobID != nil { await resume() } else { await check() }
        }
        .navigationTitle(tool.name).navigationBarTitleDisplayMode(.inline)
        .sheet(item: $installPreview) { preview in
            confirmationCard(preview)
                .integrationSheetBackdrop()
                .interactiveDismissDisabled()
        }
        .task(id: scope + "|" + tool.id + "|" + String(connected)) {
            probe = nil; installPreview = nil; status = ""; log = ""
            // A previous check may be unwinding after a reconnect/scope change.
            while busy && !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 200_000_000) }
                catch { return }
            }
            guard connected, !Task.isCancelled else { return }
            await resume()
            // The usual path has no pending installation job. Still read the
            // live server state; an unknown probe is never an Install CTA.
            if jobID == nil && !Task.isCancelled { await check() }
        }

    }

    private func confirmationCard(_ preview: CLIHubInstallPreview) -> some View {
        NavigationStack {
            List {
                Section {
                    Label(tool.name + " · CLI " + tool.version, systemImage: tool.symbol)
                        .font(.headline)
                    Text(verbatim: tool.isReverseAPIEngineer ? cliText("Reverse API Engineer 0.20.0 (PyPI, SHA-256) и Python-зависимости без дополнительных SDK будут установлены в отдельное окружение. При повторной установке управляемое окружение будет пересоздано. Браузер не запускается.", "Reverse API Engineer 0.20.0 (PyPI, SHA-256) and Python dependencies, without extra SDKs, will be installed in a separate environment. Reinstall rebuilds the managed environment. No browser will launch.", "Reverse API Engineer 0.20.0 (PyPI, SHA-256) та Python-залежності без додаткових SDK буде встановлено в окреме середовище. Повторне встановлення відтворює кероване середовище. Браузер не запускається.") : cliText("Код CLI-Anything и Python-пакеты будут установлены в отдельное окружение.", "CLI-Anything and Python packages will be installed in an isolated environment.", "CLI-Anything і пакети Python буде встановлено в окреме середовище."))
                        .font(.footnote).foregroundStyle(.secondary)
                    if tool.isReverseAPIEngineer { Text(verbatim: tool.privacyNotice).font(.footnote).foregroundStyle(AppTheme.warning) }
                } header: { Text(cliText("Будет установлено", "Will be installed", "Буде встановлено")) }
                if !preview.requestedPackages.isEmpty {
                    Section {
                        if preview.resolvedPackages.isEmpty {
                            Text(verbatim: cliText("Новые APT-пакеты не требуются.", "No new APT packages needed.", "Нові APT-пакети не потрібні."))
                        }
                        ForEach(preview.resolvedPackages, id: \.self) { Text(verbatim: $0).font(.subheadline.monospaced()) }
                    } header: { Text(cliText("Системные пакеты APT", "System APT packages", "Системні пакети APT")) } footer: {
                        Text(verbatim: cliText("Установка с правами администратора; существующие пакеты не обновляются и не удаляются.", "Administrator installation; existing packages are not upgraded or removed.", "Встановлення з правами адміністратора; наявні пакети не оновлюються та не видаляються."))
                    }
                }
                Section {
                    LabeledContent(cliText("Загрузка APT", "APT download", "Завантаження APT"),
                        value: preview.downloadBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
                            ?? cliText("Не определён", "Unknown", "Не визначено"))
                    LabeledContent(cliText("CLI и Python-пакеты", "CLI and Python packages", "CLI та пакети Python"),
                        value: cliText("Неизвестно заранее", "Not known yet", "Невідомо заздалегідь"))
                    Text(verbatim: cliText("Точный размер Python-окружения будет показан после установки.", "The actual Python environment size is shown after installation.", "Точний розмір Python-середовища буде показано після встановлення."))
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text(cliText("Размер", "Size", "Розмір")) }
                if !preview.manualRequirements.isEmpty || preview.note != nil {
                    Section {
                        ForEach(preview.manualRequirements, id: \.self) { item in
                            Label(item, systemImage: "exclamationmark.circle").foregroundStyle(AppTheme.warning)
                        }
                        if let note = preview.note { Text(verbatim: note).font(.footnote) }
                    } header: { Text(cliText("Потребуется отдельно", "Required separately", "Потрібно окремо")) }
                }
                Section {
                    Text(verbatim: cliText("Сторонний код выполняется с правами пользователя сервера.", "Third-party code runs with the server user's permissions.", "Сторонній код виконується з правами користувача сервера."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        installPreview = nil
                        Task { await install(preview) }
                    } label: {
                        IntegrationCredentialActionLabel(title: cliText("Установить", "Install", "Встановити"), busy: false)
                    }.nativeStretchActionButton().tint(AppTheme.accent)
                    Button(cliText("Отмена", "Cancel", "Скасувати"), role: .cancel) {
                        installPreview = nil
                        onObserved?(.canceled)
                    }
                }
            }
            .integrationSurface()
            .navigationTitle(cliText("Установка", "Installation", "Встановлення"))
        }
    }

    @ViewBuilder private func dependencyRows(_ probe: CLIHubProbe) -> some View {
        if tool.canInstall {
            if tool.isReverseAPIEngineer {
                dependencyRow("Python 3.11+ + venv", found: probe.python)
                dependencyRow("Node.js 20.19+", found: probe.raeNodeReady == true)
            } else {
                dependencyRow("Python 3 + venv", found: probe.python)
                dependencyRow("Git", found: probe.git)
            }
        }
        ForEach(tool.dependencies, id: \.self) { dependency in
            let name = dependency == "node" ? "Node.js" : dependency
            dependencyRow(name, found: !probe.missing.contains(dependency))
        }
        if tool.id == "browser" {
            if let found = probe.browserFound { dependencyRow("Chrome / Chromium", found: found) }
            Text(verbatim: cliText("DOMShell: расширение в Chrome нужно подключить отдельно.", "DOMShell: connect the Chrome extension separately.", "DOMShell: розширення в Chrome потрібно під’єднати окремо."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func dependencyRow(_ title: String, found: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: found ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(found ? AppTheme.mint : AppTheme.warning)
            Text(verbatim: title)
            Spacer(minLength: 5)
            Text(verbatim: found ? cliText("Найдено", "Found", "Знайдено") : cliText("Не найдено", "Missing", "Не знайдено"))
                .font(.caption).foregroundStyle(.secondary)
        }.font(.subheadline)
    }

    private func start(_ command: String, original: String, readOnly: Bool = false) async throws -> (String, String) {
        guard connected, scope == original else { throw CancellationError() }
        if let api {
            let path = directory.isEmpty ? api.cwd : directory
            let r = try await api.call("terminal/start", ["command": command, "cwd": path, "direct": true, "fullAccess": false], allowWakeRetry: !readOnly)
            guard let id = r["id"] as? String else { throw GatewayError("No CLI job ID") }
            return (id, path)
        }
        let path: String
        if directory.isEmpty { path = try await store.openCodeProjectsRoot() }
        else { path = directory }
        guard scope == original, path.hasPrefix("/"), path != "/" else { throw CancellationError() }
        let shell = try await store.createShell(command: command, directory: path)
        return (shell.id, path)
    }

    private func poll(_ id: String, path: String, original: String, timeout: TimeInterval? = nil, readOnly: Bool = false) async throws -> Bool {
        var cursor = 0
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        while !Task.isCancelled, scope == original, connected {
            if let deadline, Date() >= deadline { throw GatewayError("Сервер не завершил подготовку вовремя.") }
            let running: Bool
            let success: Bool
            if let api {
                let r = try await api.call("terminal/status", ["id": id], allowWakeRetry: !readOnly)
                guard scope == original else { throw CancellationError() }
                log = String((r["output"] as? String ?? "").suffix(20000))
                running = r["state"] as? String == "running"
                success = r["state"] as? String == "finished" && r["exitCode"] as? Int == 0
            } else {
                let r = try await store.shellStatus(id: id, directory: path)
                guard scope == original else { throw CancellationError() }
                running = r.isRunning || ["queued", "pending", "starting"].contains(r.status); success = !running && !r.failed && (r.exit == nil || r.exit == 0)
                repeat {
                    let page = try await store.shellOutput(id: id, directory: path, cursor: cursor)
                    guard scope == original else { throw CancellationError() }
                    if page.cursor <= cursor {
                        if cursor == 0 && !page.output.isEmpty { log = String(page.output.suffix(20000)) }
                        break
                    }
                    cursor = page.cursor; log = String((log + page.output).suffix(20000))
                } while !running
            }
            if !running { return success }
            try await Task.sleep(nanoseconds: readOnly ? 500_000_000 : 1_500_000_000)
        }
        throw CancellationError()
    }

    private func readOnlyJob(_ command: String, original: String) async throws -> String {
        log = ""
        let (id, path) = try await start(command, original: original, readOnly: true)
        do {
            let success = try await poll(id, path: path, original: original, timeout: 45, readOnly: true)
            if api == nil, scope == original { try? await store.stopShell(id: id, directory: path) }
            guard success else { throw GatewayError(log.isEmpty ? "Не удалось подготовить установку." : log) }
            return log
        } catch {
            if scope == original && connected {
                if let api { _ = try? await api.call("terminal/stop", ["id": id], allowWakeRetry: false) }
                else { try? await store.stopShell(id: id, directory: path) }
            }
            throw error
        }
    }

    private func check() async {
        guard connected, !busy, jobID == nil else { return }
        let original = scope
        busy = true; log = ""; probe = nil
        status = cliText("Проверяем сервер…", "Checking server…", "Перевіряємо сервер…")
        defer { busy = false }
        do {
            let output = try await readOnlyJob(CLIHubCatalog.check(tool, engine: engine), original: original)
            guard let result = CLIHubProbe(output, expectsManagedStatus: tool.canInstall) else { throw GatewayError("Не удалось прочитать состояние сервера") }
            guard scope == original, !Task.isCancelled else { return }
            probe = result; log = ""; status = ""
            onObserved?(result.installed ? .installed : (result.os != "Linux" || !tool.canInstall ? .unsupported : .notConfigured))
        } catch {
            guard !Task.isCancelled, scope == original else { return }
            if log.isEmpty { log = error.localizedDescription }
            status = cliText("Не удалось проверить сервер.", "Could not check the server.", "Не вдалося перевірити сервер.")
            onObserved?(.unverified)
        }
    }

    private func prepareInstall() async {
        guard mayPrepare else { return }
        let original = scope
        await check()
        guard scope == original, !Task.isCancelled, let probe, probe.state == .notInstalled else { return }
        guard probe.os == "Linux" else { status = cliText("Нужен Linux-сервер.", "Linux server required.", "Потрібен Linux-сервер."); return }
        if tool.isReverseAPIEngineer && !probe.python {
            status = cliText("Нужен Python 3.11+ с venv. Установите отдельно и повторите.", "Python 3.11+ with venv is required. Install it separately and retry.", "Потрібен Python 3.11+ з venv. Встановіть окремо й повторіть.")
            return
        }
        var packages: [String] = []
        if !tool.isReverseAPIEngineer {
            if !probe.python { packages += ["python3", "python3-venv"] }
            if !probe.git { packages.append("git") }
        }
        var manual = probe.missing
        if !probe.missing.isEmpty && !tool.packages.isEmpty && probe.apt {
            packages += tool.packages
            // The reviewed package list provides the corresponding external commands.
            manual = []
        }
        if tool.isReverseAPIEngineer {
            if probe.raeNodeReady != true { manual.append("Node.js 20.19+") }
            manual.append(tool.localizedRequirements)
        } else if tool.id == "browser" {
            if probe.browserFound != true { manual.append("Chrome / Chromium") }
            manual.append("DOMShell extension")
        } else if !tool.localizedRequirements.isEmpty && (tool.compatibility == .service || tool.compatibility == .manual || tool.dependencies.isEmpty) {
            manual.append(tool.localizedRequirements)
        }
        if !packages.isEmpty && !probe.apt {
            status = probe.nativeHint.flatMap { $0.isEmpty ? nil : $0 } ?? cliText("Не хватает Python или Git; автоматическая установка APT недоступна.", "Python or Git is missing and APT installation is unavailable.", "Бракує Python або Git; автоматичне встановлення APT недоступне.")
            return
        }
        packages = Array(Set(packages)).sorted()
        if packages.isEmpty {
            installPreview = CLIHubInstallPreview(scope: original, requestedPackages: [], resolvedPackages: [],
                                                  hash: nil, downloadBytes: 0, manualRequirements: Array(Set(manual)).sorted(), note: nil)
            return
        }
        guard let command = CLIHubCatalog.plan(tool, packages: packages) else { return }
        busy = true
        status = cliText("Рассчитываем размер загрузки…", "Calculating download size…", "Розраховуємо розмір завантаження…")
        defer { busy = false }
        do {
            let output = try await readOnlyJob(command, original: original)
            let lines = output.components(separatedBy: .newlines)
            func value(_ key: String) -> String? { lines.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } }
            guard lines.contains("OPENED_CLI_PLAN_OK"), let hash = value("OPENED_CLI_APT_HASH"), hash.count == 64 else {
                throw GatewayError("Не удалось рассчитать список APT-пакетов.")
            }
            guard scope == original, !Task.isCancelled else { return }
            let resolved = lines.filter { $0.hasPrefix("OPENED_CLI_APT_PACKAGE=") }.map { String($0.dropFirst("OPENED_CLI_APT_PACKAGE=".count)) }
            guard let count = value("OPENED_CLI_APT_COUNT").flatMap({ Int($0) }), count == resolved.count else {
                throw GatewayError("Список пакетов APT получен не полностью.")
            }
            installPreview = CLIHubInstallPreview(scope: original, requestedPackages: packages, resolvedPackages: Array(Set(resolved)).sorted(),
                hash: hash, downloadBytes: value("OPENED_CLI_APT_BYTES").flatMap { Int64($0) }, manualRequirements: Array(Set(manual)).sorted(), note: nil)
            status = ""; log = ""
        } catch {
            if scope == original && !Task.isCancelled {
                status = cliText("Не удалось рассчитать APT. Обновите списки пакетов сервера или проверьте журнал.", "Could not resolve APT packages. Update the server package lists or check the log.", "Не вдалося розрахувати пакети APT. Оновіть списки пакетів сервера або перевірте журнал.")
            }
        }
    }

    private func install(_ preview: CLIHubInstallPreview) async {
        guard mayPrepare, scope == preview.scope,
              let command = CLIHubCatalog.install(tool, engine: engine, packages: preview.requestedPackages, approvedPlanHash: preview.hash) else { return }
        let original = scope, savedKey = key
        busy = true; log = ""
        status = cliText("Устанавливаем…", "Installing…", "Встановлюємо…")
        do {
            let (id, path) = try await start(command, original: original)
            UserDefaults.standard.set(id, forKey: savedKey + ".job")
            UserDefaults.standard.set(path, forKey: savedKey + ".directory")
            guard scope == original else { throw CancellationError() }
            jobID = id; jobDirectory = path
            try await finish(id, path: path, original: original, savedKey: savedKey)
        } catch {
            if !Task.isCancelled && scope == original { status = error.localizedDescription; onObserved?(.unverified) }
        }
        busy = false
        if jobID == nil && scope == original && !Task.isCancelled && status.hasPrefix(cliText("Установка завершена", "Installation complete", "Встановлення завершено")) {
            let result = status
            await check()
            if probe?.installed == true { status = result }
        }
    }

    private func resume() async {
        guard !busy, connected else { return }
        let savedKey = key, original = scope
        jobID = UserDefaults.standard.string(forKey: savedKey + ".job")
        jobDirectory = UserDefaults.standard.string(forKey: savedKey + ".directory") ?? ""
        guard let id = jobID else { return }
        busy = true; log = ""
        status = cliText("Проверяем установку…", "Checking installation…", "Перевіряємо встановлення…")
        defer { busy = false }
        do { try await finish(id, path: jobDirectory, original: original, savedKey: savedKey) }
        catch {
            if !Task.isCancelled && scope == original { status = error.localizedDescription; onObserved?(.unverified) }
        }
    }

    private func finish(_ id: String, path: String, original: String, savedKey: String) async throws {
        let success = try await poll(id, path: path, original: original)
        guard scope == original else { throw CancellationError() }
        UserDefaults.standard.removeObject(forKey: savedKey + ".job")
        UserDefaults.standard.removeObject(forKey: savedKey + ".directory")
        jobID = nil
        let verified = success && log.components(separatedBy: .newlines).contains("OPENED_CLI_INSTALL_OK")
        status = verified ? cliText("Установка завершена", "Installation complete", "Встановлення завершено") : cliText("Установка не подтверждена. Проверьте журнал.", "Installation not verified. Check the log.", "Встановлення не підтверджено. Перевірте журнал.")
        if verified, let line = log.components(separatedBy: .newlines).first(where: { $0.hasPrefix("OPENED_CLI_INSTALLED_KIB=") }),
           let kib = Int64(line.dropFirst("OPENED_CLI_INSTALLED_KIB=".count)), kib >= 0, kib <= Int64.max / 1024 {
            status += " · CLI: " + ByteCountFormatter.string(fromByteCount: kib * 1024, countStyle: .file)
        }
        onObserved?(verified ? .installed : .unverified)
    }

    private func stop() async {
        guard let id = jobID, connected else { return }
        let original = scope
        do {
            if let api { _ = try await api.call("terminal/stop", ["id": id]) }
            else { try await store.stopShell(id: id, directory: jobDirectory) }
            guard original == scope else { return }
            onObserved?(.canceled)
            status = cliText("Запрошена остановка", "Stop requested", "Запитано зупинку")
            if !busy { await resume() }
        } catch { status = error.localizedDescription }
    }
}
