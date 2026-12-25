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
        case .manual: return cliText("Проверить зависимости", "Check requirements", "Перевірити залежності")
        case .platform: return cliText("Другая платформа", "Other platform", "Інша платформа")
        }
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
    @State private var installed: Set<String> = []
    @State private var inventoryChecked = false
    @State private var checkingInventory = false
    @State private var inventoryError = ""
    private var scope: String { api?.menuReceiptScope ?? store.menuReceiptScope }
    private var connected: Bool { api.map { $0.ready && $0.terminalToolsSupported } ?? (store.connection != nil) }

    private var visible: [CLIHubTool] {
        let search = CatalogQuery(query)
        return CLIHubCatalog.tools.filter {
            (!readyOnly || $0.canInstall) &&
                search.matches([$0.id, $0.name, $0.detail, $0.requirements, $0.category, $0.badge])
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
                    .navigationTitle("CLI-Hub")
            }
        } else {
            List {
                Section {
                    IntegrationDetailHeader(title: "CLI-Hub", detail: cliText("Программы и командные инструменты для агента. Устанавливаются отдельно на выбранный сервер.", "Apps and command-line tools for the agent. Install individually on the selected server.", "Програми й командні інструменти для агента. Встановлюються окремо на вибраний сервер."), symbol: "terminal", metadata: .init(address: "clianything.cc", hashtags: ["#cli", "#local", "#agent"]))
                    IntegrationDocumentationLink(title: cliText("Открыть каталог CLI-Hub", "Open CLI-Hub catalog", "Відкрити каталог CLI-Hub"), destination: URL(string: "https://clianything.cc/")!)
                }
                Section {
                    CatalogSearchField(text: $query, placeholder: cliText("Название или категория", "Name or category", "Назва або категорія"))
                    Toggle(cliText("Доступна установка в приложении", "Installable in the app", "Доступне встановлення в застосунку"), isOn: $readyOnly)
                        .tint(AppTheme.accent)
                }
                Section {
                    Button {
                        Task { await refreshInventory() }
                    } label: {
                        HStack {
                            if checkingInventory { ProgressView().controlSize(.small) }
                            else { Image(systemName: "arrow.clockwise") }
                            Text(cliText("Проверить установленные на сервере", "Check installed on server", "Перевірити встановлені на сервері"))
                        }
                    }.disabled(!connected || checkingInventory)
                    if inventoryChecked && installed.isEmpty {
                        Text(cliText("Установленных CLI не обнаружено.", "No managed CLIs found.", "Встановлених CLI не виявлено."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !inventoryError.isEmpty { Text(verbatim: inventoryError).font(.footnote).foregroundStyle(.secondary) }
                    ForEach(visible.filter { installed.contains($0.id) }) { tool in row(tool) }
                } header: {
                    Text(cliText("Установленные", "Installed", "Встановлені"))
                }
                Section {
                    ForEach(visible.filter { !installed.contains($0.id) }) { tool in row(tool) }
                    if visible.isEmpty {
                        Text(cliText("Ничего не найдено", "No results", "Нічого не знайдено"))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(verbatim: cliText("Каталог", "Catalog", "Каталог") + " · " + String(visible.count))
                } footer: {
                    Text(verbatim: cliText("Снимок официального каталога: ", "Official registry snapshot: ", "Знімок офіційного каталогу: ") + CLIHubCatalog.registryDate)
                }
            }
            .settingsSurface()
            .tint(AppTheme.accent)
            .navigationTitle(cliText("CLI-инструменты", "CLI tools", "CLI-інструменти"))
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .task(id: scope) {
                installed = []; inventoryChecked = false; inventoryError = ""
            }
        }
    }

    private func row(_ tool: CLIHubTool) -> some View {
        NavigationLink {
            CLIHubDetail(tool: tool, api: api, directory: directory, onObserved: { state in
                if state == .installed { installed.insert(tool.id) }
                else if state == .notConfigured { installed.remove(tool.id) }
            })
        } label: {
            IntegrationCatalogRow(title: tool.name, detail: tool.badge + " · " + tool.detail,
                symbol: tool.symbol, metadata: .init(hashtags: ["#" + tool.category, tool.canInstall ? "#cli" : "#manual"]))
        }
    }

    @MainActor private func refreshInventory() async {
        guard connected && !checkingInventory else { return }
        let original = scope
        checkingInventory = true; inventoryError = ""; installed = []; inventoryChecked = false
        defer { checkingInventory = false }
        do {
            var output = ""
            if let api {
                let start = try await api.call("terminal/start", ["command": CLIHubCatalog.inventory, "cwd": directory, "direct": true, "fullAccess": false])
                guard let id = start["id"] as? String else { throw GatewayError("No CLI inventory job") }
                while scope == original && !Task.isCancelled {
                    let state = try await api.call("terminal/status", ["id": id])
                    output = state["output"] as? String ?? ""
                    if state["state"] as? String != "running" { break }
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
            } else {
                let path: String
                if directory.isEmpty { path = try await store.openCodeProjectsRoot() }
                else { path = directory }
                guard scope == original, path.hasPrefix("/"), path != "/" else { throw CancellationError() }
                let job = try await store.createShell(command: CLIHubCatalog.inventory, directory: path)
                while scope == original && !Task.isCancelled {
                    let state = try await store.shellStatus(id: job.id, directory: path)
                    if !state.isRunning {
                        let page = try await store.shellOutput(id: job.id, directory: path, cursor: 0)
                        output = page.output
                        break
                    }
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            guard scope == original && !Task.isCancelled else { return }
            let lines = output.components(separatedBy: .newlines)
            guard lines.contains("OPENED_CLI_INVENTORY_OK") else { throw GatewayError("CLI inventory not verified") }
            installed = Set(lines.filter { $0.hasPrefix("OPENED_CLI_FOUND=") }.map { String($0.dropFirst("OPENED_CLI_FOUND=".count)) }.filter { CLIHubCatalog.tool($0)?.canInstall == true })
            inventoryChecked = true
        } catch {
            if scope == original && !Task.isCancelled { inventoryError = error.localizedDescription }
        }
    }
}

private struct CLIHubProbe {
    let os: String
    let arch: String
    let cores: String
    let ramKiB: Int64?
    let python: Bool
    let git: Bool
    let apt: Bool
    let missing: [String]
    let installed: Bool

    init?(_ output: String) {
        let lines = output.components(separatedBy: .newlines)
        func value(_ key: String) -> String? {
            lines.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
        }
        guard let os = value("OPENED_CLI_OS"), let arch = value("OPENED_CLI_ARCH") else { return nil }
        self.os = os; self.arch = arch
        cores = value("OPENED_CLI_CORES") ?? "—"
        ramKiB = value("OPENED_CLI_RAM").flatMap { Int64($0) }
        python = value("OPENED_CLI_PYTHON") == "1"
        git = value("OPENED_CLI_GIT") == "1"
        apt = value("OPENED_CLI_APT") == "1"
        installed = value("OPENED_CLI_INSTALLED") == "1"
        missing = lines.filter { $0.hasPrefix("OPENED_CLI_MISSING=") }.map { String($0.dropFirst("OPENED_CLI_MISSING=".count)) }
    }
}

@MainActor
private struct CLIHubDetail: View {
    let tool: CLIHubTool
    let api: CodexGateway?
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @State private var probe: CLIHubProbe?
    @State private var busy = false
    @State private var confirm = false
    @State private var confirmationScope = ""
    @State private var approvedDependencies = false
    @State private var installDependencies = false
    @State private var status = ""
    @State private var log = ""
    @State private var jobID: String?
    @State private var jobDirectory = ""

    private var scope: String { api?.menuReceiptScope ?? store.menuReceiptScope }
    private var key: String { OpenCodeXtool.key(scope, "cli-hub." + tool.id) }
    private var connected: Bool { api.map { $0.ready && $0.terminalToolsSupported } ?? (store.connection != nil) }
    private var needsBase: Bool { probe.map { !$0.python || !$0.git } ?? false }
    private var aptAvailable: Bool { probe?.apt == true && (needsBase || (!tool.packages.isEmpty && !(probe?.missing.isEmpty ?? true))) }
    private var mayInstall: Bool {
        connected && tool.canInstall && probe?.os == "Linux" && probe?.installed != true && !busy && jobID == nil &&
            (!needsBase || (aptAvailable && installDependencies))
    }
    private var executablePath: String { "$HOME/" + tool.relativeExecutable }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: tool.name, detail: tool.detail, symbol: tool.symbol, metadata: .init(address: "clianything.cc", hashtags: ["#" + tool.category, "#cli"]))
                Label(tool.badge, systemImage: "cpu")
                if !tool.requirements.isEmpty {
                    Text(verbatim: tool.requirements).font(.footnote).foregroundStyle(.secondary)
                }
                Text(verbatim: "CLI " + tool.version)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                if let probe {
                    Label(probe.os + " · " + probe.arch, systemImage: "server.rack")
                    Text(verbatim: probe.cores + " CPU" + (probe.ramKiB.map { " · " + ByteCountFormatter.string(fromByteCount: $0 * 1024, countStyle: .memory) + " RAM" } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if probe.installed {
                        Label(cliText("CLI установлен на сервере", "CLI installed on server", "CLI встановлено на сервері"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(AppTheme.mint)
                        Text(verbatim: executablePath).font(.caption.monospaced()).textSelection(.enabled)
                        Text(cliText("Наличие CLI не гарантирует готовность внешней программы или API.", "CLI presence does not guarantee that the software or API is ready.", "Наявність CLI не гарантує готовність зовнішньої програми або API."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if needsBase || !probe.missing.isEmpty {
                        let missing = (probe.python ? [] : ["python3 + venv"]) + (probe.git ? [] : ["git"]) + probe.missing
                        Text(verbatim: cliText("Отсутствует: ", "Missing: ", "Відсутнє: ") + missing.joined(separator: ", "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if aptAvailable {
                        Toggle(cliText("Установить зависимости APT", "Install APT dependencies", "Встановити залежності APT"), isOn: $installDependencies)
                            .tint(AppTheme.accent)
                        Text(verbatim: (["python3", "python3-venv", "git"] + tool.packages).joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text(cliText("Совместимость ещё не проверена.", "Compatibility not checked yet.", "Сумісність ще не перевірено."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    Task { await check() }
                } label: {
                    Label(cliText("Проверить сервер", "Check server", "Перевірити сервер"), systemImage: "arrow.clockwise")
                }.disabled(!connected || busy || jobID != nil)
                if tool.canInstall {
                    Button { confirmationScope = scope; approvedDependencies = installDependencies; confirm = true } label: {
                        IntegrationCredentialActionLabel(title: cliText("Установить CLI", "Install CLI", "Встановити CLI"), busy: busy)
                    }.buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(!mayInstall)
                } else {
                    Text(cliText("Эта запись доступна для просмотра; автоматическая установка не проверена.", "Catalog only; automatic installation has not been reviewed.", "Цей запис доступний для перегляду; автоматичне встановлення не перевірено."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if jobID != nil {
                    if !busy {
                        Button(cliText("Проверить установку", "Check installation", "Перевірити встановлення")) {
                            Task { await resume() }
                        }.disabled(!connected)
                    }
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
            }
            Section {
                IntegrationDocumentationLink(title: "GitHub · CLI-Anything", destination: URL(string: "https://github.com/HKUDS/CLI-Anything")!)
                IntegrationDocumentationLink(title: "CLI-Hub", destination: URL(string: "https://clianything.cc/")!)
                Text(cliText("Установка в отдельное окружение Python. Дополнительная программа, API или GPU могут понадобиться отдельно. Установки не синхронизируются между серверами.", "Installs in an isolated Python environment. The underlying application, API or GPU may be needed separately. Installations are not synced between servers.", "Встановлюється в окреме Python-оточення. Додаткова програма, API або GPU можуть знадобитися окремо. Встановлення не синхронізуються між серверами."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .integrationSurface()
        .navigationTitle(tool.name).navigationBarTitleDisplayMode(.inline)
        .alert(cliText("Установить на сервер?", "Install on server?", "Встановити на сервер?"), isPresented: $confirm) {
            Button(cliText("Установить", "Install", "Встановити")) { Task { await install() } }
            Button(cliText("Отмена", "Cancel", "Скасувати"), role: .cancel) { onObserved?(.canceled) }
        } message: {
            Text(verbatim: tool.name + "\n" + cliText("Будет загружен код CLI-Anything с GitHub и зависимости Python. Сторонний код выполняется с правами пользователя сервера.", "Downloads CLI-Anything from GitHub and Python dependencies. Third-party code runs with the server user's permissions.", "Завантажиться код CLI-Anything з GitHub та залежності Python. Сторонній код виконується з правами користувача сервера.") +
                (installDependencies ? "\n" + cliText("APT с правами администратора: ", "APT with administrator permissions: ", "APT з правами адміністратора: ") + (["python3", "python3-venv", "git"] + tool.packages).joined(separator: ", ") : ""))
        }
        .task(id: scope) {
            probe = nil; installDependencies = false
            await resume()
            if jobID == nil && connected && !Task.isCancelled { await check() }
        }
    }

    private func start(_ command: String, original: String) async throws -> (String, String) {
        guard connected, scope == original else { throw CancellationError() }
        if let api {
            let r = try await api.call("terminal/start", ["command": command, "cwd": directory, "direct": true, "fullAccess": false])
            guard let id = r["id"] as? String else { throw GatewayError("No CLI job ID") }
            return (id, directory)
        }
        let path: String
        if directory.isEmpty { path = try await store.openCodeProjectsRoot() }
        else { path = directory }
        guard scope == original, path.hasPrefix("/"), path != "/" else { throw CancellationError() }
        let shell = try await store.createShell(command: command, directory: path)
        return (shell.id, path)
    }

    private func poll(_ id: String, path: String, original: String) async throws -> Bool {
        var cursor = 0
        while !Task.isCancelled, scope == original {
            let running: Bool
            let success: Bool
            if let api {
                let r = try await api.call("terminal/status", ["id": id])
                guard scope == original else { throw CancellationError() }
                log = String((r["output"] as? String ?? "").suffix(20000))
                running = r["state"] as? String == "running"
                success = r["state"] as? String == "finished" && r["exitCode"] as? Int == 0
            } else {
                let r = try await store.shellStatus(id: id, directory: path)
                guard scope == original else { throw CancellationError() }
                running = r.isRunning; success = !running && r.exit == 0 && !r.failed
                repeat {
                    let page = try await store.shellOutput(id: id, directory: path, cursor: cursor)
                    guard scope == original else { throw CancellationError() }
                    guard page.cursor > cursor else { break }
                    cursor = page.cursor; log = String((log + page.output).suffix(20000))
                } while !running
            }
            if !running { return success }
            try await Task.sleep(nanoseconds: 1_500_000_000)
        }
        throw CancellationError()
    }

    private func check() async {
        guard connected, !busy, jobID == nil else { return }
        let original = scope
        busy = true; log = ""; probe = nil
        status = cliText("Проверяем сервер…", "Checking server…", "Перевіряємо сервер…")
        defer { busy = false }
        do {
            let (id, path) = try await start(CLIHubCatalog.check(tool), original: original)
            let success = try await poll(id, path: path, original: original)
            guard success, let result = CLIHubProbe(log) else { throw GatewayError("Could not verify CLI environment") }
            probe = result; log = ""; status = ""
            onObserved?(result.installed ? .installed : (result.os != "Linux" || !tool.canInstall ? .unsupported : .notConfigured))
        } catch {
            guard !Task.isCancelled, scope == original else { return }
            status = error.localizedDescription; onObserved?(.unverified)
        }
    }

    private func install() async {
        guard mayInstall, scope == confirmationScope, approvedDependencies == installDependencies,
              let command = CLIHubCatalog.install(tool, installDependencies: approvedDependencies) else { return }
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
        if jobID == nil && scope == original && !Task.isCancelled && status == cliText("Установка завершена", "Installation complete", "Встановлення завершено") { await check() }
    }

    private func resume() async {
        guard !busy, connected else { return }
        let savedKey = key, original = scope
        jobID = UserDefaults.standard.string(forKey: savedKey + ".job")
        jobDirectory = UserDefaults.standard.string(forKey: savedKey + ".directory") ?? ""
        guard let id = jobID else { return }
        busy = true; log = ""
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
