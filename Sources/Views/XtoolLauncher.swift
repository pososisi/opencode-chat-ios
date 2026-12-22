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

    var body: some View {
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
                Button("Собрать IPA") { start() }
                    .disabled(!initialized || busy || running || !directory.hasPrefix("/"))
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
            Link("Установка xtool и iOS SDK", destination: URL(string: "https://xtool.sh/documentation/xtool/installation-linux/")!)
        } header: {
            Text("xtool · на сервере")
        } footer: {
            Text("Нужны Swift, настроенный xtool в PATH и iOS SDK. Собирается текущее содержимое папки, включая несохранённые в Git изменения. Выбирайте только доверенный проект. Поддержка Xcode-проектов зависит от версии xtool.")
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
