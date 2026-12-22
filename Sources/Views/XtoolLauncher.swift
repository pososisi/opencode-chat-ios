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
                    .disabled(!initialized || busy || running || (installer != nil && (installing || setupState == "missing" || setupState == "idle")) || !directory.hasPrefix("/"))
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
                    let command = configuration == "debug" ? "xtool dev build --ipa --configuration debug" : "xtool dev build --ipa --configuration release"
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
