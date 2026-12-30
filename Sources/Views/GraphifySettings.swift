import SwiftUI

@MainActor
struct GraphifySettings: View {
    let api: CodexGateway?
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var busy = false
    @State private var installed = false
    @State private var checked = false
    @State private var python: String?
    @State private var confirmationScope: String?
    @State private var confirm = false
    @State private var status = ""
    @State private var log = ""

    private var engine: String { api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode") }
    private var scope: String { api?.menuReceiptScope ?? store.menuReceiptScope }
    private var connected: Bool { api.map { $0.ready && $0.terminalToolsSupported } ?? (store.connection != nil) }
    private func tr(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Graphify", detail: tr("Локальный граф архитектуры проекта: функции, связи и зависимости. Агент может искать нужный участок кода по графу.", "Local project architecture graph: symbols, relationships and dependencies. Agents can look up relevant code through the graph.", "Локальний граф архітектури проєкту: функції, зв’язки та залежності. Агент може шукати потрібну ділянку коду за графом."), symbol: "point.3.connected.trianglepath.dotted", metadata: .service("graphify"))
            }
            if installed { ManagedIntegrationToggle(activation: .graphify, api: api, directory: directory, parentBusy: busy) }
            Section {
                if installed {
                    Label(tr("Установлен на сервере", "Installed on server", "Встановлено на сервері"), systemImage: "checkmark.circle.fill").foregroundStyle(AppTheme.mint)
                    Text(verbatim: GraphifyRuntime.executable + " run " + engine + " graphify --workspace … --").font(.caption.monospaced()).textSelection(.enabled)
                } else {
                    Button { Task { await prepare() } } label: {
                        IntegrationCredentialActionLabel(title: tr("Установить на сервер", "Install on server", "Встановити на сервер"), busy: busy)
                    }.nativeStretchActionButton().tint(AppTheme.accent).disabled(!connected || busy)
                }
                Button { Task { await check() } } label: {
                    Label(tr("Проверить состояние", "Check status", "Перевірити стан"), systemImage: "arrow.clockwise")
                }.disabled(!connected || busy)
                if busy { ProgressView().controlSize(.small) }
                if !status.isEmpty { Text(verbatim: status).font(.footnote).foregroundStyle(.secondary) }
                if checked, let python {
                    Text("Python " + python).font(.caption).foregroundStyle(.secondary)
                }
                if !log.isEmpty {
                    DisclosureGroup(tr("Журнал установки", "Installation log", "Журнал встановлення")) {
                        Text(verbatim: log).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            Section {
                Text(tr("Для анализа кода ключ не нужен. Граф хранится в папке проекта graphify-out. Агент использует CLI; автоматические хуки и внешняя обработка документов не включаются.", "Code analysis needs no key. The graph lives in the project's graphify-out folder. Agents use the CLI; automatic hooks and external document processing are not enabled.", "Для аналізу коду ключ не потрібен. Граф зберігається в папці проєкту graphify-out. Агент використовує CLI; автоматичні хуки та зовнішня обробка документів не вмикаються."))
                    .font(.footnote).foregroundStyle(.secondary)
                IntegrationDocumentationLink(title: "GitHub", destination: URL(string: "https://github.com/Graphify-Labs/graphify")!)
                IntegrationDocumentationLink(title: tr("Документация", "Documentation", "Документація"), destination: URL(string: "https://docs.graphify.com/open-source/quickstart")!)
            }
        }
        .integrationSurface().navigationTitle("Graphify").navigationBarTitleDisplayMode(.inline)
        .alert(tr("Установить Graphify?", "Install Graphify?", "Встановити Graphify?"), isPresented: $confirm) {
            Button(tr("Установить", "Install", "Встановити")) { Task { await install() } }
            Button(tr("Отмена", "Cancel", "Скасувати"), role: .cancel) { confirmationScope = nil }
        } message: {
            Text(verbatim: tr("graphifyy " + GraphifyRuntime.version + " (2,3 МБ) + зависимости Python; общий размер зависит от сервера. Отдельное окружение, без sudo. Сторонний код запускается через обязательный изолятор.", "graphifyy " + GraphifyRuntime.version + " (2.3 MB) + Python dependencies; total size depends on the server. Isolated environment, no sudo. Third-party code runs through the mandatory isolator.", "graphifyy " + GraphifyRuntime.version + " (2,3 МБ) + залежності Python; загальний розмір залежить від сервера. Окреме середовище, без sudo. Сторонній код запускається через обов’язковий ізолятор."))
        }
        .task(id: scope) {
            installed = false; checked = false; python = nil; status = ""; log = ""; confirmationScope = nil
            await check()
        }
    }

    private func prepare() async {
        let original = scope
        await check()
        guard scope == original, checked, !installed, python != nil, connected, !busy else { return }
        confirmationScope = original; confirm = true
    }

    private func check() async {
        guard connected, !busy, !scope.isEmpty else { return }
        let original = scope
        busy = true; checked = false; installed = false; python = nil
        status = tr("Проверка сервера…", "Checking server…", "Перевірка сервера…")
        defer { busy = false }
        do {
            let output = try await run(GraphifyRuntime.probeScript(engine: engine), expected: original, seconds: 25)
            guard scope == original, !Task.isCancelled else { return }
            let lines = output.components(separatedBy: .newlines)
            guard lines.contains("OPENED_GRAPHIFY_PROBE_OK") else { throw GatewayError("Graphify status unverified") }
            checked = true
            python = lines.first { $0.hasPrefix("OPENED_GRAPHIFY_PYTHON=") }.map { String($0.dropFirst("OPENED_GRAPHIFY_PYTHON=".count)) }
            installed = lines.contains("OPENED_GRAPHIFY_INSTALLED")
            status = installed ? "" : python == nil
                ? tr("Нужен Python 3.11.5–3.14 с venv и ensurepip. Установите их на сервере.", "Python 3.11.5–3.14 with venv and ensurepip required on the server.", "Потрібен Python 3.11.5–3.14 з venv та ensurepip на сервері.")
                : tr("Не установлен", "Not installed", "Не встановлено")
            onObserved?(installed ? .installed : .notConfigured)
        } catch {
            guard scope == original, !Task.isCancelled else { return }
            status = L10n.error(error); onObserved?(.unverified)
        }
    }

    private func install() async {
        guard confirmationScope == scope, connected, !busy, python != nil else { return }
        let original = scope
        confirmationScope = nil; busy = true; log = ""
        status = tr("Установка…", "Installing…", "Встановлення…")
        defer { busy = false }
        do {
            let output = try await run(GraphifyRuntime.installScript(engine: engine), expected: original, seconds: 360)
            guard scope == original, !Task.isCancelled else { return }
            log = String(L10n.diagnostic(output).suffix(12000))
            guard output.components(separatedBy: .newlines).contains("OPENED_GRAPHIFY_INSTALLED") else { throw GatewayError("Graphify installation not verified") }
            installed = true; status = ""; onObserved?(.installed)
        } catch {
            guard scope == original, !Task.isCancelled else { return }
            status = L10n.error(error); onObserved?(.unverified)
        }
    }

    private func run(_ script: String, expected: String, seconds: Int) async throws -> String {
        guard connected, !expected.isEmpty, scope == expected, !Task.isCancelled else { throw CancellationError() }
        let command = GraphifyRuntime.command(script)
        let deadline = Date().addingTimeInterval(TimeInterval(seconds))
        if let api {
            let r = try await api.call("terminal/start", ["command": command, "cwd": directory, "direct": true, "fullAccess": false])
            guard let id = r["id"] as? String else { throw GatewayError("No Graphify job") }
            while Date() < deadline && scope == expected && !Task.isCancelled {
                let state = try await api.call("terminal/status", ["id": id])
                guard scope == expected else { throw CancellationError() }
                let output = state["output"] as? String ?? ""
                let phase = state["state"] as? String ?? ""
                if phase != "running" {
                    if script == GraphifyRuntime.installScript(engine: engine) { log = String(L10n.diagnostic(output).suffix(12000)) }
                    guard phase == "finished", state["exitCode"] as? Int == 0 else { throw GatewayError("Graphify command failed") }
                    return output
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
        } else {
            let path = directory.isEmpty ? try await store.openCodeProjectsRoot() : directory
            guard path.hasPrefix("/"), path != "/", scope == expected else { throw CancellationError() }
            let job = try await store.createShell(command: command, directory: path)
            var cursor = 0, output = ""
            while Date() < deadline && scope == expected && !Task.isCancelled {
                let state = try await store.shellStatus(id: job.id, directory: path)
                let page = try await store.shellOutput(id: job.id, directory: path, cursor: cursor)
                guard scope == expected else { throw CancellationError() }
                if page.cursor > cursor { cursor = page.cursor; output = String((output + page.output).suffix(24000)) }
                let running = state.isRunning || ["queued", "pending", "starting"].contains(state.status)
                if !running && cursor >= page.size {
                    if script == GraphifyRuntime.installScript(engine: engine) { log = String(L10n.diagnostic(output).suffix(12000)) }
                    guard !state.failed, state.exit == nil || state.exit == 0 else { throw GatewayError("Graphify command failed") }
                    return output
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        guard scope == expected, !Task.isCancelled else { throw CancellationError() }
        throw GatewayError("Graphify status timed out; check status before retrying")
    }
}
