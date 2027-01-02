import SwiftUI

/// Setup-only surface. No path, command, project compilation or download URL
/// can be supplied by a message or model. OpenCode uses the same fixed setup
/// command as its chat card; the gateway uses its authenticated setup RPC.
struct XtoolSettingsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let host: BuildHost
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var watch = UUID()
    private enum Confirmation { case install, reset }
    @State private var confirmation: Confirmation?
    @State private var working = false
    @State private var checking = false
    @State private var installing = false
    @State private var status = ""
    @State private var output = ""
    @State private var issue: String?
    @State private var sdkMissing = false
    @State private var archiveAvailable = false
    @State private var toolsReady = false
    @State private var sdkReady = false
    @ObservedObject private var imports = XtoolImportCoordinator.shared
    private var importSnapshot: XtoolImportCoordinator.Snapshot? { imports.snapshot(for: imports.scope(host: host, store: store)) }
    private var importing: Bool {
        guard let snapshot = importSnapshot else { return false }
        return snapshot.isBusy || snapshot.phase == .paused || (snapshot.phase == .failed && snapshot.canResume)
    }
    @State private var installProgress: XtoolInstallProgress?
    @State private var lostJob = false
    @State private var refreshRequested = false

    private var busy: Bool { working || checking || installing || importing }
    private var scope: String {
        let address: String
        switch host {
        case .openCode: address = store.connection?.baseURL ?? ""
        case .codex(let api): address = api.serverAddress
        }
        return OpenCodeXtool.key(address, "settings.setup")
    }
    private var activationAPI: CodexGateway? {
        if case let .codex(api) = host { return api }
        return nil
    }
    private var activationEngine: String {
        activationAPI?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode")
    }
    private var legacyGateway: Bool { activationAPI.map { !$0.supportsXtoolPhasedSetup } ?? false }
    private var availability: Bool {
        switch host {
        case .openCode: return store.connection != nil
        case .codex(let api): return api.supportsXtool && api.supportsToolSetup
        }
    }

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: "xtool",
                    detail: CatalogLanguage.text("Инструменты для сборки IPA на сервере. Поддерживает SwiftPM и требует iOS SDK.",
                                                "Server tools for IPA builds. Supports SwiftPM and requires the iOS SDK.",
                                                "Інструменти для збірки IPA на сервері. Підтримує SwiftPM та потребує iOS SDK."),
                    symbol: "terminal", metadata: .service("xtool"))
            }
            if (sdkReady || sdkMissing) && (activationAPI == nil || activationAPI?.integrationActivationSupported == true) {
                ManagedIntegrationToggle(activation: .reference("xtool", engine: activationEngine), api: activationAPI, directory: directory, parentBusy: busy)
            }
            Section {
                if !importing && installing {
                    Button {} label: {
                        XtoolInstallProgressLabel(progress: installProgress)
                    }.nativeStretchActionButton().tint(AppTheme.accent).disabled(true)
                } else if !importing && !sdkReady && !toolsReady {
                    Button { confirmation = .install } label: {
                        IntegrationCredentialActionLabel(title: CatalogLanguage.text("Установить", "Install", "Встановити"), busy: busy)
                            .frame(minHeight: 44)
                    }.nativeStretchActionButton().tint(AppTheme.accent).disabled(busy || !availability || lostJob)
                }
                if importing || (!installing && !sdkReady && toolsReady) {
                    if !archiveAvailable || importing {
                        XtoolImportControl(host: host, disabled: working || checking || installing || lostJob || !availability, onImported: {
                            guard !sdkReady, !working, !installing, !checking else { return }
                            issue = nil; refreshRequested = true; watch = UUID()
                        })
                    }
                    if !importing && archiveAvailable {
                        Button { confirmation = .install } label: {
                            IntegrationCredentialActionLabel(title: CatalogLanguage.text("Продолжить", "Continue", "Продовжити"), busy: busy)
                                .frame(minHeight: 44)
                        }.nativeStretchActionButton().tint(AppTheme.accent).disabled(busy || !availability || lostJob || !archiveAvailable)
                    }
                }
                if !importing {
                    statusRow
                    if let issue {
                        Text(verbatim: L10n.diagnostic(issue))
                            .font(.footnote).foregroundStyle(.red).textSelection(.enabled)
                    }
                    if lostJob {
                        Button(role: .destructive) { confirmation = .reset } label: {
                            Label(CatalogLanguage.text("Сбросить локальный статус", "Reset local status", "Скинути локальний стан"), systemImage: "arrow.uturn.backward")
                        }
                    }
                    if legacyGateway && !sdkReady {
                        Text(verbatim: CatalogLanguage.text("Обновите сервер, чтобы устанавливать инструменты и SDK отдельно.", "Update the server to install tools and SDK separately.", "Оновіть сервер, щоб встановлювати інструменти й SDK окремо.")).font(.caption).foregroundStyle(.secondary)
                    }
                    if !availability {
                        Text(verbatim: CatalogLanguage.text("Обновите сервер или проверьте подключение.",
                                                            "Update the server or check the connection.",
                                                            "Оновіть сервер або перевірте підключення."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: { Text(verbatim: CatalogLanguage.text("На сервере", "On server", "На сервері")) }
            if !output.isEmpty {
                Section {
                    DisclosureGroup("Журнал") {
                        ScrollView {
                            Text(verbatim: output)
                                .font(.caption.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 220)
                    }
                }
            }
            Section {
                IntegrationDocumentationLink(title: "Swift", destination: URL(string: "https://www.swift.org/install/linux/")!)
                IntegrationDocumentationLink(title: "Xcode", destination: URL(string: "https://developer.apple.com/download/all/?q=Xcode")!)
            } header: {
                Text(verbatim: CatalogLanguage.text("Документация", "Documentation", "Документація"))
            }
        }
        .integrationSurface()
        .environment(\.openedPullRefreshRevision, watch)
        .refreshable {
            guard !working, !checking, !installing, !importing, availability else { return }
            refreshRequested = true
            watch = UUID()
        }
        .navigationTitle("xtool")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: watch) {
            await observe()
        }
        .onChange(of: importing) { active in
            // Import owns this card while its journal is live; do not leave
            // an obsolete setup spinner running underneath the transfer.
            if active { checking = false }
            else { refreshRequested = true }
            watch = UUID()
        }
        .onChange(of: scope) { _ in
            issue = nil; output = ""; installProgress = nil; toolsReady = false; sdkReady = false; sdkMissing = false; archiveAvailable = false
            refreshRequested = true; watch = UUID()
        }
        .alert(
            confirmation == .reset ? CatalogLanguage.text("Сбросить локальный статус?", "Reset local status?", "Скинути локальний стан?") : L10n.text("Установить xtool?"),
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { action in
            if action == .reset {
                Button(CatalogLanguage.text("Сбросить статус", "Reset status", "Скинути стан"), role: .destructive) {
                    clearOpenCodeJob()
                    lostJob = false
                    LiveWork.set("opencode.xtool." + scope, kind: .setup, count: 0)
                    watch = UUID()
                }
            } else {
                Button("Подтвердить установку") { install() }
            }
            Button("Отмена", role: .cancel) { confirmation = nil }
        } message: { action in
            if action == .reset {
                Text(verbatim: CatalogLanguage.text("Не останавливает установку на сервере. Перед повторной установкой убедитесь, что прежняя завершилась.",
                                                    "Does not stop the server installation. Before reinstalling, make sure the previous installation finished.",
                                                    "Не зупиняє встановлення на сервері. Перед повторним встановленням переконайтеся, що попереднє завершилося."))
            } else {
                Text(verbatim: toolsReady ? CatalogLanguage.text("Установить iOS SDK из доверенного Xcode или Darwin SDK на сервере?", "Install the iOS SDK from trusted Xcode or Darwin SDK on the server?", "Встановити iOS SDK із довіреного Xcode або Darwin SDK на сервері?") : CatalogLanguage.text("На сервер будут скачаны Swift и xtool.", "Swift and xtool will be downloaded to the server.", "На сервер буде завантажено Swift і xtool."))
            }
        }
    }

    private var statusRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(verbatim: installing ? (installProgress?.stage.title ?? status) : (status.isEmpty ? L10n.text("Проверка инструментов") : status))
                    .font(.subheadline.weight(.medium))
                Spacer()
            }
            if let installProgress, installing { ProgressView(value: Double(installProgress.percent), total: 100).tint(AppTheme.accent) }
        }
        .accessibilityElement(children: .combine)
    }

    private func install() {
        guard !busy && availability && !lostJob else { return }
        working = true; issue = nil; installProgress = nil; output = ""
        status = L10n.text("Запуск…")
        Task { @MainActor in
            defer { working = false }
            do {
                switch host {
                case .openCode:
                    let path = try await resolvedDirectory()
                    let command = try OpenCodeXtool.setupCommand(sdkOnly: toolsReady)
                    let result = try await store.createShell(command: command, directory: path)
                    // Only remember a server-issued identifier, never a model or user command.
                    UserDefaults.standard.set(result.id, forKey: scope + ".job")
                    UserDefaults.standard.set(path, forKey: scope + ".directory")
                    LiveWork.set("opencode.xtool." + scope, kind: .setup, count: result.isRunning ? 1 : 0)
                case .codex(let api):
                    if api.supportsXtoolPhasedSetup { _ = try await api.call("xtool/setup", ["phase": toolsReady ? "sdk" : "tools"]) }
                    else { _ = try await api.call("xtool/setup") }
                }
                installing = true; watch = UUID()
            } catch {
                issue = error.localizedDescription; status = L10n.text("Не удалось запустить")
            }
        }
    }

    private func resolvedDirectory() async throws -> String {
        // Setup does not compile anything. Prefer server-reported projects root,
        // never switch to wider server root or an arbitrary path to execute it.
        if !directory.isEmpty && directory != "/" { return directory }
        let root = try await store.openCodeProjectsRoot()
        guard root.hasPrefix("/"), root != "/" else {
            throw GatewayError(CatalogLanguage.text("Не удалось определить папку проектов.", "Couldn't determine the projects directory.", "Не вдалося визначити папку проєктів."))
        }
        return root
    }

    private func clearOpenCodeJob() {
        UserDefaults.standard.removeObject(forKey: scope + ".job")
        UserDefaults.standard.removeObject(forKey: scope + ".directory")
    }

    @MainActor private func observe() async {
        guard !importing else { return }
        guard availability else { status = L10n.text("Не удалось проверить состояние"); return }
        checking = true; issue = nil; installProgress = nil; lostJob = false
        defer { if !Task.isCancelled { checking = false; installing = false; installProgress = nil } }
        do {
            switch host {
            case .codex(let api):
                var refresh = refreshRequested && api.supportsXtoolPhasedSetup
                refreshRequested = false
                while !Task.isCancelled {
                    let result = try await api.call("xtool/setupStatus", refresh ? ["refresh": true] : [:])
                    refresh = false
                    try Task.checkCancellation()
                    let state = result["state"] as? String ?? "failed"
                    output = result["diagnostic"] as? String ?? ""
                    issue = result["message"] as? String
                    installProgress = state == "running" ? XtoolInstallProgress.gateway(stage: result["stage"] as? String, percent: result["percent"] as? Int) : nil
                    if let verified = result["toolsReady"] as? Bool, verified || !["running", "checking"].contains(state) { toolsReady = verified }
                    if let available = result["archiveAvailable"] as? Bool { archiveAvailable = available }
                    else if legacyGateway { archiveAvailable = importSnapshot?.phase == .finished }
                    installing = state == "running"
                    checking = state == "checking"
                    if installing { status = L10n.text("Установка…") }
                    else if checking { status = L10n.text("Проверка инструментов") }
                    else { applyResult(state); break }
                    try await Task.sleep(nanoseconds: 1_500_000_000)
                }
            case .openCode:
                let savedID = UserDefaults.standard.string(forKey: scope + ".job")
                let savedPath = UserDefaults.standard.string(forKey: scope + ".directory")
                if let savedID, let savedPath, !savedPath.isEmpty {
                    // Resuming an active installation never launches a duplicate.
                    installing = true; checking = false
                    status = L10n.text("Установка…")
                    try await observeShell(id: savedID, path: savedPath, install: true)
                } else {
                    installing = false
                    status = L10n.text("Проверка инструментов")
                    let path = try await resolvedDirectory()
                    let result = try await store.createShell(command: OpenCodeXtool.checkCommand(), directory: path)
                    try await observeShell(id: result.id, path: path, install: false)
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            status = L10n.text("Не удалось проверить состояние")
            issue = error.localizedDescription
            // Unknown remote result is not a failed install. Keep saved ID to permit retrying observation.
            if case .openCode = host, UserDefaults.standard.string(forKey: scope + ".job") != nil {
                lostJob = true
            }
        }
    }

    @MainActor private func observeShell(id: String, path: String, install: Bool) async throws {
        var cursor = 0
        var progressParser = XtoolInstallProgress.LogParser()
        output = ""
        while !Task.isCancelled {
            let state = try await store.shellStatus(id: id, directory: path)
            try Task.checkCancellation()
            if install { LiveWork.set("opencode.xtool." + scope, kind: .setup, count: state.isRunning ? 1 : 0) }
            repeat {
                let page = try await store.shellOutput(id: id, directory: path, cursor: cursor)
                try Task.checkCancellation()
                guard page.cursor > cursor else { break }
                cursor = page.cursor
                if install { progressParser.append(page.output) }
                output = String((output + page.output).suffix(60000))
            } while !state.isRunning && !Task.isCancelled
            if !state.isRunning {
                if install { clearOpenCodeJob() }
                let lines = output.components(separatedBy: .newlines)
                toolsReady = lines.contains("@toolsReady") || lines.contains("@missing") || lines.contains("@ready")
                archiveAvailable = lines.contains("@archiveAvailable")
                if !state.failed && lines.contains("@ready") { applyResult("ready") }
                else if !state.failed && lines.contains("@missing") { applyResult("missing") }
                else if !state.failed && lines.contains("@notReady") { applyResult("idle") }
                else {
                    issue = lines.reversed().first { !$0.isEmpty && !$0.hasPrefix("@") }
                    applyResult("failed")
                }
                return
            }
            if install { installProgress = progressParser.progress }
            try await Task.sleep(nanoseconds: 1_500_000_000)
        }
    }

    private func applyResult(_ state: String) {
        onObserved?(OpenedMenuEvidence.xtoolState(state))
        installProgress = nil
        sdkMissing = state == "missing"
        sdkReady = state == "ready"
        if sdkMissing || sdkReady { toolsReady = true }
        switch state {
        case "ready":
            status = L10n.text("Swift, xtool и iOS SDK готовы")
            issue = nil
        case "missing":
            status = CatalogLanguage.text("Ожидание iOS SDK", "Waiting for iOS SDK", "Очікування iOS SDK")
            if archiveAvailable { status = CatalogLanguage.text("Архив готов к установке", "Archive ready to install", "Архів готовий до встановлення") }; issue = nil
        case "idle": status = CatalogLanguage.text("Требуется установка", "Installation required", "Потрібне встановлення")
        default: status = L10n.text("Ошибка установки")
        }
    }
}
