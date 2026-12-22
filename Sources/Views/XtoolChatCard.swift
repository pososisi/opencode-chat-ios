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
    @State private var output = ""
    @State private var issue: String?
    @State private var sdkMissing = false
    @State private var sdkDeferred = false
    @State private var artifactPath = ""
    @State private var localURL: URL?
    @State private var watch = UUID()

    private var scope: String {
        let address: String
        switch host {
        case .openCode: address = store.connection?.baseURL ?? ""
        case .codex(let api): address = api.serverAddress
        }
        return OpenCodeXtool.key(address, "chat." + directory + "." + messageID)
    }

    private var busy: Bool { working || running }
    private var name: String { (directory as NSString).lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(request == .setup ? L10n.text("Инструменты iOS") : "IPA · xtool", systemImage: "hammer.fill")
                .font(.headline)
            Text(verbatim: name).font(.subheadline.weight(.semibold))
            if request != .setup {
                Text(request == .debug ? "Debug · IPA" : "Release · IPA").font(.caption).foregroundStyle(.secondary)
            }
            Text("Swift, xtool и iOS SDK устанавливаются на сервере, IPA не подписывается.")
                .font(.caption).foregroundStyle(.secondary)
            if !status.isEmpty {
                HStack {
                    if running { ProgressView().controlSize(.small) }
                    Text(verbatim: status).font(.subheadline)
                }
            }
            if let issue { Text(verbatim: L10n.diagnostic(issue)).font(.caption).foregroundStyle(sdkMissing ? AppTheme.accent : .red).textSelection(.enabled) }
            if sdkMissing {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: CatalogLanguage.text("Нужен SDK для компиляции, не для подписи. Подойдут собственный Xcode.xip, Xcode.app или darwin.xtoolsdk из официального Xcode.", "The SDK is required for compiling, not signing. Use your own Xcode.xip, Xcode.app or darwin.xtoolsdk built from official Xcode.", "SDK потрібен для компіляції, а не підпису. Підійдуть власний Xcode.xip, Xcode.app або darwin.xtoolsdk з офіційного Xcode."))
                        .font(.caption).foregroundStyle(.secondary)
                    if !sdkDeferred {
                        Button { deferSDK() } label: {
                            Label(CatalogLanguage.text("Пропустить пока", "Skip for now", "Пропустити поки"), systemImage: "minus.circle")
                                .frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered)
                    }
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
            if request != .setup {
                Button { confirmation = request } label: {
                    Label("Собрать IPA", systemImage: "hammer")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(busy || directory.isEmpty || sdkMissing)
            }
            Button { confirmation = .setup } label: {
                Label("Установить / проверить xtool", systemImage: "arrow.down.circle")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.bordered).disabled(busy || directory.isEmpty)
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
            if running {
                Button("Проверить состояние") { watch = UUID() }.font(.caption)
            }
        }
        .padding(14)
        .background(JuiceCardBackground(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(AppTheme.accent.opacity(0.16), lineWidth: 1))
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
                Text(verbatim: CatalogLanguage.text("На сервер будут скачаны Swift и xtool. Для сборки нужен собственный Xcode или готовый Darwin SDK. Импортируйте только доверенные файлы, соответствующие Swift и архитектуре сервера.", "Swift and xtool will be downloaded to the server. Builds need your own Xcode or a prepared Darwin SDK. Import only trusted files matching Swift and the server architecture.", "На сервер буде завантажено Swift і xtool. Для збирання потрібен власний Xcode або готовий Darwin SDK. Імпортуйте лише довірені файли, сумісні зі Swift та архітектурою сервера."))
            } else {
                Text(verbatim: directory + "\n" + L10n.text("В сборку попадут все изменения в папке. Выбирайте только доверенные проекты."))
            }
        }
        .task(id: watch) {
            sdkDeferred = UserDefaults.standard.bool(forKey: scope + ".sdkDeferred")
            await resume()
        }
    }

    private func remember() {
        let defaults = UserDefaults.standard
        defaults.set(operation?.rawValue, forKey: scope + ".operation")
        defaults.set(job, forKey: scope + ".job")
    }

    private func start(_ action: XtoolChatRequest) {
        guard !busy else { return }
        confirmation = nil
        if action == .setup { resetSDKDeferral() }
        working = true
        output = ""; issue = nil; artifactPath = ""; localURL = nil
        status = L10n.text("Запуск…")
        Task { @MainActor in
            defer { working = false }
            do {
                let nextJob: String
                switch host {
                case .openCode:
                    let command = try action == .setup ? OpenCodeXtool.setupCommand() :
                        OpenCodeXtool.buildCommand(configuration: action.rawValue)
                    let result = try await store.createShell(command: command, directory: directory)
                    nextJob = result.id
                    LiveWork.set("opencode.xtool." + scope, kind: action == .setup ? .setup : .build, count: 1)
                case .codex(let api):
                    guard api.supportsXtool else { throw GatewayError(L10n.text("Обновите сервер Codex")) }
                    if action == .setup {
                        guard api.supportsToolSetup else { throw GatewayError(L10n.text("Обновите сервер Codex")) }
                        _ = try await api.call("xtool/setup")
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
        running = true
        issue = nil
        status = L10n.text(action == .setup ? "Проверка инструментов" : "Сборка…")
        do {
            switch host {
            case .openCode:
                var cursor = 0
                output = ""
                while !Task.isCancelled {
                    let state = try await store.shellStatus(id: job, directory: directory)
                    LiveWork.set("opencode.xtool." + scope, kind: action == .setup ? .setup : .build, count: state.isRunning ? 1 : 0)
                    repeat {
                        let page = try await store.shellOutput(id: job, directory: directory, cursor: cursor)
                        guard page.cursor > cursor else { break }
                        cursor = page.cursor
                        output = String((output + page.output).suffix(60000))
                    } while !state.isRunning && !Task.isCancelled
                    if !state.isRunning {
                        let lines = output.components(separatedBy: .newlines)
                        if action == .setup {
                            setupResult(lines.contains("@ready") && !state.failed ? "ready" : lines.contains("@missing") && !state.failed ? "missing" : "failed")
                        } else if lines.contains("@needsSetup") {
                            status = L10n.text("Сначала установите / проверьте xtool и iOS SDK.")
                        } else { buildResult(!state.failed && lines.contains("@buildSuccess")) }
                        break
                    }
                    try await Task.sleep(nanoseconds: 1_500_000_000)
                }
            case .codex(let api):
                while !Task.isCancelled {
                    if action == .setup {
                        let result = try await api.call("xtool/setupStatus")
                        let state = result["state"] as? String ?? "failed"
                        output = result["diagnostic"] as? String ?? ""
                        if let message = result["message"] as? String { issue = message }
                        if !["running","checking"].contains(state) { setupResult(state); break }
                        if let percentage = result["percent"] as? Int {
                            status = L10n.text("Установка…") + " \(percentage)%"
                        } else { status = L10n.text("Установка…") }
                    } else {
                        let result = try await api.call("xtool/status")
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
            if !Task.isCancelled { running = false }
        } catch {
            if !Task.isCancelled {
                issue = error.localizedDescription
                status = L10n.text("Не удалось проверить состояние")
                running = false
            }
        }
    }

    private func deferSDK() {
        // Dismiss only the missing-SDK reminder. The real server state and
        // build prerequisites are unchanged. Explicit retry clears this choice.
        guard sdkMissing else { return }
        sdkDeferred = true
        UserDefaults.standard.set(true, forKey: scope + ".sdkDeferred")
        status = CatalogLanguage.text("SDK отложен · сборка недоступна", "SDK deferred · build unavailable", "SDK відкладено · збирання недоступне")
        issue = nil
    }

    private func resetSDKDeferral() {
        sdkDeferred = false
        UserDefaults.standard.removeObject(forKey: scope + ".sdkDeferred")
    }

    private func setupResult(_ state: String) {
        sdkMissing = state == "missing"
        switch state {
        case "ready":
            resetSDKDeferral()
            status = L10n.text("Swift, xtool и iOS SDK готовы")
            issue = nil
        case "missing":
            if sdkDeferred { deferSDK() }
            else {
                status = CatalogLanguage.text("Ожидание iOS SDK", "Waiting for iOS SDK", "Очікування iOS SDK")
                issue = CatalogLanguage.text("Поместите Xcode.xip, Xcode.app или darwin.xtoolsdk в ~/Downloads и повторите установку.", "Place Xcode.xip, Xcode.app or darwin.xtoolsdk in ~/Downloads, then retry installation.", "Помістіть Xcode.xip, Xcode.app або darwin.xtoolsdk у ~/Downloads і повторіть встановлення.")
            }
        default: status = L10n.text("Ошибка установки")
        }
    }

    private func buildResult(_ success: Bool) {
        status = L10n.text(success ? "Сборка завершена" : "Ошибка сборки")
        guard success else { return }
        let base = URL(fileURLWithPath: directory, isDirectory: true).standardizedFileURL
        for line in output.components(separatedBy: .newlines).reversed() {
            guard let marker = line.range(of: "Wrote to ") else { continue }
            let file = String(line[marker.upperBound...]).trimmingCharacters(in: .whitespaces)
            let path = URL(fileURLWithPath: file, relativeTo: base).standardizedFileURL.path
            if path.hasPrefix(base.path + "/"), path.hasSuffix(".ipa") { artifactPath = path }
            break
        }
        if artifactPath.isEmpty { issue = L10n.text("IPA не найден в журнале сборки.") }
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
