import SwiftUI
import UniformTypeIdentifiers
import PhotosUI

private struct DeskEntry: Codable, Identifiable {
    let id: String
    var title: String
    var folder: String
    var body: String = ""
}

private struct DeskLibrary: Codable {
    var entries: [DeskEntry] = []
    var projects: [String] = []
    var pins: [String] = []
}

struct CodexDesk: View {
    let cloud: Bool
    let disconnect: () -> Void
    @EnvironmentObject private var api: CodexGateway
    @ObservedObject private var theme = ThemeStore.shared
    @StateObject private var voice = CodexDictation()
    @State private var library = DeskLibrary()
    @State private var folders: [String] = []
    @State private var recent: [DeskEntry] = []
    @State private var folder = ""
    @State private var showingMenu = false
    @State private var search = ""
    @State private var pinnedOnly = false
    @State private var onlyFolder = false
    @State private var ascending = false
    @State private var creating = false
    @State private var name = ""
    @State private var showWeb = false
    @State private var handoff = false
    @State private var transferPending = false
    @State private var choosePhoto = false
    @State private var unsent: [String:String] = [:]
    @Environment(\.scenePhase) private var phase
    @State private var showFile = false
    @State private var photo: PhotosPickerItem?
    @State private var image: Data?
    @State private var fileText = ""
    @State private var filename = ""
    @State private var readOnly = false
    @State private var id = ""
    @State private var draft = ""
    @State private var active = ""
    @State private var resumed = false
    @State private var messages: [String] = []
    @State private var loading = false
    @State private var selection = UUID()
    @State private var initial = true
    @State private var retry = false
    @State private var poll = UUID()
    @FocusState private var focus: Bool

    private var home: String { cloud ? "" : api.cwd }
    private var projects: [String] { cloud ? library.projects : folders }
    private var entries: [DeskEntry] { cloud ? library.entries : recent }
    private var currentFolder: String { folder.isEmpty ? home : folder }
    private var folderTitle: String {
        currentFolder == home ? "Среда по умолчанию" : (currentFolder as NSString).lastPathComponent
    }
    private var filtered: [DeskEntry] {
        let result = entries.filter {
            (!onlyFolder || $0.folder == currentFolder) && (!pinnedOnly || library.pins.contains($0.id))
            && (search.isEmpty || ($0.title + " " + $0.body).localizedCaseInsensitiveContains(search))
        }
        let sorted = ascending ? Array(result.reversed()) : result
        return sorted.filter { library.pins.contains($0.id) } + sorted.filter { !library.pins.contains($0.id) }
    }
    private var storage: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(cloud ? "codex-local-drafts.json" : "codex-thread-pins.json")
    }
    private func persist() {
        do {
            try FileManager.default.createDirectory(at: storage.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(library).write(to: storage, options: [.atomic, .completeFileProtection])
        } catch { api.error = error.localizedDescription }
    }

    var body: some View {
        ZStack(alignment: .leading) {
            AppBackdrop()
            VStack(spacing: 0) {
                header
                transcript
                composer
            }
            .allowsHitTesting(!showingMenu)
            .accessibilityHidden(showingMenu)
            if showingMenu {
                Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { menu(false) }
                sidebar.frame(maxWidth: 345).transition(.move(edge: .leading))
                    .padding(.trailing, 30)
                    .simultaneousGesture(DragGesture(minimumDistance: 35).onEnded { value in
                        if value.translation.width < -65 { menu(false) }
                    })
            }
        }
        .sheet(isPresented: $showWeb) { CloudBrowser().ignoresSafeArea() }
        .sheet(isPresented: $handoff, onDismiss: {
            if transferPending { transferPending = false; showWeb = true }
        }) { transfer }
        .photosPicker(isPresented: $choosePhoto, selection: $photo, matching: .images)
        .onChange(of: phase) { next in
            if next == .active && !cloud { Task { await api.loadLimits() } }
            if next == .background { voice.stop(); saveDraft() }
        }
        .fileImporter(isPresented: $showFile, allowedContentTypes: [.text, .json, .sourceCode]) { importText($0) }
        .onChange(of: photo) { item in
            if let item { Task { await importPhoto(item) } }
        }
        .onChange(of: voice.problem) { if let issue = $0 { api.error = issue } }
        .onDisappear { voice.stop() }
        .task {
            if initial {
                if let data = try? Data(contentsOf: storage) {
                    do { library = try JSONDecoder().decode(DeskLibrary.self, from: data) }
                    catch { api.error = error.localizedDescription }
                }
                initial = false
            }
            await refresh()
            if !cloud { await api.loadLimits() }
        }
        .task(id: selection) {
            guard !cloud, !id.isEmpty, !resumed else { return }
            await reload()
        }
        .onChange(of: active) { _ in poll = UUID() }
        .task(id: poll) {
            guard !active.isEmpty else { return }
            while !Task.isCancelled && !active.isEmpty {
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
                await reload()
                if retry { return }
            }
        }
    }

    private func menu(_ open: Bool) {
        focus = false
        voice.stop()
        withAnimation(.easeOut(duration: 0.22)) { showingMenu = open }
        if open { Task { await refresh() } }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { menu(true) } label: {
                Image(systemName: "sidebar.left").frame(width: 42, height: 42)
                    .background(ChromeCircleBackground(diameter: 42))
            }.accessibilityLabel("Меню")
            VStack(alignment: .leading, spacing: 2) {
                Text("Codex").font(.title2.bold())
                Text(cloud ? "Облако OpenAI · Черновики" : api.model)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            CodexQuotaButton(cloud: cloud)
            if cloud {
                Button { showWeb = true } label: {
                    Label("Задачи", systemImage: "cloud").font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12).frame(height: 38).background(GlassPillBackground())
                }
            }
            Button { open(nil, at: currentFolder) } label: {
                Image(systemName: "square.and.pencil").frame(width: 42, height: 42)
                    .background(ChromeCircleBackground(diameter: 42))
            }.disabled(api.busy).accessibilityLabel("Новый чат")
        }.buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 9)
    }

    private var sidebar: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack {
                    Text("Codex").font(.title.bold())
                    Spacer()
                    Button { menu(false) } label: { Image(systemName: "sidebar.left").frame(width: 40, height: 40) }
                }
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField("Поиск", text: $search)
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") } }
                }.padding(12).background(GlassRoundedBackground(cornerRadius: 15))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        shortcuts
                        projectRows
                        historyRows
                    }.padding(.vertical, 8).disabled(api.busy)
                }.refreshable { await refresh() }
                Divider()
                HStack {
                    Image(systemName: cloud ? "icloud" : "person.crop.circle").font(.title2).foregroundStyle(AppTheme.accent)
                    VStack(alignment: .leading) {
                        Text(cloud ? "OpenAI" : (api.email.isEmpty ? "Свой сервер" : api.email)).font(.subheadline.bold()).lineLimit(1)
                        Text(cloud ? "Локальные черновики" : api.plan.capitalized).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { saveDraft(); disconnect() } label: { Image(systemName: "rectangle.portrait.and.arrow.right").frame(width: 40, height: 40) }
                        .accessibilityLabel("К выбору сервиса").disabled(api.busy)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 10).background(AppBackdrop())
            .navigationBarHidden(true)
            .alert("Новый проект", isPresented: $creating) {
                TextField("Название", text: $name)
                Button("Создать") { createProject() }
                Button("Отмена", role: .cancel) { name = "" }
            } message: { Text(cloud ? "Папка черновиков на этом iPhone" : "Папка в рабочей среде сервера") }
        }
    }

    @ViewBuilder
    private var shortcuts: some View {
        Button { open(nil, at: home) } label: {
            Label(cloud ? "Новый черновик" : "Новый чат", systemImage: "square.and.pencil")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13).background(AppTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
        }
        Button { creating = true } label: {
            Label(cloud ? "Пространство на iPhone" : "Новая папка проекта", systemImage: "folder.badge.plus")
        }.disabled(!cloud && !api.projectsEnabled)
        NavigationLink {
            BuildCenter(host: cloud ? .cloud : .codex(api), initialDirectory: currentFolder)
                .navigationBarHidden(false)
        } label: { Label("Сборка приложений", systemImage: "hammer") }
        NavigationLink {
            List {
                NavigationLink {
                    CodexIntegrations(cloud: cloud, directory: currentFolder)
                } label: { Label("Интеграции", systemImage: "square.grid.2x2") }
                NavigationLink("Оформление") { AccentColorView() }
                if cloud {
                    Button("Открыть Codex Cloud") { showWeb = true }
                    Text("Проекты и черновики на этом iPhone хранятся отдельно от истории ChatGPT.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    CodexModelControls()
                    LabeledContent("Рабочая папка", value: currentFolder)
                    if !api.projectsEnabled {
                        Text("Для выбора папок перезапустите обновлённый установщик на сервере.")
                    }
                }
            }.scrollContentBackground(.hidden).background(AppBackdrop())
                .navigationTitle("Настройки").navigationBarHidden(false)
        } label: { Label("Настройки", systemImage: "gearshape") }
    }

    @ViewBuilder
    private var projectRows: some View {
        HStack {
            Text("Проекты").font(.headline)
            Spacer()
            Button { creating = true } label: { Image(systemName: "plus") }
                .disabled(!cloud && !api.projectsEnabled)
        }.padding(.top, 10)
        if projects.isEmpty {
            Text(cloud ? "Пока нет локальных проектов" : (api.projectsEnabled ? "Нет папок в рабочей среде" : "Обновите сервер для работы с проектами"))
                .font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(projects, id: \.self) { path in
            Button {
                open(nil, at: path)
            } label: {
                Label((path as NSString).lastPathComponent, systemImage: path == currentFolder ? "folder.fill" : "folder")
            }
        }
    }

    @ViewBuilder
    private var historyRows: some View {
        HStack {
            Text(cloud ? "Черновики на iPhone" : "Недавние").font(.headline)
            Spacer()
            Menu {
                Toggle("Закреплённые", isOn: $pinnedOnly)
                Toggle("Текущий проект", isOn: $onlyFolder)
                Toggle("Сначала старые", isOn: $ascending)
            } label: { Image(systemName: "slider.horizontal.3") }
        }.padding(.top, 10)
        if filtered.isEmpty { Text("Нет записей").foregroundStyle(.secondary) }
        ForEach(filtered) { entry in
            HStack {
                Button { open(entry, at: entry.folder) } label: {
                    Text(entry.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                if library.pins.contains(entry.id) { Image(systemName: "pin.fill").font(.caption).foregroundStyle(AppTheme.accent) }
                Menu {
                    Button(library.pins.contains(entry.id) ? "Открепить" : "Закрепить") {
                        if library.pins.contains(entry.id) { library.pins.removeAll { $0 == entry.id } }
                        else { library.pins.append(entry.id) }
                        persist()
                    }
                    Button("Скопировать") { UIPasteboard.general.string = cloud ? entry.body : entry.title }
                    if cloud {
                        Button("Удалить черновик", role: .destructive) {
                            library.entries.removeAll { $0.id == entry.id }
                            library.pins.removeAll { $0 == entry.id }
                            if id == entry.id { id = ""; draft = ""; clearAttachment() }
                            persist()
                        }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 34, height: 30) }
            }
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    else if retry {
                        Button("Загрузить ещё раз") { Task { await reload(); poll = UUID() } }
                    } else if messages.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: cloud ? "cloud" : "terminal")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(AppTheme.actionGradient)
                                .frame(width: 72, height: 72).background(JuiceCardBackground(cornerRadius: 24))
                            Text("Что будем создавать?").font(.system(.title2, design: .rounded).bold())
                            Text(cloud ? "Подготовьте запрос здесь. Отправка и ответы доступны в ChatGPT." : "Задайте вопрос или приложите файл проекта.")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }.padding(.top, 68).padding(.horizontal, 22).frame(maxWidth: .infinity)
                    }
                    ForEach(messages.indices, id: \.self) { index in
                        let item = messages[index]
                        if item.hasPrefix("Вы\n") {
                            Text(String(item.dropFirst(3))).foregroundStyle(.white)
                                .padding(.horizontal, 16).padding(.vertical, 12)
                                .background(AppTheme.userBubbleGradient, in: JuiceBubbleShape())
                                .padding(.leading, 34).frame(maxWidth: .infinity, alignment: .trailing)
                        } else if item.hasPrefix("$ ") {
                            Text(item).font(.footnote.monospaced()).padding(12)
                                .background(JuiceCardBackground(cornerRadius: 14))
                        } else {
                            MarkdownText(text: item.hasPrefix("Codex\n") ? String(item.dropFirst(6)) : item)
                                .padding(.vertical, 6)
                        }
                    }
                    if !active.isEmpty {
                        HStack { ThinkingGlyph(size: 18); Text("Работаю…").font(.footnote) }
                    }
                    Color.clear.frame(height: 1).id("end")
                }.padding(16).textSelection(.enabled)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { _ in proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Menu {
                    Button("Среда по умолчанию") { folder = home }
                    ForEach(projects, id: \.self) { path in
                        Button((path as NSString).lastPathComponent) { folder = path }
                    }
                } label: {
                    Label(folderTitle, systemImage: cloud ? "folder" : "server.rack")
                        .lineLimit(1).font(.footnote.weight(.medium))
                }.disabled(!cloud && !id.isEmpty)
                Spacer()
                if cloud {
                    Button("Сохранить") { saveDraft() }.font(.footnote.bold()).disabled(prepared.isEmpty)
                } else {
                    Menu { CodexModelControls() } label: {
                        Label(api.effort.isEmpty ? "Модель" : api.effort, systemImage: "brain")
                            .font(.footnote.weight(.semibold))
                    }
                }
            }
            if !filename.isEmpty {
                HStack {
                    Label(filename, systemImage: image == nil ? "doc.text" : "photo").lineLimit(1)
                    Spacer()
                    Button { clearAttachment() } label: { Image(systemName: "xmark.circle.fill") }
                }.font(.footnote)
            }
            TextField("Поручите что угодно", text: $draft, axis: .vertical)
                .lineLimit(2...6).focused($focus).disabled(voice.recording)
            HStack(spacing: 16) {
                Menu {
                    Button { showFile = true } label: { Label("Текстовый файл", systemImage: "doc") }
                    if !cloud {
                        Button { choosePhoto = true } label: { Label("Фото", systemImage: "photo") }
                    }
                } label: { Image(systemName: "plus").frame(width: 35, height: 40) }
                if !cloud {
                    Menu {
                        Button("Только чтение") { readOnly = true }
                        Button("Изменения в проекте") { readOnly = false }
                    } label: {
                        Image(systemName: readOnly ? "hand.raised.fill" : "pencil.and.outline")
                            .frame(width: 32, height: 40)
                    }.accessibilityLabel(readOnly ? "Только чтение" : "Изменения в проекте")
                }
                Spacer()
                Button {
                    if voice.recording { voice.stop() }
                    else {
                        focus = false
                        let prefix = draft.isEmpty ? "" : draft + " "
                        voice.start { draft = prefix + $0 }
                    }
                } label: {
                    Image(systemName: voice.recording ? "waveform.circle.fill" : "mic")
                        .foregroundStyle(voice.recording ? Color.red : Color.primary).frame(width: 34, height: 42)
                }.accessibilityLabel("Диктовка")
                Button {
                    voice.stop()
                    if cloud { handoff = true }
                    else if active.isEmpty { send() }
                    else { api.run { _ = try await api.call("turn/interrupt", ["threadId": id, "turnId": active]) } }
                } label: {
                    Image(systemName: cloud ? "square.and.arrow.up" : (active.isEmpty ? "arrow.up" : "stop.fill"))
                        .font(.headline).foregroundStyle(.white).frame(width: 44, height: 44)
                        .background(AppTheme.actionGradient, in: Circle())
                        .opacity(canSend ? 1 : 0.35)
                }.disabled(!canSend).accessibilityLabel(cloud ? "Передать в ChatGPT" : (active.isEmpty ? "Отправить" : "Остановить"))
            }.font(.title3)
        }
        .padding(16).background(GlassRoundedBackground(cornerRadius: 26))
        .padding(.horizontal, 12).padding(.bottom, 10)
    }

    private var prepared: String {
        [draft.trimmingCharacters(in: .whitespacesAndNewlines), fileText].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    private var canSend: Bool {
        !api.busy && !loading && (!active.isEmpty || (!retry && (!prepared.isEmpty || image != nil)))
    }

    private var transfer: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Передать в Codex Cloud").font(.title2.bold())
            Text("Скопируйте запрос, вставьте его в ChatGPT и выберите облачную среду. Ответ останется в ChatGPT.")
            ScrollView { Text(prepared).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            Button("Скопировать и открыть ChatGPT") {
                UIPasteboard.general.setItems([["public.utf8-plain-text": prepared]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                transferPending = true
                handoff = false
            }.buttonStyle(.borderedProminent)
        }.padding(22).presentationDetents([.medium, .large])
    }

    private func clearAttachment() {
        image = nil
        photo = nil
        filename = ""
        fileText = ""
    }

    private func importText(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: 48001), data.count <= 48000,
                  let text = String(data: data, encoding: .utf8) else {
                throw GatewayError("Выберите файл UTF-8 до 48 КБ")
            }
            clearAttachment()
            filename = url.lastPathComponent
            fileText = "Файл \(filename)\n" + text
        } catch { api.error = error.localizedDescription }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let original = UIImage(data: data), let thumbnail = await original.byPreparingThumbnail(ofSize: CGSize(width: 900, height: 900)),
                  let jpg = thumbnail.jpegData(compressionQuality: 0.62), jpg.count <= 155000 else {
                throw GatewayError("Выберите изображение меньшего размера")
            }
            guard photo == item else { return }
            fileText = ""
            filename = "Фото.jpg"
            image = jpg
        } catch { api.error = error.localizedDescription }
    }

    private func saveDraft() {
        guard cloud && !prepared.isEmpty else { return }
        if id.isEmpty { id = UUID().uuidString }
        library.entries.removeAll { $0.id == id }
        library.entries.insert(DeskEntry(id: id, title: String(prepared.prefix(70)), folder: currentFolder, body: prepared), at: 0)
        persist()
        AppHaptics.light()
    }

    private func open(_ entry: DeskEntry?, at path: String) {
        voice.stop()
        if cloud && !prepared.isEmpty && entry?.id != id { saveDraft() }
        if let entry, entry.id == id && cloud { menu(false); return }
        if !cloud {
            unsent[id.isEmpty ? "new." + currentFolder : id] = draft
        }
        folder = path
        id = entry?.id ?? ""
        selection = UUID()
        draft = cloud ? (entry?.body ?? "") : (unsent[id.isEmpty ? "new." + currentFolder : id] ?? "")
        clearAttachment()
        messages = []
        active = ""
        resumed = false
        retry = false
        loading = !cloud && entry != nil
        menu(false)
    }

    private func createProject() {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        name = ""
        guard !value.isEmpty, !value.contains("/"), !projects.contains(value) else { return }
        if cloud {
            library.projects.append(value)
            persist()
            open(nil, at: value)
        } else {
            api.run {
                let result = try await api.call("project/create", ["name":value])
                if let path = result["path"] as? String {
                    folders.append(path)
                    open(nil, at: path)
                }
            }
        }
    }

    private func refresh() async {
        guard !cloud else { return }
        do {
            let result = try await api.call("thread/list", ["limit": 100])
            recent = (result["data"] as? [CodexJSON] ?? []).compactMap { item -> DeskEntry? in
                guard let key = item["id"] as? String else { return nil }
                let title = item["name"] as? String ?? item["preview"] as? String ?? ""
                let path = item["cwd"] as? String ?? home
                return DeskEntry(id: key, title: title.isEmpty ? "Без названия" : title, folder: path)
            }
            if api.projectsEnabled {
                let result = try await api.call("fs/readDirectory", ["path":home])
                folders = (result["entries"] as? [CodexJSON] ?? []).compactMap { node -> String? in
                    guard node["isDirectory"] as? Bool == true, let name = node["fileName"] as? String,
                          !name.hasPrefix(".") else { return nil }
                    return (home as NSString).appendingPathComponent(name)
                }.sorted()
            }
        } catch { if !Task.isCancelled { api.error = error.localizedDescription } }
    }

    private func reload() async {
        let key = id
        do {
            try await read()
            if key == id { retry = false }
        } catch {
            if !Task.isCancelled && key == id {
                retry = true
                api.error = error.localizedDescription
            }
        }
        if key == id { loading = false }
    }

    private func send() {
        let text = prepared
        let original = draft
        let wasNew = id.isEmpty
        let jpg = image
        let directory = currentFolder
        let policy = readOnly ? "readOnly" : "workspaceWrite"
        let model = api.model
        let effort = api.effort
        focus = false
        api.run {
            if !resumed {
                var options: CodexJSON = ["cwd":directory, "model":model]
                if !id.isEmpty { options["threadId"] = id }
                let response = try await api.call(id.isEmpty ? "thread/start" : "thread/resume", options)
                guard let thread = response["thread"] as? CodexJSON, let key = thread["id"] as? String
                else { throw GatewayError("Не удалось открыть чат") }
                resumed = true
                id = key
            }
            var input: [CodexJSON] = []
            if !text.isEmpty { input.append(["type":"text","text":text,"text_elements":[String]()]) }
            if let jpg { input.append(["type":"image","url":"data:image/jpeg;base64," + jpg.base64EncodedString()]) }
            var params: CodexJSON = ["threadId":id,"model":model,"input":input,
                                      "cwd":directory,"sandboxPolicy":["type":policy]]
            if !effort.isEmpty { params["effort"] = effort }
            guard try JSONSerialization.data(withJSONObject: params).count < 255000 else {
                throw GatewayError("Сократите сообщение или уменьшите вложение")
            }
            let result = try await api.call("turn/start", params)
            guard let turn = result["turn"] as? CodexJSON, let key = turn["id"] as? String
            else { throw GatewayError("Нет идентификатора ответа") }
            active = key
            messages.append("Вы\n" + text + (jpg == nil ? "" : "\n📷 Фото"))
            if wasNew { unsent.removeValue(forKey: "new." + directory) }
            if draft == original { draft = "" }
            clearAttachment()
        }
    }

    private func read() async throws {
        let expected = id
        let result = try await api.call("thread/read", ["threadId": id, "includeTurns": true])
        try Task.checkCancellation()
        guard expected == id else { return }
        guard let thread = result["thread"] as? CodexJSON, let turns = thread["turns"] as? [CodexJSON]
        else { throw GatewayError("История недоступна") }
        var history: [String] = []
        for turn in turns {
            for item in turn["items"] as? [CodexJSON] ?? [] {
                switch item["type"] as? String {
                case "userMessage":
                    let content = item["content"] as? [CodexJSON] ?? []
                    history.append("Вы\n" + content.compactMap { ($0["text"] as? String) ?? ($0["type"] as? String == "image" ? "📷 Фото" : nil) }.joined(separator: "\n"))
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
        let wasRunning = !active.isEmpty
        active = turns.last?["status"] as? String == "inProgress" ? (turns.last?["id"] as? String ?? "") : ""
        if wasRunning && active.isEmpty { Task { await api.loadLimits(force: true) } }
    }
}
