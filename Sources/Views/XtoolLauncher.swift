import SwiftUI

struct XtoolLauncher: View {
    let host: BuildHost
    let initialDirectory: String
    @Binding var busy: Bool
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var store: AppStore
    @State private var directory = ""
    @State private var folders: [String] = []
    @State private var configuration = "release"
    @State private var output = ""
    @State private var status = ""
    @State private var problem: String?
    @State private var artifact: URL?
    @State private var artifactPath = ""
    @State private var buildDirectory = ""
    @State private var job = ""
    @State private var shell = ""
    @State private var cursor = 0
    @State private var running = false
    @State private var poll = UUID()
    @State private var initialized = false

    private var available: Bool {
        if case .codex(let api) = host { return api.supportsXtool }
        return true
    }

    @State private var setupState = "checking"
    @State private var setupStage = "check"
    @State private var percent: Int?
    @State private var setupError: String?
    @State private var refreshSetup = UUID()
    @State private var requesting = false
    @State private var openEnabled = false
    @State private var openSetupTask = UUID()
    @State private var openSetupID = ""
    @State private var openSetupDirectory = ""
    @State private var openSetupCursor = 0
    @State private var openSetupLog = ""

    private var server: String { store.connection?.baseURL ?? "" }
    private var isOpenCode: Bool {
        if case .openCode = host { return true }
        return false
    }
    private func openKey(_ suffix: String) -> String { OpenCodeXtool.key(server, suffix) }
    private func persistOpenSetup() {
        let defaults = UserDefaults.standard
        defaults.set(openEnabled, forKey: openKey("enabled"))
        defaults.set(openSetupID, forKey: openKey("setupID"))
        defaults.set(openSetupDirectory, forKey: openKey("setupDirectory"))
    }

    private var openSetupPanel: some View {
        Section {
            if openEnabled {
                if installing {
                    if let percent {
                        ProgressView(value: Double(percent), total: 100) {
                            HStack { Text(stageTitle); Spacer(); Text("\(percent)%").monospacedDigit() }
                        }.tint(AppTheme.accent)
                    } else { ProgressView(stageTitle + "…") }
                    Text("Установка выполняется на сервере. Можно закрыть экран.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let setupError {
                    Text(setupError).foregroundStyle(.red)
                    Button("Повторить установку") { beginOpenSetup() }
                        .disabled(busy || running)
                } else if setupState == "missing" {
                    Label("Swift и xtool готовы", systemImage: "checkmark.circle.fill")
                    Text("Ожидаем ~/Xcode.xip на сервере. Когда архив загрузится, SDK импортируется автоматически, пока открыт этот экран.")
                        .font(.subheadline)
                    Link("Скачать Xcode у Apple", destination: URL(string: "https://developer.apple.com/download/all/?q=Xcode")!)
                } else {
                    Label("Swift, xtool и iOS SDK готовы", systemImage: "checkmark.circle.fill")
                }
                Button("Отключить xtool") {
                    Task { @MainActor in
                        guard !installing else { return }
                        do {
                            _ = try await store.createShell(command: OpenCodeXtool.disableCommand, directory: directory)
                            openEnabled = false
                            openSetupID = ""
                            openSetupTask = UUID()
                            persistOpenSetup()
                            await store.refreshXtoolInstructions()
                        } catch { setupError = error.localizedDescription }
                    }
                }.disabled(installing || running)
            } else {
                Label("На сервер будут скачаны файлы xtool и Swift. Нужно не менее 5 ГиБ и дополнительное место для SDK.", systemImage: "arrow.down.circle")
                    .font(.subheadline)
                if let setupError { Text(setupError).foregroundStyle(.red) }
                WelcomeAction(title: "Включить xtool") { beginOpenSetup() }
                    .disabled(busy || running || directory.isEmpty || server.isEmpty)
            }
            Text("Подписать и установить скачанный IPA можно в Feather через меню экспорта. Пароль OpenCode не передаётся сторонним приложениям.")
                .font(.footnote).foregroundStyle(.secondary)
        } header: { Text("На сервере") }
        .task(id: openSetupTask) { await watchOpenSetup() }
        .onChange(of: scenePhase) { phase in
            if phase == .active && openEnabled && setupState == "missing" && !requesting {
                openSetupTask = UUID()
            }
        }
    }

    private func beginOpenSetup() {
        guard !directory.isEmpty, !server.isEmpty, !requesting else { return }
        requesting = true
        setupError = nil
        setupState = "running"
        setupStage = "check"
        percent = nil
        openSetupCursor = 0
        openSetupLog = ""
        Task { @MainActor in
            defer { requesting = false }
            do {
                let command = try OpenCodeXtool.setupCommand(enable: true)
                let shell = try await store.createShell(command: command, directory: directory)
                openEnabled = true
                openSetupID = shell.id
                openSetupDirectory = directory
                persistOpenSetup()
                openSetupTask = UUID()
                await store.refreshXtoolInstructions()
            } catch {
                setupState = "failed"
                setupError = error.localizedDescription
            }
        }
    }

    private func watchOpenSetup() async {
        guard openEnabled, !openSetupID.isEmpty else { return }
        do {
            while !Task.isCancelled {
                let state = try await store.shellStatus(id: openSetupID, directory: openSetupDirectory)
                repeat {
                    let page = try await store.shellOutput(id: openSetupID, directory: openSetupDirectory, cursor: openSetupCursor)
                    guard page.cursor > openSetupCursor else { break }
                    openSetupCursor = page.cursor
                    openSetupLog = String((openSetupLog + page.output).suffix(120000))
                } while !state.isRunning && !Task.isCancelled
                let lines = openSetupLog.split(whereSeparator: { $0.isNewline }).map(String.init)
                if let marker = lines.last(where: { $0.range(of: "^@[a-zA-Z]+$", options: .regularExpression) != nil }) {
                    let nextStage = String(marker.dropFirst())
                    if setupStage != nextStage { setupStage = nextStage; percent = nil }
                }
                if ["swiftDownload", "xtoolDownload"].contains(setupStage),
                   let last = lines.last(where: { $0.range(of: #"\d{1,3}(?:\.\d+)?%\s*$"#, options: .regularExpression) != nil }),
                   let match = last.range(of: #"\d{1,3}(?:\.\d+)?%(?=\s*$)"#, options: .regularExpression),
                   let value = Double(last[match].dropLast()) {
                    percent = min(100, Int(value))
                }
                if state.isRunning {
                    setupState = "running"
                    try await Task.sleep(nanoseconds: 900_000_000)
                } else {
                    percent = nil
                    // Never treat an unknown exit status, missing output or truncated result as success.
                    let terminalMarker = lines.last(where: { ["@ready", "@missing", "@failed"].contains($0) })
                    if state.failed || terminalMarker == "@failed" || terminalMarker == nil {
                        setupState = "failed"
                        setupError = openSetupLog.isEmpty ? "Установщик не подтвердил завершение." : String(openSetupLog.suffix(1800))
                        return
                    }
                    if terminalMarker == "@ready" {
                        setupState = "ready"
                        return
                    }
                    setupState = "missing"
                    await waitForOpenArchive()
                    return
                }
            }
        } catch {
            if !Task.isCancelled { setupState = "failed"; setupError = error.localizedDescription }
        }
    }
    private func waitForOpenArchive() async {
        var previousStamp: String?
        do {
            while openEnabled && !Task.isCancelled && setupState == "missing" {
                try await Task.sleep(nanoseconds: 10_000_000_000)
                guard scenePhase == .active, !busy, !running, !requesting else {
                    previousStamp = nil
                    continue
                }
                let probe = try await store.createShell(command: OpenCodeXtool.archiveCheckCommand, directory: openSetupDirectory)
                var state = probe
                while state.isRunning {
                    try await Task.sleep(nanoseconds: 200_000_000)
                    state = try await store.shellStatus(id: probe.id, directory: openSetupDirectory)
                }
                guard !Task.isCancelled, openEnabled, setupState == "missing" else { return }
                let page = try await store.shellOutput(id: probe.id, directory: openSetupDirectory, cursor: 0)
                let stamp = state.failed ? nil : page.output.split(whereSeparator: { $0.isNewline })
                    .map(String.init).last(where: { $0.hasPrefix("@archive:") })
                if let stamp, stamp == previousStamp {
                    beginOpenSetup()
                    return
                }
                previousStamp = stamp
            }
        } catch {
            if !Task.isCancelled && openEnabled {
                setupError = error.localizedDescription
                setupState = "failed"
            }
        }
    }
    @Environment(\.scenePhase) private var scenePhase

    private var installer: CodexGateway? {
        if case .codex(let api) = host, api.supportsToolSetup { return api }
        return nil
    }

    private var stageTitle: String {
        switch setupStage {
        case "swift": return "Подготовка Swift"
        case "swiftDownload": return "Загрузка Swift"
        case "verify": return "Проверка подписи Swift"
        case "extract": return "Распаковка Swift"
        case "xtoolDownload": return "Загрузка xtool"
        case "xtoolInstall": return "Установка xtool"
        case "sdk": return "Проверка iOS SDK"
        case "import": return "Импорт iOS SDK из Xcode"
        case "missing": return "Ожидание архива Xcode"
        case "ready": return "Инструменты готовы"
        default: return "Проверка инструментов"
        }
    }

    private var installing: Bool {
        requesting || setupState == "checking" || setupState == "running"
    }

    private func setupPanel(_ api: CodexGateway) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Label("Инструменты iOS", systemImage: "hammer.fill")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                if let setupError {
                    Label(setupError, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                    Button("Проверить состояние") {
                        self.setupError = nil
                        refreshSetup = UUID()
                    }.frame(minHeight: 44)
                } else if installing {
                    if let percent {
                        ProgressView(value: Double(percent), total: 100) {
                            Text(stageTitle)
                        } currentValueLabel: {
                            Text("\(percent)%").monospacedDigit()
                        }.progressViewStyle(.linear).tint(AppTheme.accent)
                    } else {
                        HStack(spacing: 12) {
                            ProgressView().accessibilityHidden(true)
                            Text(stageTitle + "…")
                        }
                    }
                    Text("Можно закрыть этот экран. Установка продолжится на сервере.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if api.automaticXtool && !api.xtoolEnabled {
                    Label("На сервер будут скачаны файлы xtool и Swift. Оставьте 5 ГиБ для инструментов и дополнительное место для SDK.", systemImage: "arrow.down.circle")
                        .font(.subheadline)
                    Text(api.featherAvailable
                         ? "После сборки неподписанный IPA автоматически откроется в Feather."
                         : "Для автоматической передачи в Feather нужен HTTPS с доверенным сертификатом.")
                        .font(.footnote).foregroundStyle(.secondary)
                    WelcomeAction(title: "Включить xtool") { configure(api, "xtool/enable") }
                        .disabled(busy || running)
                } else if setupState == "ready" {
                    Label("Swift, xtool и iOS SDK готовы", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                } else {
                    if setupState == "missing" {
                        Label("Swift и xtool готовы", systemImage: "checkmark.circle.fill")
                        Text(api.xtoolEnabled
                             ? "Ожидаем ~/Xcode.xip на сервере. Импорт SDK начнётся автоматически."
                             : "Для iOS SDK сохраните архив Xcode 27.1 на сервере как ~/Xcode.xip.")
                            .font(.subheadline).textSelection(.enabled)
                        Link("Скачать Xcode у Apple", destination: URL(string: "https://developer.apple.com/download/all/?q=Xcode")!)
                            .frame(minHeight: 44)
                    } else if setupState == "failed" {
                        Label("Сбой на этапе «\(stageTitle)»", systemImage: "exclamationmark.triangle")
                        Text(setupMessage ?? "Проверьте интернет, свободное место и зависимости на сервере.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("Для Swift и xtool нужно 5 ГиБ на сервере. Если в домашней папке есть Xcode.xip, установим и iOS SDK.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if setupState != "missing" || !api.xtoolEnabled {
                        WelcomeAction(title: setupState == "missing" ? "Импортировать SDK" :
                            (setupState == "failed" ? "Повторить установку" : "Установить Swift и xtool")) {
                            configure(api, "xtool/setup")
                        }.disabled(busy || running)
                    }
                }
                if api.xtoolEnabled && !installing {
                    Button("Отключить автоматизацию") { configure(api, "xtool/disable") }
                        .font(.footnote).frame(minHeight: 44).disabled(busy || running)
                }
            }
            .padding(.vertical, 6)
            .buttonStyle(.borderless)
            .task(id: refreshSetup) {
                guard !requesting else { return }
                do {
                    repeat {
                        let update = try await api.call("xtool/setupStatus")
                        try Task.checkCancellation()
                        applySetup(update)
                        let waiting = api.xtoolEnabled && setupState == "missing"
                        if !installing && !waiting { return }
                        try await Task.sleep(nanoseconds: waiting ? 5_000_000_000 : 900_000_000)
                    } while !Task.isCancelled
                } catch {
                    if !Task.isCancelled { setupError = error.localizedDescription }
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active && !requesting { refreshSetup = UUID() }
            }
        } header: { Text("На сервере") }
    }

    @State private var setupMessage: String?

    private func configure(_ api: CodexGateway, _ method: String) {
        requesting = true
        Task { @MainActor in
            defer { requesting = false; refreshSetup = UUID() }
            do { applySetup(try await api.call(method)) }
            catch { setupError = error.localizedDescription }
        }
    }

    private func applySetup(_ result: CodexJSON) {
        setupError = nil
        setupState = result["state"] as? String ?? "failed"
        setupStage = result["stage"] as? String ?? "check"
        percent = result["percent"] as? Int
        setupMessage = result["message"] as? String
    }

    var body: some View {
        if let installer { setupPanel(installer) }
        if isOpenCode { openSetupPanel }
        Section {
            if available {
                if !folders.isEmpty {
                    Menu("Выбрать проект") {
                        ForEach(folders, id: \.self) { path in
                            Button(path) { directory = path }
                        }
                    }.disabled(busy || running)
                }
                TextField("Абсолютный путь к проекту", text: $directory, axis: .vertical)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).disabled(busy || running)
                Picker("Конфигурация", selection: $configuration) {
                    Text("Debug").tag("debug")
                    Text("Release").tag("release")
                }.pickerStyle(.segmented).disabled(busy || running)
                Text("xtool dev build --ipa --configuration \(configuration)")
                    .font(.caption.monospaced()).textSelection(.enabled)
                Button("Собрать IPA без подписи") { start() }
                    .disabled(!initialized || busy || running || (isOpenCode && (!openEnabled || setupState != "ready")) || (installer != nil && (installing || setupState == "missing" || setupState == "idle")) || !directory.hasPrefix("/"))
            } else {
                Text("Обновите сервер установщиком из версии 0.9.54 или новее.")
            }
            if case .codex(let api) = host, available {
                Button("Обновить сборку агента") {
                    Task { @MainActor in
                        busy = true
                        defer { busy = false }
                        do {
                            let last = try await api.call("xtool/status")
                            problem = nil
                            if last["state"] as? String == "idle" { status = "Сборок пока нет" }
                            else { apply(last); if running { poll = UUID() } }
                        } catch { problem = error.localizedDescription }
                    }
                }.disabled(busy || running)
            }
            if installer == nil {
                if case .codex = host {
                    Text("Для установки с iPhone обновите личный сервер командой из меню подключения.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Link("Ручная установка xtool и iOS SDK", destination: URL(string: "https://xtool.sh/documentation/xtool/installation-linux/")!)
            }
        } header: {
            Text("Проект · xtool")
        } footer: {
            Text("В сборку попадут все изменения в папке. Выбирайте только доверенные проекты.")
        }
        .task { await initialize() }
        .task(id: poll) { await monitor() }
        if !status.isEmpty || problem != nil {
            Section("Результат") {
                HStack {
                    if running || busy { ProgressView() }
                    Text(status)
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                if running && problem != nil {
                    Button("Повторить проверку") { problem = nil; poll = UUID() }
                }
                if !output.isEmpty {
                    ScrollView {
                        Text(output).font(.caption.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 270)
                }
                if !artifactPath.isEmpty, case .codex(let api) = host, api.featherAvailable {
                    Button { importIPA(api) } label: {
                        Label("Открыть в Feather", systemImage: "arrow.up.forward.app")
                    }.disabled(busy || running)
                    Text("Одноразовая ссылка на IPA действует 2 минуты. Подпись и установка — в Feather.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let artifact {
                    ShareLink(item: artifact) { Label("Поделиться IPA", systemImage: "square.and.arrow.up") }
                } else if !artifactPath.isEmpty {
                    Text(artifactPath).font(.caption).textSelection(.enabled)
                    Button("Скачать IPA на iPhone") { download() }.disabled(busy)
                }
            }
        }
    }

    private func initialize() async {
        guard !initialized, available else { return }
        directory = initialDirectory
        switch host {
        case .openCode:
            folders = store.visibleProjects.map { $0.canonical }
            let defaults = UserDefaults.standard
            openEnabled = defaults.bool(forKey: openKey("enabled"))
            openSetupID = defaults.string(forKey: openKey("setupID")) ?? ""
            openSetupDirectory = defaults.string(forKey: openKey("setupDirectory")) ?? ""
            if openEnabled {
                if openSetupID.isEmpty { setupState = "failed"; setupError = "Проверьте установку xtool." }
                else { openSetupTask = UUID() }
            }
            if directory.isEmpty { directory = folders.first ?? "" }
        case .codex(let api):
            if directory.isEmpty { directory = api.cwd }
            folders = [api.cwd]
            do {
                let last = try await api.call("xtool/status")
                if last["state"] as? String != "idle" {
                    apply(last)
                    if running { poll = UUID() }
                }
                let response = try await api.call("fs/readDirectory", ["path": api.cwd])
                for item in response["entries"] as? [CodexJSON] ?? [] {
                    if item["isDirectory"] as? Bool == true, let name = item["fileName"] as? String,
                       !name.hasPrefix(".") {
                        folders.append((api.cwd as NSString).appendingPathComponent(name))
                    }
                }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
        initialized = !Task.isCancelled
    }

    private func start() {
        guard !running && !busy else { return }
        busy = true
        output = ""
        artifact = nil
        artifactPath = ""
        problem = nil
        status = "Запуск…"
        buildDirectory = directory
        cursor = 0
        Task { @MainActor in
            defer { busy = false }
            do {
                switch host {
                case .openCode:
                    let command = OpenCodeXtool.buildCommand(configuration: configuration)
                    let info = try await store.createShell(command: command, directory: buildDirectory)
                    shell = info.id
                    running = true
                    status = "Сборка…"
                case .codex(let api):
                    let result = try await api.call("xtool/start", ["cwd": buildDirectory, "configuration": configuration])
                    apply(result)
                }
                poll = UUID()
            } catch {
                status = "Не удалось запустить"
                problem = error.localizedDescription
            }
        }
    }

    private func monitor() async {
        do {
            while running && !Task.isCancelled {
                try await Task.sleep(nanoseconds: 1_500_000_000)
                switch host {
                case .openCode:
                    let state = try await store.shellStatus(id: shell, directory: buildDirectory)
                    repeat {
                        let page = try await store.shellOutput(id: shell, directory: buildDirectory, cursor: cursor)
                        guard page.cursor > cursor else { break }
                        cursor = page.cursor
                        output = String((output + page.output).suffix(60000))
                    } while !state.isRunning && !Task.isCancelled
                    if !state.isRunning { finish(!state.failed) }
                case .codex(let api):
                    let result = try await api.call("xtool/status")
                    guard result["id"] as? String == job else {
                        running = false
                        status = "Сборка больше недоступна"
                        return
                    }
                    apply(result)
                }
            }
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    private func apply(_ result: CodexJSON) {
        artifact = nil
        artifactPath = ""
        job = result["id"] as? String ?? ""
        buildDirectory = result["folder"] as? String ?? directory
        output = result["log"] as? String ?? ""
        running = result["state"] as? String == "running"
        if running {
            status = "Сборка…"
            directory = buildDirectory
            configuration = result["configuration"] as? String ?? configuration
        } else {
            finish(result["state"] as? String == "finished")
        }
    }

    private func finish(_ success: Bool) {
        running = false
        status = success ? "Сборка завершена" : "Ошибка сборки"
        guard success else { return }
        for line in output.components(separatedBy: .newlines).reversed() {
            guard let marker = line.range(of: "Wrote to ") else { continue }
            let file = String(line[marker.upperBound...]).trimmingCharacters(in: .whitespaces)
            let base = URL(fileURLWithPath: buildDirectory, isDirectory: true).standardizedFileURL
            let path = URL(fileURLWithPath: file, relativeTo: base).standardizedFileURL.path
            if path.hasPrefix(base.path + "/"), path.hasSuffix(".ipa") { artifactPath = path }
            break
        }
    }

    private func importIPA(_ api: CodexGateway) {
        busy = true
        problem = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let url = try await api.featherURL(job: job, path: artifactPath)
                openURL(url) { accepted in
                    if !accepted { problem = "Установите Feather или скачайте IPA вручную." }
                }
            } catch { problem = error.localizedDescription }
        }
    }

    private func download() {
        busy = true
        problem = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let data: Data
                switch host {
                case .openCode:
                    let prefix = URL(fileURLWithPath: buildDirectory).standardizedFileURL.path + "/"
                    guard artifactPath.hasPrefix(prefix) else { throw GatewayError("Проверьте путь IPA") }
                    data = try await store.readServerFile(directory: buildDirectory, path: String(artifactPath.dropFirst(prefix.count)))
                case .codex(let api):
                    let result = try await api.call("fs/readFile", ["path": artifactPath])
                    guard let raw = result["dataBase64"] as? String, let decoded = Data(base64Encoded: raw)
                    else { throw GatewayError("Сервер не вернул IPA") }
                    data = decoded
                }
                guard data.starts(with: [0x50, 0x4b, 0x03, 0x04]) else { throw GatewayError("Файл не является архивом IPA") }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let url = dir.appendingPathComponent((artifactPath as NSString).lastPathComponent)
                try data.write(to: url, options: .atomic)
                artifact = url
            } catch { problem = error.localizedDescription }
        }
    }
}
