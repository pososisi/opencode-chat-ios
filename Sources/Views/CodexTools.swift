import SwiftUI
import UIKit

private struct CodexFileExport: Identifiable {
    let url: URL
    var id: URL { url }
}

struct CodexFiles: View {
    @EnvironmentObject private var api: CodexGateway
    let path: String
    @State private var entries: [CodexJSON] = []
    @State private var preview = ""
    @State private var previewPath = ""
    @State private var modifiedAt: Double?
    @State private var showing = false
    @State private var loading = false
    @State private var problem: String?
    @State private var name = ""
    @State private var createFolder = false
    @State private var createFile = false
    @State private var export: CodexFileExport?

    var body: some View {
        List {
            Section { Label(path, systemImage: "folder").font(.caption).textSelection(.enabled) }
            if loading && entries.isEmpty { ProgressView("Читаем файлы…") }
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    Button("Повторить") { Task { await load() } }
                }
            } else if !loading && entries.isEmpty {
                Text("Папка пустая").foregroundStyle(.secondary)
            }
            ForEach(entries.indices, id: \.self) { i in
                let entry = entries[i]
                let name = entry["fileName"] as? String ?? entry["name"] as? String ?? ""
                let child = (path as NSString).appendingPathComponent(name)
                if entry["isDirectory"] as? Bool == true {
                    NavigationLink { CodexFiles(path: child) } label: {
                        Label(name, systemImage: "folder.fill")
                    }
                } else {
                    Button { Task { await read(child, download: false) } } label: {
                        HStack {
                            Label(name, systemImage: "doc")
                            Spacer()
                            if let size = entry["size"] as? Int {
                                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.contextMenu {
                        Button { Task { await read(child, download: true) } } label: { Label("Скачать файл", systemImage: "square.and.arrow.down") }
                    }.disabled(loading)
                }
            }
        }
        .scrollContentBackground(.hidden).background(AppBackdrop())
        .navigationTitle((path as NSString).lastPathComponent)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { name = ""; createFolder = true } label: { Label("Новая папка", systemImage: "folder.badge.plus") }
                    Button { name = ""; createFile = true } label: { Label("Новый файл", systemImage: "doc.badge.plus") }
                    Button { Task { await load() } } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                } label: { Image(systemName: "plus.circle") }
            }
        }
        .alert("Новая папка", isPresented: $createFolder) {
            TextField("Название", text: $name)
            Button("Создать") { Task { await create(directory: true) } }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Новый файл", isPresented: $createFile) {
            TextField("Имя файла", text: $name).textInputAutocapitalization(.never)
            Button("Создать") { Task { await create(directory: false) } }
            Button("Отмена", role: .cancel) {}
        }
        .sheet(isPresented: $showing) {
            NavigationStack {
                VStack {
                    if let problem { Text(problem).foregroundStyle(.red).font(.caption).padding() }
                    if modifiedAt != nil {
                        TextEditor(text: $preview).font(.body.monospaced()).autocorrectionDisabled()
                    } else {
                        ScrollView { Text(preview).font(.body.monospaced()).textSelection(.enabled).padding() }
                    }
                }.navigationTitle((previewPath as NSString).lastPathComponent)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Закрыть") { showing = false }
                        }
                        ToolbarItemGroup(placement: .confirmationAction) {
                            Button { Task { await read(previewPath, download: true) } } label: { Image(systemName: "square.and.arrow.up") }
                            if modifiedAt != nil { Button("Сохранить") { Task { await save() } }.disabled(loading) }
                        }
                    }
            }
        }
        .sheet(item: $export) { item in ActivityView(items: [item.url]) }
        .refreshable { await load() }
        .task(id: path) { await load() }
    }

    @MainActor private func load() async {
        loading = true
        problem = nil
        defer { loading = false }
        do {
            let result = try await api.call("fs/readDirectory", ["path":path])
            entries = result["entries"] as? [CodexJSON] ?? []
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    @MainActor private func read(_ child: String, download: Bool) async {
        guard !loading else { return }
        loading = true
        problem = nil
        defer { loading = false }
        do {
            let result = try await api.call("fs/readFile", ["path":child])
            guard let encoded = result["dataBase64"] as? String, let data = Data(base64Encoded: encoded)
            else { throw GatewayError("Сервер не вернул файл") }
            if !download, data.count <= 180_000, let text = String(data:data,encoding:.utf8), !text.contains("\0") {
                preview = text
                previewPath = child
                modifiedAt = result["modifiedAt"] as? Double
                showing = true
            } else {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let url = folder.appendingPathComponent((child as NSString).lastPathComponent)
                try data.write(to:url,options:.atomic)
                showing = false
                export = CodexFileExport(url:url)
            }
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    @MainActor private func create(directory: Bool) async {
        guard !loading else { return }
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty, title != ".", title != "..", !title.contains("/") else {
            problem = "Введите имя без разделителей"; return
        }
        let child = (path as NSString).appendingPathComponent(title)
        do {
            if directory { _ = try await api.call("workspace/createDirectory", ["path":child]) }
            else { _ = try await api.call("workspace/write", ["path":child,"dataBase64":"","create":true]) }
            await load()
        } catch { problem = error.localizedDescription }
    }

    @MainActor private func save() async {
        guard let modifiedAt, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let data = Data(preview.utf8)
            guard data.count <= 180_000 else { throw GatewayError("Файл превышает лимит редактирования 180 КБ") }
            let result = try await api.call("workspace/write", ["path":previewPath,"dataBase64":data.base64EncodedString(),"modifiedAt":modifiedAt])
            self.modifiedAt = result["modifiedAt"] as? Double
            showing = false
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}

struct CodexConsole: View {
    let directory: String
    @EnvironmentObject private var api: CodexGateway
    @State private var command = ""
    @State private var output = ""
    @State private var currentDirectory = ""
    @State private var job = ""
    @State private var running = false
    @State private var requesting = false
    @State private var direct = false
    @State private var confirmDirect = false
    @State private var problem: String?
    @State private var history: [String] = []
    @State private var poll = UUID()
    @State private var directoryInput = ""
    @State private var askDirectory = false
    private var workdir: String { currentDirectory.isEmpty ? directory : currentDirectory }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { directoryInput = workdir; askDirectory = true } label: {
                    Label(workdir, systemImage: "folder.fill").font(.caption).lineLimit(1).truncationMode(.middle)
                }.disabled(running || requesting)
                Spacer()
                Menu {
                    Button("Изолированный проект") { direct = false }
                    Button("Прямая оболочка сервера") { confirmDirect = true }
                    if !history.isEmpty {
                        Section("История") { ForEach(Array(history.prefix(10)), id: \.self) { item in Button(item) { command = item } } }
                    }
                    Button("Очистить вывод") { output = "" }
                } label: { Image(systemName: "ellipsis.circle").frame(width:44,height:44) }
            }.padding(.horizontal)
            if direct { Text("Прямая оболочка · полный доступ пользователя сервера").font(.caption).foregroundStyle(.orange) }
            if let problem {
                HStack {
                    Text(problem).font(.caption).foregroundStyle(.red)
                    if running { Button("Повторить") { poll = UUID() }.font(.caption) }
                }.padding(.horizontal)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    Text(output.isEmpty ? "Введите команду. Например, pwd или ls." : output)
                        .font(.body.monospaced()).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading).padding()
                    Color.clear.frame(height:1).id("bottom")
                }.onChange(of:output) { _ in proxy.scrollTo("bottom",anchor:.bottom) }
            }
            HStack {
                TextField(running ? "Ввод в процесс" : "Команда", text:$command,axis:.vertical)
                    .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .lineLimit(1...3)
                Button { submit() } label: { Image(systemName:"arrow.up.circle.fill").font(.title2) }
                    .disabled(requesting || command.isEmpty)
                if running {
                    Button(role:.destructive) { Task { await stop() } } label: { Image(systemName:"stop.circle.fill").font(.title2) }
                        .disabled(requesting)
                }
                if requesting { ProgressView().controlSize(.small) }
            }.padding()
        }
        .background(AppBackdrop()).navigationTitle("Терминал")
        .navigationBarTitleDisplayMode(.inline)
        .task(id:directory) { if !running { currentDirectory = directory } }
        .task(id:poll) { await monitor() }
        .confirmationDialog("Включить прямую оболочку?",isPresented:$confirmDirect,titleVisibility:.visible) {
            Button("Включить") { direct = true }
            Button("Отмена",role:.cancel) {}
        } message: {
            Text("Команды выполняются вручную с правами пользователя VPS, могут менять файлы вне проекта и обращаться к сети. Используйте только на своём доверенном сервере.")
        }
        .alert("Рабочая папка",isPresented:$askDirectory) {
            TextField("Абсолютный путь",text:$directoryInput)
            Button("Открыть") { Task { await changeDirectory(directoryInput) } }
            Button("Отмена",role:.cancel) {}
        }
    }

    private func submit() {
        let line = command
        command = ""
        Task { @MainActor in
            requesting = true
            problem = nil
            defer { requesting = false }
            do {
                if running {
                    _ = try await api.call("terminal/write", ["id":job,"input":line+"\n"])
                } else {
                    if line == "cd" || line.hasPrefix("cd ") && !line.contains(";") && !line.contains("&&") && !line.contains("|") {
                        let target=line=="cd" ? directory : String(line.dropFirst(3)).trimmingCharacters(in:.whitespaces)
                        await changeDirectory(target)
                        return
                    }
                    history = Array(([line]+history.filter{$0 != line}).prefix(20))
                    output += "\n$ \(line)\n"
                    let result = try await api.call("terminal/start", ["command":line,"cwd":workdir,"direct":direct])
                    guard let id=result["id"] as? String else { throw GatewayError("Сервер не запустил терминал") }
                    job=id
                    running=true
                    prefix=output
                    poll=UUID()
                }
            } catch { problem=error.localizedDescription }
        }
    }
    @State private var prefix = ""
    @MainActor private func changeDirectory(_ target:String) async {
        do {
            let requested=target.hasPrefix("/") ? target : (workdir as NSString).appendingPathComponent(target)
            let result=try await api.call("workspace/directory",["path":requested])
            guard let path=result["path"] as? String else { throw GatewayError("Папка недоступна") }
            currentDirectory=path
        } catch { problem=error.localizedDescription }
    }
    @MainActor private func monitor() async {
        guard running,!job.isEmpty else{return}
        do {
            while running && !Task.isCancelled {
                let result=try await api.call("terminal/status",["id":job])
                output=String((prefix+(result["output"] as? String ?? "")).suffix(160000))
                running=result["state"] as? String == "running"
                if !running { output += "\nКод выхода "+String(result["exitCode"] as? Int ?? -1);return }
                try await Task.sleep(nanoseconds:500_000_000)
            }
        } catch {
            if !Task.isCancelled { problem=error.localizedDescription }
        }
    }
    @MainActor private func stop() async {
        do { _=try await api.call("terminal/stop",["id":job]);poll=UUID() }
        catch { problem=error.localizedDescription }
    }
}

struct CodexPlugins: View {
    @EnvironmentObject private var api: CodexGateway
    @State private var plugins: [CodexJSON] = []
    @State private var search = ""
    @State private var status = "Загрузка…"

    private func category(_ plugin: CodexJSON) -> String {
        let info = plugin["interface"] as? CodexJSON
        if let label = info?["category"] as? String, !label.isEmpty { return label }
        let name = (plugin["name"] as? String ?? "").lowercased()
        for (label, keys) in [("Фото", ["image", "photo"]), ("Видео", ["video","sora"]),
                              ("Дизайн", ["figma","design","canva"]), ("Разработка", ["git","code"])] {
            if keys.contains(where: { name.contains($0) }) { return label }
        }
        return "Другие"
    }

    private var groups: [String: [CodexJSON]] {
        Dictionary(grouping: plugins.filter {
            search.isEmpty || (category($0) + " " + ($0["name"] as? String ?? "")).localizedCaseInsensitiveContains(search)
        }, by: category)
    }

    var body: some View {
        List {
            if plugins.isEmpty { Text(status) }
            else if groups.isEmpty { Text("Ничего не найдено") }
            ForEach(groups.keys.sorted(), id: \.self) { key in
                Section(key) {
                    let rows = groups[key] ?? []
                    ForEach(rows.indices, id: \.self) { i in
                        let item = rows[i]
                        VStack(alignment: .leading) {
                            Text(item["name"] as? String ?? "—")
                            Text(item["enabled"] as? Bool == true ? "Включён" :
                                 (item["installed"] as? Bool == true ? "Установлен" : "Доступен"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(AppBackdrop())
        .searchable(text: $search, prompt: "Название или категория")
        .task {
            do {
                let response = try await api.call("plugin/list")
                let markets = response["marketplaces"] as? [CodexJSON] ?? []
                plugins = markets.flatMap { $0["plugins"] as? [CodexJSON] ?? [] }
                status = "Сервер не вернул плагинов"
            } catch { status = error.localizedDescription }
        }
    }
}
