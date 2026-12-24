import SwiftUI

/// Explicitly owner-operated native plugin installation; no agent command,
/// no API key, no automatic hook trust, no hosted Context Mode gateway.
struct ContextModeSettings: View {
    let api: CodexGateway?
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var confirm = false
    @State private var busy = false
    @State private var output = ""
    @State private var status = ""
    @State private var jobID: String?
    @State private var jobPath = ""
    @State private var installedPreviously = false
    @State private var observation = UUID()

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var engine: String { api?.engineID ?? "opencode" }
    private var address: String { api?.serverAddress ?? store.connection?.baseURL ?? "" }
    private var scope: String { OpenCodeXtool.key(address, "context-mode." + engine) }
    private var supported: Bool {
        if let api { return api.engineID == "codex" && api.providerID == "chatgpt" && api.ready && api.terminalToolsSupported }
        return store.connection != nil
    }
    private var supportInfo: String {
        switch engine {
        case "claude": return t("Claude Code поддерживает плагин, но его MCP ещё не проверен в ограниченном режиме Opened Chat.", "Claude Code supports the plugin, but its MCP has not been verified in Opened Chat's restricted mode.", "Claude Code підтримує плагін, але його MCP ще не перевірено в обмеженому режимі Opened Chat.")
        case "ensemble": return t("Context Mode настраивается отдельно у участников команды.", "Context Mode is configured separately for individual team members.", "Context Mode налаштовується окремо в учасників команди.")
        case "hermes": return t("Hermes Agent пока не поддерживается проектом.", "Hermes Agent is not currently supported upstream.", "Hermes Agent поки не підтримується проєктом.")
        case "codex": return t("Для основного Codex. После установки проверьте и отдельно разрешите хуки в Codex; изолированные API-профили не изменяются.", "For primary Codex. Review and approve hooks separately in Codex after installation; isolated API profiles are unchanged.", "Для основного Codex. Після встановлення перевірте й окремо дозвольте хуки в Codex; ізольовані API-профілі не змінюються.")
        default: return t("Для OpenCode 2. После установки перезапустите движок и проверьте доступность инструмента.", "For OpenCode 2. Restart the engine and check tool availability after installation.", "Для OpenCode 2. Після встановлення перезапустіть рушій і перевірте доступність інструмента.")
        }
    }

    private var installation: String {
        let preflight = IntegrationNodeRuntime.ensureScript(contextMode: true)
        let native = engine == "opencode"
            ? "opencode plugin add context-mode"
            : "codex plugin marketplace add mksglu/context-mode && codex plugin add context-mode@context-mode"
        let script = preflight + "\n" + native
        return "bash -c '" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Context Mode", detail: t("Локальный плагин сохраняет большие результаты инструментов отдельно и предоставляет агенту поиск по ним. Уменьшает расход контекста; экономия зависит от задачи.", "A local plugin stores large tool outputs separately and lets the agent search them. Context savings depend on the task.", "Локальний плагін зберігає великі результати інструментів окремо й надає агенту пошук. Економія контексту залежить від завдання."), symbol: "brain.head.profile", metadata: .service("context-mode"))
            }
            Section {
                Text(verbatim: supportInfo).font(.footnote).foregroundStyle(.secondary)
                if !status.isEmpty {
                    HStack {
                        if busy { ProgressView().controlSize(.small) }
                        Text(verbatim: status)
                    }
                }
                Button { confirm = true } label: {
                    IntegrationCredentialActionLabel(title: installedPreviously ? t("Повторить установку", "Install again", "Повторити встановлення") : t("Установить на сервер", "Install on server", "Встановити на сервер"), busy: busy)
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(!supported || busy || jobID != nil)
                if jobID != nil && !busy {
                    Button { observation = UUID() } label: {
                        Label(t("Проверить установку", "Check installation", "Перевірити встановлення"), systemImage: "arrow.clockwise")
                    }.disabled(!supported)
                }
                if !output.isEmpty {
                    DisclosureGroup(t("Журнал установки", "Installation log", "Журнал встановлення")) {
                        Text(verbatim: output).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            Section {
                IntegrationDocumentationLink(title: "GitHub", destination: URL(string: "https://github.com/mksglu/context-mode")!)
                IntegrationDocumentationLink(title: t("Установка и удаление", "Install and remove", "Встановлення й видалення"), destination: URL(string: "https://github.com/mksglu/context-mode/blob/main/install.md")!)
                IntegrationCredentialHint(storage: .noKey, note: t("Бесплатный локальный плагин; платный шлюз не устанавливается. Node.js 24.15+. Индекс может содержать данные проектов и хранится на сервере. Плагин выполняет сторонний код с правами пользователя сервера.", "Free local plugin; no paid gateway is installed. Node.js 24.15+. The index may contain project data and stays on the server. The plugin runs third-party code with the server user's permissions.", "Безкоштовний локальний плагін; платний шлюз не встановлюється. Node.js 24.15+. Індекс може містити дані проєктів і зберігається на сервері. Плагін виконує сторонній код із правами користувача сервера.")).font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text(verbatim: t("Документация", "Documentation", "Документація"))
            }
        }
        .integrationSurface()
        .navigationTitle("Context Mode")
        .navigationBarTitleDisplayMode(.inline)
        .alert(t("Установить Context Mode?", "Install Context Mode?", "Встановити Context Mode?"), isPresented: $confirm) {
            Button(t("Установить и подключить", "Install and connect", "Встановити й підключити")) { Task { await install() } }
            Button(t("Отмена · не подключать", "Cancel · do not connect", "Скасувати · не підключати"), role: .cancel) {}
        } message: {
            Text(verbatim: t("Если Node.js 24.15+ отсутствует, установится проверенный Node.js 24.24.0 LTS без sudo. Затем будет скачан сторонний плагин и изменена конфигурация выбранного движка на сервере. Применяется ко всем чатам этой установки движка. Продолжайте только если доверяете проекту.", "If Node.js 24.15+ is missing, installs verified Node.js 24.24.0 LTS without sudo. Then downloads a third-party plugin and modifies the selected engine's server configuration. Applies to chats in that engine installation. Continue only if you trust the project.", "Буде завантажено сторонній плагін і змінено конфігурацію вибраного рушія на сервері. Застосовується до чатів цієї установки рушія. Продовжуйте лише якщо довіряєте проєкту."))
        }
        .task(id: observation) { await resume() }
    }

    @MainActor private func install() async {
        guard supported, !busy, jobID == nil else { return }
        let original = scope
        let command = installation
        busy = true; output = ""; status = t("Загрузка…", "Downloading…", "Завантаження…")
        defer { busy = false }
        do {
            let id: String
            let path: String
            if let api {
                let r = try await api.call("terminal/start", ["command": command, "cwd": directory, "direct": true, "fullAccess": false])
                guard let value = r["id"] as? String else { throw GatewayError("No installation job") }
                id = value; path = directory
            } else {
                if directory.isEmpty { path = try await store.openCodeProjectsRoot() }
                else { path = directory }
                guard scope == original, path.hasPrefix("/"), path != "/" else { throw CancellationError() }
                let result = try await store.createShell(command: command, directory: path)
                id = result.id
            }
            UserDefaults.standard.set(id, forKey: original + ".job")
            UserDefaults.standard.set(path, forKey: original + ".path")
            guard scope == original else { throw CancellationError() }
            jobID = id; jobPath = path
            try await poll(original)
        } catch {
            if !Task.isCancelled { status = error.localizedDescription; onObserved?(.unverified) }
        }
    }

    @MainActor private func resume() async {
        guard supported, !busy else { return }
        let original = scope
        installedPreviously = UserDefaults.standard.bool(forKey: original + ".installedBefore")
        guard let id = UserDefaults.standard.string(forKey: original + ".job") else {
            if installedPreviously { status = t("Последняя установка завершена. Текущая активация не проверена.", "Last installation completed. Current activation unverified.", "Останнє встановлення завершено. Поточну активацію не перевірено.") }
            return
        }
        jobID = id; jobPath = UserDefaults.standard.string(forKey: original + ".path") ?? ""
        busy = true
        defer { busy = false }
        do { try await poll(original) }
        catch {
            if !Task.isCancelled { status = error.localizedDescription; onObserved?(.unverified) }
        }
    }

    @MainActor private func poll(_ original: String) async throws {
        guard let id = jobID else { return }
        var cursor = 0
        output = ""
        while !Task.isCancelled && scope == original {
            let running: Bool
            let success: Bool
            if let api {
                let result = try await api.call("terminal/status", ["id": id])
                guard scope == original else { throw CancellationError() }
                output = result["output"] as? String ?? ""
                running = result["state"] as? String == "running"
                success = result["state"] as? String == "finished" && result["exitCode"] as? Int == 0
            } else {
                let state = try await store.shellStatus(id: id, directory: jobPath)
                guard scope == original else { throw CancellationError() }
                running = state.isRunning
                repeat {
                    let page = try await store.shellOutput(id: id, directory: jobPath, cursor: cursor)
                    guard scope == original else { throw CancellationError() }
                    guard page.cursor > cursor else { break }
                    cursor = page.cursor
                    output = String((output + page.output).suffix(16000))
                } while !running
                success = state.exit == 0 && !state.failed
            }
            if !running {
                guard scope == original else { throw CancellationError() }
                UserDefaults.standard.removeObject(forKey: original + ".job")
                UserDefaults.standard.removeObject(forKey: original + ".path")
                jobID = nil
                if success {
                    installedPreviously = true
                    UserDefaults.standard.set(true, forKey: original + ".installedBefore")
                }
                status = success ? t("Установлен · требуется перезапуск и проверка", "Installed · restart and check required", "Встановлено · потрібен перезапуск і перевірка") : t("Установка не завершена. См. журнал.", "Installation did not complete. See log.", "Встановлення не завершено. Див. журнал.")
                onObserved?(success ? .installed : .unverified)
                return
            }
            status = t("Установка…", "Installing…", "Встановлення…")
            try await Task.sleep(nanoseconds: 1_500_000_000)
        }
    }
}
