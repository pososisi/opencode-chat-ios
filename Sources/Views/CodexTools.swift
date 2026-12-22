import SwiftUI

struct CodexFiles: View {
    @EnvironmentObject private var api: CodexGateway
    let path: String
    @State private var entries: [CodexJSON] = []
    @State private var preview = ""
    @State private var showing = false

    var body: some View {
        List(entries.indices, id: \.self) { i in
            let entry = entries[i]
            let name = entry["fileName"] as? String ?? entry["name"] as? String ?? ""
            let child = (path as NSString).appendingPathComponent(name)
            if entry["isDirectory"] as? Bool == true {
                NavigationLink { CodexFiles(path: child) } label: { Label(name, systemImage: "folder") }
            } else {
                Button(name) {
                    api.run {
                        let result = try await api.call("fs/readFile", ["path": child])
                        guard let encoded = result["dataBase64"] as? String,
                              let data = Data(base64Encoded: encoded),
                              let text = String(data: data, encoding: .utf8)
                        else { throw GatewayError("Просмотр доступен только для текстовых файлов") }
                        preview = text
                        showing = true
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(AppBackdrop())
        .navigationTitle((path as NSString).lastPathComponent)
        .sheet(isPresented: $showing) {
            ScrollView { Text(preview).font(.body.monospaced()).textSelection(.enabled).padding() }
        }
        .task(id: path) {
            do {
                let result = try await api.call("fs/readDirectory", ["path": path])
                entries = result["entries"] as? [CodexJSON] ?? []
            } catch { if !Task.isCancelled { api.error = error.localizedDescription } }
        }
    }
}

struct CodexConsole: View {
    let directory: String
    @EnvironmentObject private var api: CodexGateway
    @State private var command = ""
    @State private var output = ""
    var body: some View {
        Form {
            Section(directory) {
                TextField("Команда", text: $command).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Выполнить") {
                    let line = command
                    api.run {
                        let result = try await api.call("command/exec", ["command": ["/bin/sh", "-c", line], "cwd": directory])
                        output = (result["stdout"] as? String ?? "") + (result["stderr"] as? String ?? "")
                        output += "\nКод выхода " + String(result["exitCode"] as? Int ?? -1)
                    }
                }.disabled(api.busy || command.isEmpty)
            }
            if api.busy { ProgressView() }
            Text(output).font(.body.monospaced()).textSelection(.enabled)
        }.scrollContentBackground(.hidden).background(AppBackdrop())
        .navigationTitle("Терминал")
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
