import SwiftUI

/// Explicitly owner-operated native plugin installation; no agent command,
/// no API key, no automatic hook trust, no hosted Context Mode gateway.
struct ContextModeSettings: View {
    let api: CodexGateway?
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var confirm = false
    @State private var existingNode: IntegrationNodeRuntime.Installed?
    @State private var confirmationScope = ""
    @State private var nodeCompatible = false
    @State private var systemNodeReady = false
    @State private var busy = false
    @State private var output = ""
    @State private var status = ""
    @State private var jobID: String?
    @State private var jobPath = ""
    @State private var installedPreviously = false
    @State private var observation = UUID()
    @State private var nativeEnabled: Bool?
    @State private var nativeStatus = ""
    @State private var nativeBusy = false

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var engine: String { api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode") }
    private var address: String { api?.serverAddress ?? store.connection?.baseURL ?? "" }
    private var scope: String { OpenCodeXtool.key(address, "context-mode." + engine + "|" + (api?.nativeAuthScope ?? store.menuReceiptScope)) }
    private var supported: Bool {
        if let api { return api.engineID == "codex" && api.providerID == "chatgpt" && api.ready && api.terminalToolsSupported && api.integrationIsolationSupported }
        return store.connection != nil
    }
    private var supportInfo: String {
        switch engine {
        case "claude": return t("Claude Code поддерживает плагин, но его MCP ещё не проверен в ограниченном режиме Opened Chat.", "Claude Code supports the plugin, but its MCP has not been verified in Opened Chat's restricted mode.", "Claude Code підтримує плагін, але його MCP ще не перевірено в обмеженому режимі Opened Chat.")
        case "ensemble": return t("Context Mode настраивается отдельно у участников команды.", "Context Mode is configured separately for individual team members.", "Context Mode налаштовується окремо в учасників команди.")
        case "hermes": return t("Hermes Agent пока не поддерживается проектом.", "Hermes Agent is not currently supported upstream.", "Hermes Agent поки не підтримується проєктом.")
        case "codex": return t("Только для профиля Codex с аккаунтом ChatGPT. После установки отдельно разрешите автоматические действия плагина (хуки) в Codex. Другие API-профили не меняются.", "Only for the Codex profile signed in with ChatGPT. After installation, separately approve automatic plugin actions (hooks) in Codex. Other API profiles are unchanged.", "Лише для профілю Codex з акаунтом ChatGPT. Після встановлення окремо дозвольте автоматичні дії плагіна (хуки) в Codex. Інші API-профілі не змінюються.")
        default: return t("Для OpenCode 2. После установки перезапустите движок и проверьте доступность инструмента.", "For OpenCode 2. Restart the engine and check tool availability after installation.", "Для OpenCode 2. Після встановлення перезапустіть рушій і перевірте доступність інструмента.")
        }
    }

    private func installation(forceReinstall: Bool, keepExisting: Bool) -> String {
        let preflight = IntegrationNodeRuntime.ensureScript(contextMode: true, forceReinstall: forceReinstall, allowInstall: !keepExisting, engine: engine)
        let native = api == nil
            ? "opencode plugin add context-mode"
            : "codex plugin marketplace add mksglu/context-mode && codex plugin add context-mode@context-mode"
        let script = "set -e\n" + ManagedIntegrationActivation.manager + " status " + engine + " agent-skills >/dev/null\n" + preflight + "\n" + native
        return "bash -c '" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Context Mode", detail: t("Локальный плагин сохраняет большие результаты инструментов отдельно и предоставляет агенту поиск по ним. Уменьшает расход контекста; экономия зависит от задачи.", "A local plugin stores large tool outputs separately and lets the agent search them. Context savings depend on the task.", "Локальний плагін зберігає великі результати інструментів окремо й надає агенту пошук. Економія контексту залежить від завдання."), symbol: "brain.head.profile", metadata: .service("context-mode"))
            }
            if supported && (nativeEnabled != nil || nativeBusy || installedPreviously || !nativeStatus.isEmpty) {
                Section {
                    Toggle(isOn: Binding(get: { nativeEnabled == true }, set: { wanted in
                        guard !nativeBusy, !busy, nativeEnabled != nil else { return }
                        Task { await nativeActivation(wanted) }
                    })) {
                        Label(t("Включено для агента", "Enabled for agent", "Увімкнено для агента"), systemImage: "switch.2")
                    }.tint(AppTheme.accent).disabled(nativeEnabled == nil || nativeBusy || busy)
                    if nativeBusy { ProgressView().controlSize(.small) }
                    if !nativeStatus.isEmpty { Text(verbatim: nativeStatus).font(.caption).foregroundStyle(.secondary) }
                    Button(t("Проверить состояние", "Check status", "Перевірити стан")) { Task { await nativeActivation(nil) } }.disabled(nativeBusy || busy)
                    Text(verbatim: t("Нативные хуки выполняются внутри движка; применяется управление активацией, не изоляция процесса.", "Native hooks run inside the engine; lifecycle activation, not process isolation.", "Нативні хуки виконуються всередині рушія; керування активацією, а не ізоляція процесу.")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Text(verbatim: supportInfo).font(.footnote).foregroundStyle(.secondary)
                if !status.isEmpty {
                    HStack {
                        if busy { ProgressView().controlSize(.small) }
                        Text(verbatim: status)
                    }
                }
                Button { Task { await prepareInstallation() } } label: {
                    IntegrationCredentialActionLabel(title: installedPreviously ? t("Повторить установку", "Install again", "Повторити встановлення") : t("Установить на сервер", "Install on server", "Встановити на сервер"), busy: busy)
                }.nativeStretchActionButton().tint(AppTheme.accent).disabled(!supported || busy || jobID != nil)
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
            if existingNode != nil && nodeCompatible {
                Button(t("Оставить старый", "Keep existing", "Залишити старий")) { Task { await install(forceReinstall: false, keepExisting: true) } }
            }
            Button(existingNode == nil
                   ? t("Установить и подключить", "Install and connect", "Встановити й підключити")
                   : t("Переустановить", "Reinstall", "Перевстановити")) {
                Task { await install(forceReinstall: existingNode != nil, keepExisting: systemNodeReady) }
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            if let existingNode {
                Text(verbatim: "Node.js " + existingNode.version + "\n" + (nodeCompatible
                    ? t("Версия подходит. Оставьте её или установите отдельную новую копию. Затем подключим плагин.", "Compatible version. Keep it or install a separate fresh copy, then connect the plugin.", "Версія підходить. Залиште її або встановіть окрему нову копію, потім підключимо плагін.")
                    : t("Для Context Mode нужен Node.js 24.15+. Новая копия не заменит старую. Затем подключим сторонний плагин.", "Context Mode needs Node.js 24.15+. The new copy preserves the old one. Then connect the third-party plugin.", "Context Mode потребує Node.js 24.15+. Нова копія не замінить стару. Потім підключимо сторонній плагін.")))
            } else if systemNodeReady {
                Text(verbatim: t("Подключим сторонний плагин к выбранному движку.", "Connect the third-party plugin to the selected engine.", "Підключимо сторонній плагін до вибраного рушія."))
            } else {
                Text(verbatim: t("Установим проверенный Node.js и подключим сторонний плагин к выбранному движку. Старые файлы не удаляются.", "Install verified Node.js and connect the third-party plugin to the selected engine, preserving old files.", "Встановимо перевірений Node.js та підключимо сторонній плагін до вибраного рушія, зберігши старі файли."))
            }
        }
        .task(id: scope + observation.uuidString) { nativeEnabled = nil; nativeStatus = ""; await resume(); await nativeActivation(nil) }
    }

    @MainActor private func nativeActivation(_ wanted: Bool?) async {
        guard supported, !busy, !nativeBusy else { return }
        let original = scope
        nativeBusy = true
        defer { nativeBusy = false }
        do {
            if let api {
                let result = try await api.call(wanted == nil ? "integration/contextModeStatus" : "integration/contextModeToggle",
                                                wanted.map { ["enabled": $0] } ?? [:], allowWakeRetry: false)
                guard original == scope, !Task.isCancelled else { return }
                nativeEnabled = result["installed"] as? Bool == true ? result["enabled"] as? Bool : nil
                nativeStatus = nativeEnabled != nil ? t("Настройка подтверждена. Откройте новую сессию.", "Configuration confirmed. Start a new session.", "Налаштування підтверджено. Відкрийте нову сесію.") : ""
            } else {
                let result = try await store.contextModeActivation(directory: directory, enabled: wanted)
                guard original == scope, !Task.isCancelled else { return }
                nativeEnabled = result?.configured
                if let result {
                    nativeStatus = result.runtime == result.configured && result.configured
                        ? t("Активен в выбранном проекте.", "Active in selected project.", "Активний у вибраному проєкті.")
                        : t("Настройка сохранена. Перезапустите движок и проверьте новую сессию.", "Configuration saved. Restart engine and check a new session.", "Налаштування збережено. Перезапустіть рушій і перевірте нову сесію.")
                } else { nativeStatus = "" }
            }
        } catch {
            guard original == scope, !Task.isCancelled else { return }
            nativeEnabled = nil
            nativeStatus = t("Состояние не подтверждено. Проверьте сервер и конфигурацию.", "State not confirmed. Check server and configuration.", "Стан не підтверджено. Перевірте сервер та конфігурацію.")
        }
    }

    @MainActor private func probeNode(contextMode: Bool, expected: String) async throws -> IntegrationNodeRuntime.Installed? {
        guard scope == expected, supported else { throw CancellationError() }
        if let api {
            let script = IntegrationNodeRuntime.checkCommand(contextMode: contextMode, engine: engine)
            let command = "bash -c '" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
            let r = try await api.call("terminal/start", ["command": command, "cwd": directory, "direct": true, "fullAccess": false])
            guard let id = r["id"] as? String else { throw GatewayError("No Node.js check job") }
            for _ in 0..<40 {
                guard scope == expected, !Task.isCancelled else { throw CancellationError() }
                let state = try await api.call("terminal/status", ["id": id])
                if state["state"] as? String == "running" {
                    try await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                guard state["state"] as? String == "finished", state["exitCode"] as? Int == 0 else { throw GatewayError("Node.js check failed") }
                let result = (state["output"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if result == "OPENED_NODE_MISSING" { return nil }
                guard let installed = IntegrationNodeRuntime.parseInstalled(result) else { throw GatewayError("Node.js check could not be verified") }
                return installed
            }
            throw GatewayError("Node.js check timed out")
        }
        return try await store.integrationNodeStatus(contextMode: contextMode)
    }

    @MainActor private func prepareInstallation() async {
        guard supported, !busy, jobID == nil else { return }
        let original = scope
        busy = true
        existingNode = nil
        nodeCompatible = false
        systemNodeReady = false
        confirmationScope = ""
        status = t("Проверка Node.js…", "Checking Node.js…", "Перевірка Node.js…")
        defer { busy = false }
        do {
            let compatible = try await probeNode(contextMode: true, expected: original)
            nodeCompatible = compatible != nil
            if let compatible {
                if compatible.isManaged { existingNode = compatible }
                else { systemNodeReady = true }
            } else {
                // An older independent install is not eligible for Context Mode;
                // only show the dependency-install confirmation, not a choice
                // to reinstall or replace the system runtime.
                let older = try await probeNode(contextMode: false, expected: original)
                if older?.isManaged == true { existingNode = older }
            }
            guard scope == original, !Task.isCancelled else { return }
            confirmationScope = original
            status = ""
            confirm = true
        } catch {
            if scope == original, !Task.isCancelled { status = error.localizedDescription }
        }
    }

    @MainActor private func install(forceReinstall: Bool, keepExisting: Bool) async {
        guard supported, !busy, jobID == nil, confirmationScope == scope else { return }
        let original = scope
        confirmationScope = ""
        let command = installation(forceReinstall: forceReinstall, keepExisting: keepExisting)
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
                status = success ? t("Установлен · требуется перезапуск и проверка", "Installed · restart and check required", "Встановлено · потрібен перезапуск і перевірка") : t("Установка не завершена.", "Installation did not complete.", "Встановлення не завершено.")
                onObserved?(success ? .installed : .unverified)
                if success { observation = UUID() }
                return
            }
            status = t("Установка…", "Installing…", "Встановлення…")
            try await Task.sleep(nanoseconds: 1_500_000_000)
        }
    }
}
