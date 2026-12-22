import SwiftUI
import UIKit

struct CodexFiles: View {
    @EnvironmentObject private var api: CodexGateway
    let path: String

    private func absolute(_ relative: String) throws -> String {
        guard path.hasPrefix("/"), !relative.hasPrefix("/"),
              !relative.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              !relative.contains("\0") else { throw WorkspaceError.invalidPath }
        return relative.isEmpty ? path : (path as NSString).appendingPathComponent(relative)
    }

    var body: some View {
        WorkspaceBrowser(root: path, title: (path as NSString).lastPathComponent,
                         list: { relative in
                             let result = try await api.call("workspace/list", ["path": try absolute(relative)])
                             guard let entries = result["entries"] as? [CodexJSON] else { throw WorkspaceError.unavailable }
                             return entries.compactMap { entry in
                                 guard let name = (entry["fileName"] ?? entry["name"]) as? String,
                                       !name.isEmpty, name != ".", name != "..", !name.contains("/") else { return nil }
                                 let child = relative.isEmpty ? name : (relative as NSString).appendingPathComponent(name)
                                 return WorkspaceEntry(path: child, isDirectory: entry["isDirectory"] as? Bool == true,
                                                       size: entry["size"] as? Int)
                             }
                         },
                         read: { relative in
                             let result = try await api.call("workspace/read", ["path": try absolute(relative)])
                             guard let encoded = result["dataBase64"] as? String, let data = Data(base64Encoded: encoded)
                             else { throw WorkspaceError.unavailable }
                             return WorkspaceSnapshot(data: data, modifiedAt: result["modifiedAt"] as? Double)
                         },
                         write: { relative, original, data in
                             guard let modifiedAt = original.modifiedAt else { throw WorkspaceError.unavailable }
                             let result = try await api.call("workspace/write", ["path": try absolute(relative),
                                                                                "dataBase64": data.base64EncodedString(),
                                                                                "modifiedAt": modifiedAt])
                             return WorkspaceSnapshot(data: data, modifiedAt: result["modifiedAt"] as? Double)
                         },
                         create: { relative, directory in
                             let target = try absolute(relative)
                             if directory {
                                 _ = try await api.call("workspace/createDirectory", ["path": target])
                             } else {
                                 _ = try await api.call("workspace/write", ["path": target, "dataBase64": "", "create": true])
                             }
                         })
        .id(path)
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
        .background(AppBackdrop()).navigationTitle(Text("Терминал"))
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

    private func pluginRow(_ item: CodexJSON) -> some View {
        let info = item["interface"] as? CodexJSON ?? [:]
        let name = (info["displayName"] as? String) ?? (item["name"] as? String) ?? "—"
        let author = (info["author"] as? String) ?? (item["author"] as? String)
            ?? ((item["author"] as? CodexJSON)?["name"] as? String)
        let description = (info["description"] as? String) ?? (info["shortDescription"] as? String)
            ?? (item["description"] as? String)
            ?? CatalogLanguage.text("Описание отсутствует", "No description provided", "Опис відсутній")
        let host = (item["_openedMarketplace"] as? String)
        let status = L10n.text(item["enabled"] as? Bool == true ? "Включён" :
                              (item["installed"] as? Bool == true ? "Установлен" : "Доступен"))
        let tags = [author, host, L10n.text(category(item)), status].compactMap { $0 }
        return IntegrationCatalogRow(title: name, detail: description, symbol: "puzzlepiece.extension.fill", tags: tags)
    }

    private var groups: [String: [CodexJSON]] {
        Dictionary(grouping: plugins.filter {
            search.isEmpty || (L10n.text(category($0)) + " " + ($0["name"] as? String ?? "") + " " + (($0["interface"] as? CodexJSON)?["description"] as? String ?? "")).localizedCaseInsensitiveContains(search)
        }, by: category)
    }

    var body: some View {
        List {
            if plugins.isEmpty { Text(status) }
            else if groups.isEmpty { Text("Ничего не найдено") }
            ForEach(groups.keys.sorted(), id: \.self) { key in
                Section(L10n.text(key)) {
                    let rows = groups[key] ?? []
                    ForEach(rows.indices, id: \.self) { i in
                        let item = rows[i]
                        pluginRow(item)
                    }
                }
            }
        }
        .settingsSurface()
        .searchable(text: $search, prompt: Text(verbatim: L10n.text("Название или категория")))
        .task {
            do {
                let response = try await api.call("plugin/list")
                let markets = response["marketplaces"] as? [CodexJSON] ?? []
                plugins = markets.flatMap { market in
                    (market["plugins"] as? [CodexJSON] ?? []).map { plugin in
                        var row = plugin
                        if let name = market["name"] as? String { row["_openedMarketplace"] = name }
                        return row
                    }
                }
                status = L10n.text("Сервер не вернул плагинов")
            } catch { status = error.localizedDescription }
        }
    }
}
