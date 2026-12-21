import SwiftUI

struct CodexTabs: View {
    @EnvironmentObject private var api: CodexGateway
    let disconnect: () -> Void
    @State private var threads: [CodexJSON] = []
    @State private var plugins = false
    @State private var search = ""

    var body: some View {
        TabView {
            NavigationStack {
                List {
                    NavigationLink { CodexConversation(id: "") } label: {
                        Label("Новый чат", systemImage: "square.and.pencil")
                    }
                    ForEach(threads.indices, id: \.self) { i in
                        let thread = threads[i]
                        let title = thread["name"] as? String ?? thread["preview"] as? String ?? ""
                        if let id = thread["id"] as? String,
                           search.isEmpty || title.localizedCaseInsensitiveContains(search) {
                            NavigationLink { CodexConversation(id: id) } label: {
                                Text(title.isEmpty ? "Без названия" : title).lineLimit(2)
                            }
                        }
                    }
                }
                .navigationTitle("Codex")
                .searchable(text: $search)
                .task { await refresh() }
                .refreshable { await refresh() }
            }.tabItem { Label("Чаты", systemImage: "bubble.left.and.bubble.right") }

            NavigationStack { CodexFiles(path: api.cwd) }
                .tabItem { Label("Файлы", systemImage: "folder") }
            NavigationStack { CodexConsole() }
                .tabItem { Label("Терминал", systemImage: "terminal") }
            NavigationStack {
                VStack(spacing: 0) {
                    Picker("Настройки", selection: $plugins) {
                        Text("Основные").tag(false)
                        Text("Плагины").tag(true)
                    }.pickerStyle(.segmented).padding(.horizontal)
                    if plugins { CodexPlugins() } else { settings }
                }.navigationTitle("Настройки")
            }.tabItem { Label("Настройки", systemImage: "gearshape") }
        }
    }

    private var settings: some View {
        Form {
            CodexModelControls()
            NavigationLink("Оформление") { AccentColorView() }
            Button("Отключиться") { disconnect() }
            Button("Выйти из ChatGPT на сервере", role: .destructive) {
                api.run {
                    _ = try await api.call("account/logout")
                    disconnect()
                }
            }.disabled(api.busy)
        }
    }

    private func refresh() async {
        do {
            let result = try await api.call("thread/list", ["limit": 100])
            threads = result["data"] as? [CodexJSON] ?? []
        } catch { if !Task.isCancelled { api.error = error.localizedDescription } }
    }
}

private struct CodexModelControls: View {
    @EnvironmentObject private var api: CodexGateway
    var body: some View {
        Picker("Модель", selection: Binding(get: { api.model }, set: { api.select($0) })) {
            ForEach(api.models.compactMap { $0["model"] as? String }, id: \.self) { Text($0).tag($0) }
        }
        if !api.levels.isEmpty {
            Picker("Уровень рассуждения", selection: $api.effort) {
                ForEach(api.levels, id: \.self) { Text($0).tag($0) }
            }
        }
    }
}

private struct CodexConversation: View {
    @EnvironmentObject private var api: CodexGateway
    @State var id: String
    @State private var draft = ""
    @State private var messages: [String] = []
    @State private var active = ""
    @State private var resumed = false

    var body: some View {
        VStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(messages.indices, id: \.self) { i in
                            Text(messages[i]).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).id(i)
                        }
                        if !active.isEmpty { ProgressView() }
                    }.padding()
                }
                .onChange(of: messages) { _ in
                    if let last = messages.indices.last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
            HStack {
                TextField("Сообщение Codex", text: $draft, axis: .vertical).lineLimit(1...6)
                if active.isEmpty {
                    Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                        .disabled(api.busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button("Стоп") {
                        api.run { _ = try await api.call("turn/interrupt", ["threadId": id, "turnId": active]) }
                    }
                }
            }.padding().background(.thinMaterial)
        }
        .navigationTitle("Codex").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Menu(api.model) { CodexModelControls() } } }
        .task {
            guard !id.isEmpty else { return }
            do { try await read() }
            catch { if !Task.isCancelled { api.error = error.localizedDescription } }
        }
        .task(id: active) {
            guard !active.isEmpty else { return }
            do {
                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    try await read()
                }
            } catch { if !Task.isCancelled { api.error = error.localizedDescription } }
        }
    }

    private func send() {
        let text = draft
        api.run {
            if !resumed {
                let response = try await api.call(id.isEmpty ? "thread/start" : "thread/resume",
                                                  id.isEmpty ? ["model": api.model] : ["threadId": id])
                guard let thread = response["thread"] as? CodexJSON, let key = thread["id"] as? String
                else { throw GatewayError("Не удалось открыть чат") }
                id = key
                resumed = true
            }
            var params: CodexJSON = ["threadId": id, "model": api.model,
                                      "input": [["type": "text", "text": text, "text_elements": [String]()] as CodexJSON]]
            if !api.effort.isEmpty { params["effort"] = api.effort }
            let result = try await api.call("turn/start", params)
            guard let turn = result["turn"] as? CodexJSON, let key = turn["id"] as? String
            else { throw GatewayError("Нет идентификатора ответа") }
            active = key
            messages.append("Вы\n" + text)
            if draft == text { draft = "" }
        }
    }

    private func read() async throws {
        let result = try await api.call("thread/read", ["threadId": id, "includeTurns": true])
        guard let thread = result["thread"] as? CodexJSON, let turns = thread["turns"] as? [CodexJSON]
        else { throw GatewayError("История недоступна") }
        var history: [String] = []
        for turn in turns {
            for item in turn["items"] as? [CodexJSON] ?? [] {
                switch item["type"] as? String {
                case "userMessage":
                    let content = item["content"] as? [CodexJSON] ?? []
                    history.append("Вы\n" + content.compactMap { $0["text"] as? String }.joined(separator: "\n"))
                case "agentMessage": history.append("Codex\n" + (item["text"] as? String ?? ""))
                case "commandExecution": history.append("$ " + (item["command"] as? String ?? ""))
                default: break
                }
            }
            if let failure = turn["error"] as? CodexJSON, let message = failure["message"] as? String {
                history.append(message)
            }
        }
        if !active.isEmpty && turns.last?["id"] as? String != active { return }
        messages = history
        active = turns.last?["status"] as? String == "inProgress" ? (turns.last?["id"] as? String ?? "") : ""
    }
}
