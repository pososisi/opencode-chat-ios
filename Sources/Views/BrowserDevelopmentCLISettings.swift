import SwiftUI

@MainActor
struct BrowserDevelopmentCLISettings: View {
    let tool: BrowserDevelopmentCLI
    let api: CodexGateway?
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var busyID: UUID?
    private var busy: Bool { busyID != nil }
    @State private var stopInProgress = false
    @State private var stopRequested: String?
    @State private var installed = false
    @State private var checked = false
    @State private var ready = false
    @State private var confirm = false
    @State private var confirmationScope: String?
    @State private var jobID: String?
    @State private var jobDirectory = ""
    @State private var status = ""
    @State private var lostJob = false
    @State private var resetConfirm = false
    private var engine: String { api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode") }
    private var scope: String { api?.nativeAuthScope ?? store.menuReceiptScope }
    private var key: String { OpenCodeXtool.key(scope, "browser-development." + tool.rawValue) }
    private var connected: Bool { api.map { $0.ready && $0.isNetworkActive && $0.terminalToolsSupported } ?? (store.connection != nil && store.isNetworkActive) }
    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: tool.title, detail: t("Инструменты разработки для отдельного тестового браузера.", "Development tools for a separate test browser.", "Інструменти розробки для окремого тестового браузера."), symbol: "terminal", metadata: .service(tool.rawValue), embeddedInSection: true)
                Text(verbatim: tool.package + "@" + tool.version + " · " + tool.license).font(.footnote.monospaced())
                Text(verbatim: tool.nodeRequirement + " · npm · curl").font(.footnote).foregroundStyle(.secondary)
                Text(verbatim: t("Устанавливается только закреплённый CLI и зависимости npm. Браузер не скачивается и не запускается. Нужны отдельное разрешение владельца, тестовый профиль и проверка совместимости браузера. Не подключайтесь к личным сессиям.", "Installs only the pinned CLI and npm dependencies. No browser is downloaded or launched. Browser use needs separate owner approval, a test profile and compatibility checks. Do not attach to personal sessions.", "Встановлюється лише закріплений CLI та залежності npm. Браузер не завантажується й не запускається. Для роботи потрібні окремий дозвіл власника, тестовий профіль і перевірка сумісності браузера. Не під’єднуйтесь до особистих сесій."))
                    .font(.footnote).foregroundStyle(.secondary)
            }.listRowBackground(AppTheme.cardBackground)
            if installed { ManagedIntegrationToggle(activation: .browser(tool), api: api, directory: directory, parentBusy: busy || jobID != nil) }
            Section {
                if installed {
                    Label(t("CLI установлен", "CLI installed", "CLI встановлено"), systemImage: "checkmark.circle.fill").foregroundStyle(AppTheme.mint)
                    Text(verbatim: tool.executablePath + " run " + engine + " " + tool.rawValue + " --workspace … --").font(.caption.monospaced()).textSelection(.enabled)
                    Text(verbatim: t("Версия и файл CLI проверены. Браузер, сервер MCP и запуск не проверялись.", "CLI version and file verified. Browser, MCP server and runtime have not been tested.", "Версія та файл CLI перевірені. Браузер, сервер MCP і запуск не перевірялися.")).font(.caption).foregroundStyle(.secondary)
                }
                if checked && !ready { Text(verbatim: t("Нужны совместимые Node.js, npm и curl на Linux. Установите их отдельно.", "Compatible Node.js, npm and curl on Linux are required. Install them separately.", "Потрібні сумісні Node.js, npm і curl на Linux. Встановіть їх окремо.")).font(.caption).foregroundStyle(AppTheme.warning) }
                if !installed && jobID == nil {
                    Button { Task { await prepare() } } label: { IntegrationCredentialActionLabel(title: t("Установить CLI", "Install CLI", "Встановити CLI"), busy: busy) }
                        .nativeStretchActionButton().tint(AppTheme.accent).disabled(!connected || busy)
                }
                if jobID == nil { Button(t("Проверить состояние", "Check status", "Перевірити стан")) { Task { await check() } }.disabled(!connected || busy) }
                else {
                    if !busy { Button(t("Проверить установку", "Check installation", "Перевірити встановлення")) { Task { await resume() } }.disabled(!connected) }
                    Button(t("Остановить установку", "Stop installation", "Зупинити встановлення"), role: .destructive) { Task { await stop() } }.disabled(!connected || stopInProgress || stopRequested == jobID)
                    if lostJob && !busy {
                        Button(t("Сбросить отслеживание", "Reset tracking", "Скинути відстеження")) { confirmationScope = scope; resetConfirm = true }.disabled(!connected)
                    }
                }
                if busy { ProgressView().controlSize(.small) }
                if !status.isEmpty { Text(verbatim: status).font(.footnote).foregroundStyle(.secondary) }
                if !connected { Text(verbatim: t("Сервер не предоставил доступ к разрешённому терминалу.", "The server has not provided authorized terminal access.", "Сервер не надав доступ до дозволеного термінала.")).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text(verbatim: t("Выбранный сервер", "Selected server", "Вибраний сервер")) }
            Section {
                if tool == .chrome {
                    Text(verbatim: t("Chrome DevTools: для будущего разрешённого запуска используйте новый изолированный headless браузер, ограничение workspace, уникальную сессию и отключение телеметрии. Не используйте default daemon, attach или существующий профиль.", "Chrome DevTools: for a future approved run, use a fresh isolated headless browser, a workspace restriction, a unique session and disabled telemetry. Never use the default daemon, attach or an existing profile.", "Chrome DevTools: для майбутнього дозволеного запуску використовуйте новий ізольований headless браузер, обмеження workspace, унікальну сесію та вимкнену телеметрію. Не використовуйте default daemon, attach або наявний профіль."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                IntegrationDocumentationLink(title: tool.title, destination: URL(string: tool.source)!)
            }
        }
        .integrationSurface().navigationTitle(tool.title).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(t("Установить CLI?", "Install CLI?", "Встановити CLI?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(t("Подтвердить установку", "Confirm installation", "Підтвердити встановлення")) { Task { await install() } }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) { confirmationScope = nil; onObserved?(.canceled) }
        } message: {
            Text(verbatim: tool.package + "@" + tool.version + " · " + t("npm-зависимости, общий размер неизвестен заранее. Без sudo, глобальной установки, install-скриптов и браузера. Повторная установка пересоздаёт управляемые зависимости. Запуск через обязательный изолятор; сеть общая.", "npm dependencies; total size unknown in advance. No sudo, global installation, install scripts or browser. Reinstall rebuilds managed dependencies. Launch through mandatory isolation; network is shared.", "npm-залежності; загальний розмір невідомий заздалегідь. Без sudo, глобального встановлення, install-скриптів та браузера. Повторне встановлення відтворює керовані залежності. Запуск через обов’язковий ізолятор; мережа спільна."))
        }
        .alert(t("Сбросить отслеживание?", "Reset tracking?", "Скинути відстеження?"), isPresented: $resetConfirm) {
            Button(t("Сбросить", "Reset", "Скинути"), role: .destructive) {
                guard confirmationScope == scope, !busy, lostJob else { return }
                clearTrackedJob(key)
                Task { await check() }
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: t("Это не останавливает возможную старую установку. Сначала проверим состояние CLI.", "This does not stop a possibly running installation. We'll check the CLI status first.", "Це не зупиняє можливе попереднє встановлення. Спочатку перевіримо стан CLI."))
        }
        .task(id: scope) {
            busyID = nil; stopInProgress = false; stopRequested = nil
            confirm = false; resetConfirm = false
            installed = false; checked = false; ready = false; status = ""; confirmationScope = nil; lostJob = false
            jobID = UserDefaults.standard.string(forKey: key + ".job")
            jobDirectory = UserDefaults.standard.string(forKey: key + ".directory") ?? ""
            if jobID != nil { await resume() } else { await check() }
        }
    }
    private func clearTrackedJob(_ savedKey: String) {
        UserDefaults.standard.removeObject(forKey: savedKey + ".job")
        UserDefaults.standard.removeObject(forKey: savedKey + ".directory")
        jobID = nil; jobDirectory = ""; lostJob = false; stopRequested = nil
    }
    private func prepare() async {
        let original = scope
        await check()
        guard original == scope, checked, ready, !installed, !busy, jobID == nil else { return }
        confirmationScope = original; confirm = true
    }
    private func check() async {
        guard connected, !busy, jobID == nil else { return }
        let original = scope, operation = UUID(); busyID = operation; checked = false; installed = false; ready = false; status = t("Проверяем сервер…", "Checking server…", "Перевіряємо сервер…")
        defer { if busyID == operation { busyID = nil } }
        do {
            let (id,path) = try await start(tool.probeScript(engine: engine), original: original)
            let result: (Bool,String)
            do {
                result = try await poll(id, path: path, original: original, seconds: 30)
            } catch {
                if scope == original {
                    if let api { _ = try? await api.call("terminal/stop", ["id":id], allowWakeRetry: false) }
                    else { try? await store.stopShell(id: id, directory: path) }
                }
                throw error
            }
            if api == nil, scope == original { try? await store.stopShell(id: id, directory: path) }
            guard scope == original, busyID == operation, !Task.isCancelled, result.0 else { throw GatewayError("Unverified CLI status") }
            let lines = result.1.components(separatedBy: .newlines)
            guard lines.contains("OPENED_BROWSER_CLI_PROBE_OK") else { throw GatewayError("Missing CLI status") }
            checked = true; ready = lines.contains("OPENED_BROWSER_CLI_OS=Linux") && lines.contains("OPENED_BROWSER_CLI_NODE=1") && lines.contains("OPENED_BROWSER_CLI_NPM=1") && lines.contains("OPENED_BROWSER_CLI_CURL=1")
            installed = lines.contains("OPENED_BROWSER_CLI_INSTALLED=1")
            status = installed ? "" : t("Не установлен", "Not installed", "Не встановлено")
            onObserved?(installed ? .installed : .notConfigured)
        } catch { if scope == original && busyID == operation && !Task.isCancelled { status = t("Не удалось проверить сервер.", "Could not check server.", "Не вдалося перевірити сервер."); onObserved?(.unverified) } }
    }
    private func install() async {
        guard connected, !busy, jobID == nil, confirmationScope == scope, checked, ready else { return }
        let original = scope, operation = UUID()
        let savedKey = key; confirmationScope = nil; busyID = operation; status = t("Установка…", "Installing…", "Встановлення…")
        defer { if busyID == operation { busyID = nil } }
        var startedID: String?
        do {
            let (id,path) = try await start(tool.installScript(engine: engine), original: original)
            startedID = id
            // Persist the original scoped server job before observing it again.
            UserDefaults.standard.set(id, forKey: savedKey + ".job"); UserDefaults.standard.set(path, forKey: savedKey + ".directory")
            guard scope == original, busyID == operation, !Task.isCancelled else { return }
            jobID = id; jobDirectory = path
            try await settle(id, path: path, original: original, savedKey: savedKey, operation: operation)
        } catch { if scope == original && busyID == operation && !Task.isCancelled && (startedID == nil || jobID == startedID) { lostJob = jobID != nil; status = t("Результат установки не подтверждён. Проверьте состояние перед повтором.", "Installation result unconfirmed. Check status before retrying.", "Результат встановлення не підтверджено. Перевірте стан перед повтором."); onObserved?(.unverified) } }
    }
    private func resume() async {
        guard connected, let id = jobID, !busy else { return }
        let original = scope, savedKey = key, path = jobDirectory, operation = UUID(); busyID = operation
        defer { if busyID == operation { busyID = nil } }
        do { try await settle(id, path: path, original: original, savedKey: savedKey, operation: operation) }
        catch { if scope == original && busyID == operation && !Task.isCancelled && jobID == id { lostJob = true; status = t("Результат установки не подтверждён. Проверьте состояние.", "Installation result unconfirmed. Check status.", "Результат встановлення не підтверджено. Перевірте стан."); onObserved?(.unverified) } }
    }
    private func settle(_ id: String, path: String, original: String, savedKey: String, operation: UUID) async throws {
        status = t("Установка…", "Installing…", "Встановлення…")
        let (ok, output) = try await poll(id, path: path, original: original, seconds: 360)
        guard scope == original, busyID == operation, !Task.isCancelled, jobID == id else { return }
        // Terminal result only; do not persist untrusted logs.
        let requestedStop = stopRequested == id
        clearTrackedJob(savedKey)
        installed = ok && output.components(separatedBy: .newlines).contains("OPENED_BROWSER_CLI_INSTALLED=1")
        status = installed ? "" : t("Установка не завершилась. Проверьте версии зависимостей и доступ к npm.", "Installation did not complete. Check dependency versions and npm access.", "Встановлення не завершилося. Перевірте версії залежностей і доступ до npm.")
        if requestedStop && !installed {
            status = t("Установка завершилась после запроса остановки. Проверьте состояние.", "Installation ended after stop was requested. Check status.", "Встановлення завершилося після запиту зупинки. Перевірте стан.")
            onObserved?(.canceled)
        } else { onObserved?(installed ? .installed : .unverified) }
    }
    private func stop() async {
        guard let id = jobID, connected, !stopInProgress, stopRequested != id else { return }
        let original = scope, savedKey = key
        stopInProgress = true; stopRequested = id
        defer { if scope == original { stopInProgress = false } }
        do {
            if let api {
                _ = try await api.call("terminal/stop", ["id":id], allowWakeRetry: false)
                guard scope == original, jobID == id else { return }
                status = t("Запрошена остановка", "Stop requested", "Запитано зупинку")
                if !busy { await resume() }
            } else {
                try await store.stopShell(id: id, directory: jobDirectory)
                guard scope == original, jobID == id else { return }
                clearTrackedJob(savedKey)
                status = t("Установка остановлена. Проверьте состояние.", "Installation stopped. Check status.", "Встановлення зупинено. Перевірте стан.")
                onObserved?(.canceled)
            }
        } catch { if scope == original && jobID == id { stopRequested = nil; status = t("Остановка не подтверждена.", "Stop not confirmed.", "Зупинку не підтверджено.") } }
    }
    private func start(_ script: String, original: String) async throws -> (String,String) {
        guard connected, original == scope, !Task.isCancelled else { throw CancellationError() }
        let command = tool.command(script)
        if let api {
            let path = directory.isEmpty ? api.cwd : directory
            guard !path.isEmpty, path != "/" else { throw GatewayError("Select project workspace") }
            let receipt = try await api.call("terminal/start", ["command":command,"cwd":path,"direct":true,"fullAccess":false], allowWakeRetry: false)
            guard let id = receipt["id"] as? String else { throw GatewayError("Missing CLI job") }
            return (id,path)
        }
        let path = directory.isEmpty ? try await store.openCodeProjectsRoot() : directory
        guard original == scope, path.hasPrefix("/"), path != "/" else { throw CancellationError() }
        let job = try await store.createShell(command: command, directory: path)
        return (job.id,path)
    }
    private func poll(_ id: String, path: String, original: String, seconds: Int) async throws -> (Bool,String) {
        let deadline = Date().addingTimeInterval(Double(seconds))
        var cursor = 0, output = ""
        while Date() < deadline, original == scope, !Task.isCancelled {
            if let api {
                let state = try await api.call("terminal/status", ["id":id])
                guard original == scope, !Task.isCancelled else { throw CancellationError() }
                if state["state"] as? String != "running" {
                    return (state["state"] as? String == "finished" && state["exitCode"] as? Int == 0, state["output"] as? String ?? "")
                }
            } else {
                let state = try await store.shellStatus(id: id, directory: path)
                let running = state.isRunning || ["queued","pending","starting"].contains(state.status)
                let page = try await store.shellOutput(id:id,directory:path,cursor:cursor)
                guard original == scope, !Task.isCancelled else { throw CancellationError() }
                if page.cursor > cursor { cursor = page.cursor; output = String((output + page.output).suffix(24000)) }
                else if cursor == 0 && !page.output.isEmpty { output = String(page.output.suffix(24000)) }
                if !running && cursor >= page.size { return (!state.failed && (state.exit == nil || state.exit == 0), output) }
            }
            try await Task.sleep(nanoseconds: 1_500_000_000)
        }
        throw GatewayError("CLI status unconfirmed")
    }
}
