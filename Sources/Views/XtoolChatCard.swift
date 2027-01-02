import SwiftUI

/// Only complete, standalone assistant markers are actionable. They describe a fixed
/// operation, never a shell command, external URL, or project path supplied by the model.
enum XtoolChatRequest: String, Hashable {
    case setup, release, debug

    private static func parse(_ line: String) -> Self? {
        switch line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "[[xtool-setup]]": return .setup
        case "[[xtool-build: release]]", "[[xtool-build:release]]", "[[xtool-build]]": return .release
        case "[[xtool-build: debug]]", "[[xtool-build:debug]]": return .debug
        default: return nil
        }
    }

    static func `in`(text: String) -> Self? {
        text.components(separatedBy: .newlines).compactMap(parse).last
    }

    static func stripping(from text: String) -> String {
        text.components(separatedBy: "\n").filter { parse($0) == nil }.joined(separator: "\n")
    }
}

/// Executes no install/build until the owner confirms the card. Stores only operation
/// identifiers so an in-flight action survives scrolling or leaving the chat.
struct XtoolChatCard: View {
    let host: BuildHost
    let directory: String
    let request: XtoolChatRequest
    let messageID: String
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL
    @State private var confirmation: XtoolChatRequest?
    @State private var job = ""
    @State private var operation: XtoolChatRequest?
    @State private var working = false
    @State private var running = false
    @State private var status = ""
    @State private var installProgress: XtoolInstallProgress?
    @State private var output = ""
    @State private var issue: String?
    @State private var sdkMissing = false
    @State private var archiveAvailable = false
    @State private var checkingArchive = false
    @ObservedObject private var imports = XtoolImportCoordinator.shared
    private var importSnapshot: XtoolImportCoordinator.Snapshot? { imports.snapshot(for: imports.scope(host: host, store: store)) }
    private var importing: Bool {
        guard let snapshot = importSnapshot else { return false }
        return snapshot.isBusy || snapshot.phase == .paused || (snapshot.phase == .failed && snapshot.canResume)
    }
    @State private var artifactPath = ""
    @State private var localURL: URL?
    @State private var watch = UUID()
    @State private var terminalState: String?
    @State private var forceRefresh = false
    @Environment(\.openedPullRefreshRevision) private var pullRefreshRevision
    @ObservedObject private var theme = ThemeStore.shared

    private var scope: String {
        let address: String
        switch host {
        case .openCode: address = store.connection?.baseURL ?? ""
        case .codex(let api): address = api.serverAddress
        }
        return OpenCodeXtool.key(address, "chat." + directory + "." + messageID)
    }

    private var busy: Bool { working || running || importing || checkingArchive }
    private var name: String { (directory as NSString).lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IntegrationBrandBadge(name: "xtool", symbol: "hammer.fill", size: 42)
                VStack(alignment: .leading, spacing: 4) {
                    ChatWordText(request == .setup ? L10n.text("Инструменты iOS") : "IPA · xtool", field: "xtool.title").font(.headline)
                    Text(verbatim: name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if request != .setup {
                Text(request == .debug ? "Debug · IPA" : "Release · IPA").font(.caption).foregroundStyle(.secondary)
            }
            ChatWordText(L10n.text("Swift, xtool и iOS SDK устанавливаются на сервере, IPA не подписывается."), field: "xtool.description")
                .font(.caption).foregroundStyle(.secondary)
            if !importing && !status.isEmpty {
                HStack {
                    if running { ProgressView().controlSize(.small) }
                    Text(verbatim: running && operation == .setup ? (installProgress?.stage.title ?? status) : status).font(.subheadline)
                }
            }
            if importing || sdkMissing && !archiveAvailable && !(running && operation == .setup) {
                VStack(alignment: .leading, spacing: 6) {
                    ChatWordText(CatalogLanguage.text("Нужен SDK для компиляции, не для подписи. Подойдут собственный Xcode.xip, Xcode.app или darwin.xtoolsdk из официального Xcode.", "The SDK is required for compiling, not signing. Use your own Xcode.xip, Xcode.app or darwin.xtoolsdk built from official Xcode.", "SDK потрібен для компіляції, а не підпису. Підійдуть власний Xcode.xip, Xcode.app або darwin.xtoolsdk з офіційного Xcode."), field: "xtool.sdk.description")
                        .font(.caption).foregroundStyle(.secondary)
                    XtoolImportControl(host: host, disabled: working || running || directory.isEmpty, onImported: {
                        guard !working, !running, terminalState != "ready", terminalState != "built", artifactPath.isEmpty else { return }
                        status = CatalogLanguage.text("Архив импортирован · подтвердите установку", "Archive imported · confirm installation", "Архів імпортовано · підтвердьте встановлення")
                        issue = nil
                        sdkMissing = true
                        rememberTerminal("imported")
                        Task { await refreshArchive() }
                    })
                }
            }
            if !output.isEmpty {
                DisclosureGroup("Журнал") {
                    ScrollView {
                        Text(verbatim: output).font(.caption.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 180)
                }.font(.caption)
            }
            if terminalState != nil && output.isEmpty && !busy {
                Button {
                    forceRefresh = true
                    watch = UUID()
                } label: {
                    Label(CatalogLanguage.text("Загрузить журнал", "Load log", "Завантажити журнал"), systemImage: "doc.text")
                        .font(.caption.weight(.medium))
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            }
            if !importing && request != .setup {
                Button { confirmation = request } label: {
                    Label("Собрать IPA", systemImage: "hammer")
                        .frame(maxWidth: .infinity)
                }.nativeStretchActionButton().disabled(busy || directory.isEmpty || sdkMissing)
            }
            if !importing && running && operation == .setup {
                Button {} label: {
                    XtoolInstallProgressLabel(progress: installProgress)
                }.nativeStretchActionButton().tint(AppTheme.accent).disabled(true)
            } else if !importing && (!sdkMissing || archiveAvailable) {
                Button { confirmation = .setup } label: {
                    Label(sdkMissing ? CatalogLanguage.text("Продолжить", "Continue", "Продовжити") : CatalogLanguage.text("Установить", "Install", "Встановити"), systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }.nativeStretchActionButton().tint(AppTheme.accent).disabled(busy || directory.isEmpty || (sdkMissing && !archiveAvailable))
            }
            if let issue { Text(verbatim: L10n.diagnostic(issue)).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            if !artifactPath.isEmpty {
                if case .codex(let api) = host, api.featherAvailable {
                    Button { openFeather(api) } label: {
                        Label("Открыть в Feather", systemImage: "arrow.up.forward.app")
                    }.disabled(busy)
                }
                if let localURL {
                    ShareLink(item: localURL) { Label("Экспорт IPA · Feather", systemImage: "square.and.arrow.up") }
                } else {
                    Button { download() } label: { Label("Скачать IPA", systemImage: "arrow.down.circle") }.disabled(busy)
                }
            }
        }
        .padding(14)
        .chatIntegrationSurface()
        .alert(
            confirmation == .setup ? L10n.text("Установить xtool?") : L10n.text("Запустить сборку?"),
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { action in
            Button(action == .setup ? L10n.text("Подтвердить установку") : L10n.text("Подтвердить сборку")) {
                start(action)
            }
            Button("Отмена", role: .cancel) { confirmation = nil }
        } message: { action in
            if action == .setup {
                Text(verbatim: sdkMissing ? CatalogLanguage.text("Установить iOS SDK?", "Install iOS SDK?", "Встановити iOS SDK?") : CatalogLanguage.text("На сервер будут скачаны Swift и xtool.", "Swift and xtool will be downloaded to the server.", "На сервер буде завантажено Swift і xtool."))
            } else {
                Text(verbatim: directory + "\n" + L10n.text("В сборку попадут все изменения в папке. Выбирайте только доверенные проекты."))
            }
        }
        .task(id: watch) {
            await resume()
        }
        .onChange(of: pullRefreshRevision) { revision in
            guard revision != nil, !working, !importing else { return }
            if running { watch = UUID() }
            else if sdkMissing && !checkingArchive { Task { await refreshArchive() } }
        }
    }

    private func remember() {
        let defaults = UserDefaults.standard
        defaults.set(operation?.rawValue, forKey: scope + ".operation")
        defaults.set(job, forKey: scope + ".job")
        defaults.removeObject(forKey: scope + ".terminal")
        terminalState = nil
    }

    private func rememberTerminal(_ state: String) {
        terminalState = state
        UserDefaults.standard.set(["job": job, "state": state, "artifact": artifactPath, "sdkMissing": sdkMissing], forKey: scope + ".terminal")
    }

    private func restoreTerminal() -> Bool {
        guard let cached = UserDefaults.standard.dictionary(forKey: scope + ".terminal"),
              cached["job"] as? String == job,
              let state = cached["state"] as? String else { return false }
        switch state {
        case "ready", "missing", "setupFailed":
            sdkMissing = cached["sdkMissing"] as? Bool ?? false
            setupResult(state == "setupFailed" ? "failed" : state, save: false)
        case "imported":
            sdkMissing = true
            status = CatalogLanguage.text("Архив импортирован · подтвердите установку", "Archive imported · confirm installation", "Архів імпортовано · підтвердьте встановлення")
            issue = nil
        case "built":
            status = L10n.text("Сборка завершена")
            if let path = cached["artifact"] as? String,
               path.hasPrefix(URL(fileURLWithPath: directory).standardizedFileURL.path + "/"),
               path.hasSuffix(".ipa") { artifactPath = path }
        case "buildFailed":
            status = L10n.text("Ошибка сборки")
        case "disabled":
            status = CatalogLanguage.text("xtool отключён", "xtool disabled", "xtool вимкнено")
        case "needsSetup":
            status = L10n.text("Сначала установите / проверьте xtool и iOS SDK.")
        default: return false
        }
        terminalState = state
        running = false
        return true
    }

    private func start(_ action: XtoolChatRequest) {
        guard !busy else { return }
        confirmation = nil
        working = true
        output = ""; issue = nil; artifactPath = ""; localURL = nil; installProgress = nil
        status = L10n.text("Запуск…")
        Task { @MainActor in
            defer { working = false }
            do {
                let nextJob: String
                switch host {
                case .openCode:
                    let command = try action == .setup ? OpenCodeXtool.setupCommand(sdkOnly: sdkMissing) :
                        OpenCodeXtool.buildCommand(configuration: action.rawValue, isFree: store.isOpenCodeFree)
                    let result = try await store.createShell(command: command, directory: directory)
                    nextJob = result.id
                    LiveWork.set("opencode.xtool." + scope, kind: action == .setup ? .setup : .build, count: 1)
                case .codex(let api):
                    guard api.supportsXtool else { throw GatewayError(L10n.text("Обновите сервер Codex")) }
                    if action == .setup {
                        guard api.supportsToolSetup else { throw GatewayError(L10n.text("Обновите сервер Codex")) }
                        if api.supportsXtoolPhasedSetup { _ = try await api.call("xtool/setup", ["phase": sdkMissing ? "sdk" : "tools"]) }
                        else { _ = try await api.call("xtool/setup") }
                        nextJob = "setup"
                    } else {
                        if api.supportsToolSetup {
                            var check = try await api.call("xtool/setupStatus")
                            while check["state"] as? String == "checking" {
                                try await Task.sleep(nanoseconds: 500_000_000)
                                check = try await api.call("xtool/setupStatus")
                            }
                            guard check["state"] as? String == "ready" else {
                                throw GatewayError(L10n.text("Сначала установите / проверьте xtool и iOS SDK."))
                            }
                        }
                        let result = try await api.call("xtool/start", ["cwd":directory, "configuration":action.rawValue])
                        guard let id = result["id"] as? String else { throw GatewayError(L10n.text("Не удалось запустить")) }
                        nextJob = id
                    }
                }
                operation = action
                job = nextJob
                remember()
                running = true
                watch = UUID()
            } catch {
                issue = error.localizedDescription
                status = L10n.text("Не удалось запустить")
            }
        }
    }

    private func resume() async {
        if operation == nil {
            let defaults = UserDefaults.standard
            operation = XtoolChatRequest(rawValue: defaults.string(forKey: scope + ".operation") ?? "")
            job = defaults.string(forKey: scope + ".job") ?? ""
        }
        guard let action = operation, !job.isEmpty else { return }
        let refresh = forceRefresh
        forceRefresh = false
        if !refresh, restoreTerminal() { if sdkMissing && !importing { await refreshArchive() }; return }
        running = true
        issue = nil; installProgress = nil
        status = L10n.text(action == .setup ? "Проверка инструментов" : "Сборка…")
        do {
            switch host {
            case .openCode:
                var cursor = 0
                var progressParser = XtoolInstallProgress.LogParser()
                output = ""
                while !Task.isCancelled {
                    let state = try await store.shellStatus(id: job, directory: directory)
                    LiveWork.set("opencode.xtool." + scope, kind: action == .setup ? .setup : .build, count: state.isRunning ? 1 : 0)
                    repeat {
                        let page = try await store.shellOutput(id: job, directory: directory, cursor: cursor)
                        guard page.cursor > cursor else { break }
                        cursor = page.cursor
                        if action == .setup { progressParser.append(page.output) }
                        output = String((output + page.output).suffix(60000))
                    } while !state.isRunning && !Task.isCancelled
                    if !state.isRunning {
                        try Task.checkCancellation()
                        let lines = output.components(separatedBy: .newlines)
                        if action == .setup {
                            archiveAvailable = lines.contains("@archiveAvailable")
                            if lines.contains("@toolsReady") && !lines.contains("@ready") { sdkMissing = true }
                            setupResult(lines.contains("@ready") && !state.failed ? "ready" : lines.contains("@missing") && !state.failed ? "missing" : "failed")
                        } else if lines.contains("@integrationDisabled") {
                            status = CatalogLanguage.text("xtool отключён", "xtool disabled", "xtool вимкнено")
                            rememberTerminal("disabled")
                        } else if lines.contains("@needsSetup") {
                            status = L10n.text("Сначала установите / проверьте xtool и iOS SDK.")
                            rememberTerminal("needsSetup")
                        } else { buildResult(!state.failed && lines.contains("@buildSuccess")) }
                        break
                    }
                    if action == .setup { installProgress = progressParser.progress }
                    try await Task.sleep(nanoseconds: 1_500_000_000)
                }
            case .codex(let api):
                while !Task.isCancelled {
                    if action == .setup {
                        let result = try await api.call("xtool/setupStatus")
                        try Task.checkCancellation()
                        let state = result["state"] as? String ?? "failed"
                        output = result["diagnostic"] as? String ?? ""
                        if let message = result["message"] as? String { issue = message }
                        if let available = result["archiveAvailable"] as? Bool { archiveAvailable = available }
                        if result["toolsReady"] as? Bool == true && state != "ready" { sdkMissing = true }
                        if !["running","checking"].contains(state) { setupResult(state); break }
                        installProgress = state == "running" ? XtoolInstallProgress.gateway(stage: result["stage"] as? String, percent: result["percent"] as? Int) : nil
                        status = L10n.text(state == "running" ? "Установка…" : "Проверка инструментов")
                    } else {
                        let result = try await api.call("xtool/status")
                        try Task.checkCancellation()
                        guard result["id"] as? String == job,
                              result["folder"] as? String == directory else {
                            status = L10n.text("Сборка больше недоступна"); break
                        }
                        output = result["log"] as? String ?? ""
                        if result["state"] as? String != "running" {
                            buildResult(result["state"] as? String == "finished"); break
                        }
                    }
                    try await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
            if !Task.isCancelled { running = false; installProgress = nil }
        } catch {
            if !Task.isCancelled {
                issue = error.localizedDescription
                status = L10n.text("Не удалось проверить состояние")
                running = false; installProgress = nil
            }
        }
    }

    @MainActor private func refreshArchive() async {
        guard !running, !working, !importing, !checkingArchive else { return }
        checkingArchive = true; archiveAvailable = false
        defer { checkingArchive = false }
        do {
            switch host {
            case .openCode:
                let result = try await store.createShell(command: OpenCodeXtool.checkCommand(), directory: directory)
                var cursor = 0, lines = ""
                for _ in 0..<120 {
                    try Task.checkCancellation()
                    let state = try await store.shellStatus(id: result.id, directory: directory)
                    repeat {
                        let page = try await store.shellOutput(id: result.id, directory: directory, cursor: cursor)
                        guard page.cursor > cursor else { break }
                        cursor = page.cursor; lines += page.output
                    } while !state.isRunning
                    if !state.isRunning {
                        let markers = lines.components(separatedBy: .newlines)
                        archiveAvailable = markers.contains("@archiveAvailable")
                        sdkMissing = markers.contains("@missing") || markers.contains("@toolsReady") && !markers.contains("@ready")
                        return
                    }
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
            case .codex(let api):
                let params: CodexJSON = api.supportsXtoolPhasedSetup ? ["refresh": true] : [:]
                var result = try await api.call("xtool/setupStatus", params)
                for _ in 0..<120 {
                    try Task.checkCancellation()
                    if !["checking","running"].contains(result["state"] as? String ?? "") { break }
                    try await Task.sleep(nanoseconds: 500_000_000)
                    result = try await api.call("xtool/setupStatus")
                }
                archiveAvailable = result["archiveAvailable"] as? Bool ?? (importSnapshot?.phase == .finished)
                sdkMissing = result["state"] as? String == "missing" || result["toolsReady"] as? Bool == true && result["state"] as? String != "ready"
            }
        } catch is CancellationError { return }
        catch { issue = L10n.error(error) }
    }

    private func setupResult(_ state: String, save: Bool = true) {
        sdkMissing = state == "missing" || (state == "failed" && sdkMissing)
        if save { rememberTerminal(state == "ready" ? "ready" : state == "missing" ? "missing" : "setupFailed") }
        switch state {
        case "ready":
            status = L10n.text("Swift, xtool и iOS SDK готовы")
            issue = nil
        case "missing":
            status = CatalogLanguage.text("Ожидание iOS SDK", "Waiting for iOS SDK", "Очікування iOS SDK")
            issue = nil
        default: status = L10n.text("Ошибка установки")
        }
    }

    private func buildResult(_ success: Bool) {
        status = L10n.text(success ? "Сборка завершена" : "Ошибка сборки")
        guard success else { rememberTerminal("buildFailed"); return }
        let base = URL(fileURLWithPath: directory, isDirectory: true).standardizedFileURL
        for line in output.components(separatedBy: .newlines).reversed() {
            guard let marker = line.range(of: "Wrote to ") else { continue }
            let file = String(line[marker.upperBound...]).trimmingCharacters(in: .whitespaces)
            let path = URL(fileURLWithPath: file, relativeTo: base).standardizedFileURL.path
            if path.hasPrefix(base.path + "/"), path.hasSuffix(".ipa") { artifactPath = path }
            break
        }
        if artifactPath.isEmpty { issue = L10n.text("IPA не найден в журнале сборки.") }
        rememberTerminal("built")
    }

    private func openFeather(_ api: CodexGateway) {
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let url = try await api.featherURL(job: job, path: artifactPath)
                openURL(url) { accepted in
                    if !accepted { issue = L10n.text("Установите Feather или скачайте IPA вручную.") }
                }
            } catch { issue = error.localizedDescription }
        }
    }

    private func download() {
        working = true; issue = nil
        Task { @MainActor in
            defer { working = false }
            do {
                let data: Data
                switch host {
                case .openCode:
                    let prefix = URL(fileURLWithPath: directory).standardizedFileURL.path + "/"
                    guard artifactPath.hasPrefix(prefix) else { throw GatewayError(L10n.text("Проверьте путь IPA")) }
                    data = try await store.readServerFile(directory: directory, path: String(artifactPath.dropFirst(prefix.count)))
                case .codex(let api):
                    let result = try await api.call("fs/readFile", ["path":artifactPath])
                    guard let raw = result["dataBase64"] as? String, let bytes = Data(base64Encoded: raw) else {
                        throw GatewayError(L10n.text("Сервер не вернул IPA"))
                    }
                    data = bytes
                }
                guard data.starts(with: [0x50, 0x4b, 0x03, 0x04]) else { throw GatewayError(L10n.text("Файл не является архивом IPA")) }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent((artifactPath as NSString).lastPathComponent)
                try data.write(to: url, options: .atomic)
                localURL = url
            } catch { issue = error.localizedDescription }
        }
    }
}
