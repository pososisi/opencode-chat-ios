import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import CryptoKit

private struct DeskEntry: Codable, Identifiable {
    let id: String
    var title: String
    var folder: String
    var body: String = ""
    var updated: Date? = nil
    var created: Date? = nil
    var provider: String? = nil
}

private struct DeskLibrary: Codable {
    var entries: [DeskEntry] = []
    var projects: [String] = []
    var pins: [String] = []
    /// Optional for decoding libraries written before contextual titles.
    var contextualTitles: [String: String]? = nil
}

private struct DeskMessage: Identifiable, Equatable {
    enum Kind: Equatable { case user, assistant, tool, command, error, browser }
    let id: String
    let kind: Kind
    let text: String
    var model: String? = nil
    var complete = true
    var toolSymbol: String? = nil
    var toolStatus: ChatIntegrationStatus? = nil
    var browser: SteelBrowserSession? = nil
}

struct CodexDesk: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ipaJob = ""
    @State private var ipaPath = ""
    @EnvironmentObject private var api: CodexGateway
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var engines = EngineRegistry.shared
    @StateObject private var voice = CodexVoiceController()
    @EnvironmentObject private var store: AppStore
    @State private var showVoiceMode = false
    @State private var speakNextReply = false
    @State private var library = DeskLibrary()
    @State private var folders: [String] = []
    @State private var recent: [DeskEntry] = []
    @Binding var folder: String
    @State private var showingThread = false
    @State private var returnRefreshTask: Task<Void, Never>?
    @State private var projectIntegration: ProjectIntegrationDestination?
    @State private var showModels = false
    @State private var projectsExpanded = false
    @State private var pendingProjectCreation = false
    @State private var draftFolder = ""
    @State private var listLoading = false
    @State private var chatPrint = WorkspaceChatPrintState()
    @State private var listRefreshID = UUID()
    @State private var pinnedOnly = false
    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey("openedchat.chat.sort") ?? "openedchat.chat.sort") private var chatSort: WorkspaceChatSort = .activity
    @State private var creating = false
    @State private var name = ""
    @State private var choosePhoto = false
    @State private var unsent: [String:String] = [:]
    @Environment(\.scenePhase) private var phase
    @State private var showFile = false
    @State private var photo: PhotosPickerItem?
    @State private var image: Data?
    @State private var fileText = ""
    @State private var filename = ""
    @State private var readOnly = false
    @State private var confirmNativeTurn = false
    @State private var id = ""
    @State private var threadTitle = ""
    @State private var draft = ""
    @State private var active = ""
    @State private var resumed = false
    @State private var messages: [DeskMessage] = []
    @State private var processHistory: [SessionProgress] = []
    @State private var showProcessHistory = false
    @State private var showProcess = false
    @State private var selectedProcessID: String?
    @State private var chatScroll = ChatScrollState()
    @State private var wordLedger = ChatWordLedger()
    @State private var wordBaseline: Set<String>?
    @State private var loading = false
    @State private var selection = UUID()
    @State private var initial = true
    @State private var retry = false
    @State private var poll = UUID()
    @FocusState private var focus: Bool

    private var home: String { api.cwd }
    private var projects: [String] { folders }
    private var entries: [DeskEntry] { recent }
    private var currentFolder: String { folder.isEmpty ? home : folder }
    private var selectedIntegrationProject: Project? {
        guard !currentFolder.isEmpty else { return nil }
        return Project(id: currentFolder, canonical: currentFolder, name: nil, time: nil, storageScope: api.profileScope)
    }
    private var folderTitle: String {
        currentFolder == home ? "Среда по умолчанию" : (currentFolder as NSString).lastPathComponent
    }
    private var filtered: [DeskEntry] {
        chatSort.ordered(entries.filter { $0.folder == currentFolder }, id: { $0.id }, title: { $0.title },
                         created: { $0.created }, updated: { $0.updated }, pinned: Set(library.pins), pinnedOnly: pinnedOnly)
    }
    private var canRevealChats: Bool { engines.wakeStatus == .idle && !filtered.isEmpty }
    private var printRows: [WorkspaceChatPrintItem] {
        filtered.prefix(8).map { entry in
            WorkspaceChatPrintItem(id: entry.id, title: entry.title,
                                   reference: "cod_" + String(entry.id.suffix(4)),
                                   updated: entry.created ?? entry.updated, pinned: library.pins.contains(entry.id))
        }
    }
    private var storage: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(api.profileScope.isEmpty ? "codex-thread-pins.json" : "codex-thread-pins-\(api.profileScope).json")
    }
    private func persist() {
        do {
            try FileManager.default.createDirectory(at: storage.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(library).write(to: storage, options: [.atomic, .completeFileProtection])
        } catch { api.error = error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            chatsList
            .background(AppBackdrop())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .tabBar)
            .task(id: canRevealChats) { await revealChats() }

            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button { open(nil, at: currentFolder) } label: {
                        Image(systemName: "plus.bubble")
                    }.disabled(api.busy).accessibilityLabel("Новый чат")
                    WorkspaceBrandHeader()
                }
                ToolbarItem(placement: .principal) {
                    WorkspaceEngineHeader(name: engines.activeProfile?.name ?? api.engineName)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { showModels = true } label: { Image(systemName: "cpu") }
                        .accessibilityLabel("Модели")
                    mainMenu
                }
            }
            .navigationDestination(isPresented: $showingThread) {
                transcript
                .background(AppBackdrop())
                .background(InteractivePopGesture().frame(width: 0, height: 0).allowsHitTesting(false))
                .safeAreaInset(edge: .top, spacing: 0) {
                    header.background(AppTheme.chatBackground.ignoresSafeArea(edges: .top))
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { composer }
                .navigationBarBackButtonHidden(true)
                .toolbar(.hidden, for: .navigationBar)
                .toolbar(.hidden, for: .tabBar)
                .sheet(isPresented: $showProcess) {
                    processSheet
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
            }
            .alert("Новый проект", isPresented: $creating) {
                TextField("Название", text: $name)
                Button("Создать") { createProject() }
                Button("Отмена", role: .cancel) { name = "" }
            } message: { Text("Папка будет создана на сервере") }
        }
        .modifier(WorkspaceChatPrintOverlay(state: chatPrint, rows: showingThread ? [] : printRows))
        .onChange(of: showingThread) { visible in
            returnRefreshTask?.cancel()
            returnRefreshTask = nil
            if !visible {
                focus = false
                voice.stop()
                returnRefreshTask = Task {
                    do { try await Task.sleep(nanoseconds: reduceMotion ? 0 : 350_000_000) }
                    catch { return }
                    guard !Task.isCancelled, !showingThread else { return }
                    await refresh()
                }
            }
        }
        .onChange(of: api.providerID) { _ in
            guard !api.multiProviderSupported else { return }
            listRefreshID = UUID()
            listLoading = false
            recent = []
            resetThread(at: currentFolder)
            showingThread = false
            Task { await refresh() }
        }
        .sheet(isPresented: $showModels) {
            NavigationStack {
                CodexModelsView().toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") { showModels = false }
                    }
                }
            }
        }
        .sheet(item: $projectIntegration) { destination in
            ProjectIntegrationSheet(destination: destination, syncOpenCodeInstructions: false)
                .environmentObject(store)
        }
        .fullScreenCover(isPresented: $showVoiceMode, onDismiss: { voice.stop(); speakNextReply = false }) {
            CodexVoicePanel(voice: voice, audio: voice.audio, waiting: api.busy || !active.isEmpty,
                model: api.model, provider: store.voiceProviderTitle,
                record: { voice.toggle(store: store) { text in
                    draft = text
                    speakNextReply = true
                    send()
                } }, close: { showVoiceMode = false })
        }
        .photosPicker(isPresented: $choosePhoto, selection: $photo, matching: .images)
        .onChange(of: phase) { next in
            if next == .active { Task { await api.loadLimits() } }
            if next == .background { voice.stop(); speakNextReply = false }
        }
        .fileImporter(isPresented: $showFile, allowedContentTypes: [.text, .json, .sourceCode]) { importText($0) }
        .onChange(of: photo) { item in
            if let item { Task { await importPhoto(item) } }
        }
        .onChange(of: voice.problem) { if let issue = $0 { api.error = issue } }
        .onDisappear {
            returnRefreshTask?.cancel()
            voice.stop()
        }
        .task {
            if initial {
                if let data = try? Data(contentsOf: storage) {
                    do { library = try JSONDecoder().decode(DeskLibrary.self, from: data) }
                    catch { api.error = error.localizedDescription }
                }
                initial = false
            }
            await refresh()
            await api.loadLimits()
        }
        .task(id: selection) {
            guard !id.isEmpty, !resumed else { return }
            let expected = id
            let server = api.serverAddress
            let opening = selection
            let archived = await ProcessHistory.loadQueued(backend: "codex", server: server, sessionID: store.storageKey(expected))
            guard !Task.isCancelled, selection == opening, id == expected,
                  api.serverAddress == server, !resumed else { return }
            processHistory = archived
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

    private var mainMenu: some View {
        Menu {
            WorkspaceChatSortMenu(sort: $chatSort, pinnedOnly: $pinnedOnly)
            Divider()
            ProjectIntegrationMenu(project: selectedIntegrationProject, bindRepo: { repo in
                guard let project = selectedIntegrationProject else { return }
                GitHubStore.shared.bind(project: project, repo: repo)
            }, present: { projectIntegration = $0 })
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
        }.accessibilityLabel("Ещё")
    }

    private var projectSelector: some View {
        ProjectPickerAnchor(expanded: $projectsExpanded, onDismiss: {
            guard pendingProjectCreation else { return }
            pendingProjectCreation = false
            DispatchQueue.main.async { creating = true }
        }) {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.actionInk)
                        .frame(width: 38, height: 38)
                        .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ПРОЕКТ").font(AppFont.micro(9)).tracking(0.4).foregroundStyle(.secondary)
                        Text(verbatim: projectName(currentFolder)).font(.body.weight(.semibold)).lineLimit(1)
                        Text(currentFolder).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(JuiceCardBackground(cornerRadius: 18))
                .contentShape(Rectangle())
        } content: {
            let paths = [home] + projects.filter { $0 != home }
            ProjectPickerPanel(canCreate: api.projectsEnabled, rowCount: paths.count, create: {
                    pendingProjectCreation = true
                    projectsExpanded = false
                }) {
                    ForEach(paths, id: \.self) { path in
                        Button {
                            folder = path
                            projectsExpanded = false
                        } label: {
                            ProjectPickerRow(name: projectName(path), path: path, selected: path == currentFolder)
                        }.buttonStyle(.plain)
                    }
                }
        }
    }

    private func projectName(_ path: String) -> String {
        path == home ? L10n.text("Среда по умолчанию") : (path as NSString).lastPathComponent
    }

    private var chatsList: some View {
        List {
            Section {
                VStack(spacing: 6) {
                    if engines.wakeStatus != .idle { EngineWakeBanner() }
                    else if listLoading && folders.isEmpty && recent.isEmpty { EngineWakeBanner(overrideStatus: .loading) }
                    else { projectSelector }
                }.padding(.vertical, 2)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            Section {
                if engines.wakeStatus != .idle {
                    EmptyView()
                } else if listLoading && filtered.isEmpty {
                    HStack { ProgressView(); Text("Загружаем чаты…").foregroundStyle(.secondary) }
                } else if pinnedOnly && filtered.isEmpty {
                    WorkspaceNoPinnedChats { pinnedOnly = false }
                } else if filtered.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.bubble.right").font(.largeTitle).foregroundStyle(.secondary)
                        Text("В этом проекте пока нет чатов").font(.headline)
                        Text("Напишите первое сообщение — чат создастся сам.").font(.footnote)
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button { open(nil, at: currentFolder) } label: {
                            Label("Новый чат", systemImage: "plus.bubble")
                        }.buttonStyle(.bordered).tint(AppTheme.accent)
                    }.frame(maxWidth: .infinity).padding(.vertical, 32).listRowBackground(Color.clear)
                } else {
                    ForEach(filtered) { entry in
                        Button { open(entry, at: entry.folder) } label: {
                            WorkspaceChatRow(title: entry.title, reference: "cod_" + String(entry.id.suffix(4)),
                                             updated: entry.created ?? entry.updated, pinned: library.pins.contains(entry.id))
                        }.buttonStyle(.plain)
                        .modifier(WorkspaceChatPrintRow(state: $chatPrint, first: entry.id == filtered.first?.id))
                        .contextMenu {
                            Button {
                                if library.pins.contains(entry.id) { library.pins.removeAll { $0 == entry.id } }
                                else { library.pins.append(entry.id) }
                                persist()
                            } label: {
                                Label(library.pins.contains(entry.id) ? CatalogLanguage.text("Открепить", "Unpin", "Відкріпити") : CatalogLanguage.text("Закрепить", "Pin", "Закріпити"),
                                      systemImage: library.pins.contains(entry.id) ? "pin.slash" : "pin")
                            }
                            Button("Скопировать название") { UIPasteboard.general.string = entry.title }
                        }
                    }
                }
            } header: {
                if engines.wakeStatus == .idle {
                    Text("ЧАТЫ").font(AppFont.micro(10)).tracking(0.6).foregroundStyle(.secondary)
                }
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .listRowSeparatorTint(AppTheme.glassStroke)
            .refreshable { await refresh() }
    }

    @MainActor
    private func revealChats() async {
        await WorkspaceChatPrintState.reveal(ready: canRevealChats, reduceMotion: reduceMotion, state: $chatPrint)
    }

    @ViewBuilder
    private var processSheet: some View {
        if showProcessHistory {
            ProcessHistoryMenu(history: processHistory) { key in
                selectedProcessID = key
                showProcessHistory = false
            }
        } else {
            ProcessSummaryView(progress: processHistory.first(where: { $0.id == selectedProcessID }),
                               onStop: processStopAction)
        }
    }

    private var processStopAction: (() -> Void)? {
        guard selectedProcessID == active, !active.isEmpty else { return nil }
        return {
            api.run { _ = try await api.call("turn/interrupt", ["threadId": id, "turnId": active]) }
        }
    }

    private var header: some View {
        ChatHeaderChrome(
            title: threadTitle.isEmpty ? L10n.text("Новый чат") : threadTitle,
            subtitle: [api.model, codexReasoningTitle(api.effort)].filter { !$0.isEmpty }.joined(separator: " · "),
            connected: api.reachable,
            fast: api.fast && api.supportsFast,
            onBack: { showingThread = false }
        ) {
            if api.supportsLimits { CodexQuotaButton() }
            CodexModelMenu(canChooseProvider: id.isEmpty)
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ChatScrollObserver(state: chatScroll)
                        .frame(width: 1, height: 1)
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if loading {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                        } else if retry {
                            Button("Загрузить ещё раз") { Task { await reload(); poll = UUID() } }
                        } else if messages.isEmpty && active.isEmpty {
                            ChatEmptyState(title: threadTitle.isEmpty ? L10n.text("Новый чат") : threadTitle, model: api.model,
                                           provider: api.providerName)
                        }

                        ForEach(messages) { item in
                            transcriptRow(item)
                                .environment(\.chatWordScope, wordScope(for: item))
                        }
                        if !active.isEmpty {
                            Button {
                                selectedProcessID = active
                                showProcessHistory = false
                                showProcess = true
                            } label: {
                                HStack(spacing: 7) {
                                    ThinkingGlyph(size: 15)
                                    Text(verbatim: L10n.text("Думаю…"))
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(AppTheme.working)
                                    Image(systemName: "chevron.right").font(.caption2)
                                }
                                .padding(.horizontal, 11).padding(.vertical, 7)
                                .background(Capsule().fill(AppTheme.cardBackground.opacity(0.9)))
                                .overlay(Capsule().strokeBorder(AppTheme.working.opacity(0.16), lineWidth: 1))
                            }.buttonStyle(.plain)
                        } else if let summary = processHistory.last, !summary.isRunning,
                                  !messages.contains(where: { $0.id == summary.assistantMessageID }) {
                            ProcessPill(progress: summary) {
                                selectedProcessID = summary.id
                                showProcessHistory = false
                                showProcess = true
                            }
                        }

                        if api.featherAvailable && !ipaJob.isEmpty && !ipaPath.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Label((ipaPath as NSString).lastPathComponent, systemImage: "shippingbox.fill")
                                    .font(.headline)
                                Button {
                                    let job = ipaJob
                                    let path = ipaPath
                                    api.run {
                                        let url = try await api.featherURL(job: job, path: path)
                                        guard job == ipaJob else { return }
                                        openURL(url) { accepted in
                                            if !accepted { api.error = L10n.text("Не удалось открыть Feather. Скачайте IPA в разделе сборок.") }
                                        }
                                    }
                                } label: { Label("Открыть в Feather", systemImage: "arrow.up.forward.app") }
                                .buttonStyle(.borderedProminent).disabled(api.busy)
                            }.padding(14).background(JuiceCardBackground(cornerRadius: 18))
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 18)
                    ChatBottomAnchor(state: chatScroll)
                        .frame(maxWidth: .infinity).frame(height: 1).id("end")
                }
            }
            .chatBottomAnchoring(chatScroll)
            .scrollDismissesKeyboard(.interactively)
            .scrollEdgeEffectHiddenIfAvailable()
            .environment(\.selectionStateAction) { selected in
                DispatchQueue.main.async {
                    chatScroll.isTextSelectionActive = selected
                }
            }
            .simultaneousGesture(TapGesture().onEnded { focus = false })
            .onChange(of: messages.count) { _ in followIfNeeded(proxy) }
            .onChange(of: active) { _ in followIfNeeded(proxy) }
            .onChange(of: focus) { _ in followIfNeeded(proxy) }
            .onChange(of: ipaPath) { _ in followIfNeeded(proxy) }
            .onAppear { followIfNeeded(proxy) }
            .overlay(alignment: .bottomTrailing) {
                ChatScrollToBottomButton(state: chatScroll) {
                    chatScroll.cancelInertia()
                    chatScroll.follow()
                    followIfNeeded(proxy, explicit: true)
                }
            }
        }
    }

    private func followIfNeeded(_ proxy: ScrollViewProxy, explicit: Bool = false) {
        chatScroll.requestBottom(animated: explicit && !reduceMotion, explicit: explicit) { animate in
            if animate {
                withAnimation(.easeInOut(duration: 0.28)) { proxy.scrollTo("end", anchor: .bottom) }
            } else {
                proxy.scrollTo("end", anchor: .bottom)
            }
        }
    }

    private func wordScope(for item: DeskMessage) -> ChatWordScope? {
        guard item.kind != .user, item.kind != .error, let wordBaseline,
              !wordBaseline.contains(item.id) else { return nil }
        return ChatWordScope(ledger: wordLedger, messageID: item.id)
    }

    @ViewBuilder
    private func transcriptRow(_ item: DeskMessage) -> some View {
        switch item.kind {
        case .user:
            MessageBubble(isUser: true, text: item.text)
        case .assistant:
            let visibleText = ChatContextTitle.stripping(from: item.text)
            let menu = item.complete ? OpenedMenuRequest.extract(visibleText) : (text: visibleText, requests: [])
            let memory = item.complete ? AgentMemoryRequest.extract(menu.text) : (text: menu.text, requests: [])
            let rawText = XtoolChatRequest.stripping(from: memory.text)
            let content = api.confirmedIntegrations ? ConfirmedToolRequest.stripping(rawText) : rawText
            VStack(alignment: .leading, spacing: 7) {
                if let summary = processHistory.last(where: { $0.assistantMessageID == item.id }), !summary.isRunning {
                    ProcessPill(progress: summary) {
                        selectedProcessID = summary.id
                        showProcessHistory = false
                        showProcess = true
                    }
                }
                if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    MessageBubble(isUser: false, modelLabel: item.model.map { api.engineName + " / " + $0 }, text: content)
                    if item.complete {
                        Button { voice.speak(content, store: store) } label: {
                            Label("Озвучить", systemImage: "speaker.wave.2").font(.caption)
                        }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
                    }
                }
                if item.complete, api.confirmedIntegrations, let request = ConfirmedToolRequest.parse(visibleText) {
                    ConfirmedIntegrationCard(request: request, folder: currentFolder, threadID: id, messageID: item.id) { result in
                        draft = L10n.text("Результат инструмента:") + "\n" + result
                        focus = true
                    }
                    .frame(maxWidth: 320, alignment: .leading)
                }
                ForEach(memory.requests) { request in
                    AgentMemoryCard(request: request, api: api, messageID: id + ":" + item.id) { receipt in
                        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !api.busy && active.isEmpty {
                            draft = receipt
                            send()
                        } else {
                            draft += (draft.isEmpty ? "" : "\n\n") + receipt
                            focus = true
                        }
                    }.frame(maxWidth: 320, alignment: .leading)
                }
                ForEach(menu.requests, id: \.self) { request in
                    OpenedMenuCard(request: request,
                                   project: Project(id: currentFolder, canonical: currentFolder, name: nil, time: nil, storageScope: api.profileScope),
                                   api: api, directory: currentFolder, sessionID: id) { catalog in
                        draft += (draft.isEmpty ? "" : "\n\n") + catalog
                        focus = true
                    }
                    .frame(maxWidth: 320, alignment: .leading)
                }
                if item.complete, let request = XtoolChatRequest.in(text: visibleText) {
                    XtoolChatCard(host: .codex(api), directory: currentFolder, request: request, messageID: id + ":" + item.id)
                        .environmentObject(store)
                        .frame(maxWidth: 320, alignment: .leading)
                }
            }
        case .browser:
            if let browser = item.browser {
                SteelBrowserCard(session: browser, api: api, threadID: id)
                    .frame(maxWidth: 320, alignment: .leading)
            }
        case .tool:
            ChatIntegrationHeader(title: item.text, symbol: item.toolSymbol ?? "sparkles",
                                  status: item.toolStatus ?? .checking)
                .padding(12)
                .background(JuiceCardBackground(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(AppTheme.accent.opacity(0.12), lineWidth: 1))
                .frame(maxWidth: 320, alignment: .leading)
        case .command:
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "terminal")
                ChatWordText(item.text, field: "command")
            }.font(.footnote.monospaced())
                .textSelection(.enabled).padding(12)
                .background(JuiceCardBackground(cornerRadius: 14))
        case .error:
            MessageBubble(isUser: false, isError: true, text: item.text)
        }
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if readOnly && !api.nativeAccessRequired {
                Label("Только чтение", systemImage: "hand.raised")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !filename.isEmpty {
                HStack(spacing: 8) {
                    Label(filename, systemImage: image == nil ? "doc.text" : "photo").lineLimit(1)
                    Button { clearAttachment() } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 32, height: 32)
                    }.accessibilityLabel(Text(verbatim: L10n.text("Удалить вложение")))
                }.font(.caption)
                .padding(.horizontal, 8).background(JuiceCardBackground(cornerRadius: 14))
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(alignment: .bottom, spacing: 9) {
                Menu {
                    if api.supportsImages { Button { choosePhoto = true } label: { Label("Фото", systemImage: "photo.on.rectangle") } }
                    Button { showFile = true } label: { Label("Файлы", systemImage: "folder") }
                    Divider()
                    Button {
                        focus = false
                        voice.toggle(store: store) { text in draft += (draft.isEmpty ? "" : " ") + text }
                    } label: { Label("Записать голосовое сообщение", systemImage: "mic") }
                    .disabled(voice.busy || api.busy || !active.isEmpty)
                    Button { voice.stop(); showVoiceMode = true } label: {
                        Label("Голосовой режим", systemImage: "waveform")
                    }
                    Divider()
                    if !api.nativeAccessRequired { Toggle(isOn: $readOnly) { Label("Только чтение", systemImage: "hand.raised") } }
                } label: { ChatComposerGlyph(symbol: "paperclip") }
                .buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel(Text(verbatim: L10n.text("Добавить вложение")))

                TextField(L10n.text(active.isEmpty ? "Сообщение…" : "Можно печатать…"), text: $draft, axis: .vertical)
                    .font(.body).textFieldStyle(.plain)
                    .lineLimit(1...6).focused($focus).disabled(voice.recording)
                    .padding(.vertical, 9).frame(minHeight: 40, alignment: .center)

                if voice.recording {
                    Button {
                        voice.toggle(store: store) { text in draft += (draft.isEmpty ? "" : " ") + text }
                    } label: {
                        ChatComposerGlyph(symbol: "waveform.circle.fill", tint: .red)
                    }.accessibilityLabel(Text(verbatim: L10n.text("Завершить запись")))
                }

                Button {
                    if !active.isEmpty {
                        voice.stop()
                        api.run { _ = try await api.call("turn/interrupt", ["threadId": id, "turnId": active]) }
                    } else if canSend {
                        voice.stop()
                        send()
                    } else if voiceShortcut {
                        voice.stop()
                        showVoiceMode = true
                    }
                } label: {
                    ZStack {
                        Circle().fill(canSend || voiceShortcut ? AnyShapeStyle(AppTheme.actionGradient) : AnyShapeStyle(AppTheme.controlFill))
                            .frame(width: 40, height: 40)
                            .shadow(color: (canSend || voiceShortcut) ? AppTheme.accent.opacity(0.42) : .clear, radius: 9, x: 0, y: 3)
                        if api.busy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: !active.isEmpty ? "stop.fill" : (voiceShortcut ? "waveform" : "arrow.up"))
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(canSend || voiceShortcut ? Color(red: 0.08, green: 0.04, blue: 0.01) : Color.primary.opacity(0.34))
                        }
                    }
                }.buttonStyle(.plain).disabled((!canSend && !voiceShortcut) || voice.recording)
                .accessibilityLabel(Text(verbatim: L10n.text(!active.isEmpty ? "Остановить ответ" : (voiceShortcut ? "Голосовой диалог" : "Отправить сообщение"))))
            }
            .padding(.horizontal, 7).padding(.vertical, 6)
            .background(GlassRoundedBackground(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(focus ? AppTheme.accent.opacity(0.45) : .clear, lineWidth: 1.1))
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
    }

    private var voiceShortcut: Bool {
        !api.busy && !loading && !retry && active.isEmpty && !voice.busy && prepared.isEmpty && image == nil
    }

    private var prepared: String {
        [draft.trimmingCharacters(in: .whitespacesAndNewlines), fileText].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    private var canSend: Bool {
        !api.busy && !loading && (!active.isEmpty || (!api.model.isEmpty && !retry && (!prepared.isEmpty || image != nil)))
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

    private func open(_ entry: DeskEntry?, at path: String) {
        resetThread(at: path, entry: entry)
        showingThread = true
    }

    private func resetThread(at path: String, entry: DeskEntry? = nil) {
        voice.stop()
        speakNextReply = false
        unsent[id.isEmpty ? "new." + (draftFolder.isEmpty ? currentFolder : draftFolder) : id] = draft
        folder = path
        draftFolder = path
        id = entry?.id ?? ""
        processHistory = []
        showProcess = false
        showProcessHistory = false
        selectedProcessID = nil
        threadTitle = entry?.title ?? ""
        api.activateThread(id, provider: entry?.provider)
        selection = UUID()
        draft = (unsent[id.isEmpty ? "new." + currentFolder : id] ?? "")
        clearAttachment()
        ipaJob = ""
        ipaPath = ""
        messages = []
        wordLedger = ChatWordLedger()
        wordBaseline = nil
        chatScroll.reset()
        active = ""
        resumed = false
        retry = false
        loading = entry != nil
    }

    private func createProject() {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        name = ""
        guard !value.isEmpty, !value.contains("/"), !projects.contains((home as NSString).appendingPathComponent(value)) else { return }
        api.run {
            let result = try await api.call("project/create", ["name":value])
            if let path = result["path"] as? String {
                folders.append(path)
                folder = path
                Task { await refresh() }
            }
        }
    }

    private func titleKey(_ threadID: String, provider: String? = nil) -> String {
        let scope = [api.serverAddress, api.engineID, provider ?? api.providerID, threadID].joined(separator: "\u{1f}")
        return SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func displayTitle(for key: String, serverName: String, preview: String, provider: String? = nil) -> String {
        if let title = library.contextualTitles?[titleKey(key, provider: provider)] {
            return title.isEmpty ? L10n.text("Новый чат") : title
        }
        return ChatContextTitle.isNativeTitle(serverName, preview: preview) ? serverName : L10n.text("Новый чат")
    }

    private func markNewTitle(_ key: String) {
        var titles = library.contextualTitles ?? [:]
        if titles[titleKey(key)] == nil {
            titles[titleKey(key)] = ""
            library.contextualTitles = titles
            persist()
        }
    }

    private func updateContextualTitle(for key: String, turns: [CodexJSON], thread: CodexJSON) {
        let index = titleKey(key)
        var titles = library.contextualTitles ?? [:]
        if let current = titles[index], !current.isEmpty {
            threadTitle = current
            return
        }
        guard let first = turns.first, first["status"] as? String == "completed",
              first["error"] == nil || first["error"] is NSNull,
              let items = first["items"] as? [CodexJSON],
              let user = items.first(where: { $0["type"] as? String == "userMessage" }),
              let parts = user["content"] as? [CodexJSON] else {
            threadTitle = L10n.text("Новый чат")
            return
        }
        let reply = items.compactMap { item -> String? in
            guard item["type"] as? String == "agentMessage" else { return nil }
            return item["text"] as? String
        }.joined(separator: "\n")
        guard !ChatContextTitle.stripping(from: reply).isEmpty else { return }
        let question = parts.compactMap { part in
            part["text"] as? String ?? (part["type"] as? String == "image" ? L10n.text("Фото") : nil)
        }.joined(separator: "\n")
        let answer = ConfirmedToolRequest.stripping(XtoolChatRequest.stripping(from: reply))
        let nativeName = thread["name"] as? String
        let nativePreview = thread["preview"] as? String
        guard let title = ChatContextTitle.make(question: question, answer: answer,
                                                completed: first["status"] as? String == "completed", nativeTitle: nativeName, nativePreview: nativePreview) else {
            threadTitle = L10n.text("Новый чат")
            return
        }
        titles[index] = title
        library.contextualTitles = titles
        threadTitle = title
        if let entryIndex = recent.firstIndex(where: { $0.id == key }) {
            recent[entryIndex].title = title
        }
        persist()
    }

    private func refresh() async {
        guard !listLoading else { return }
        let provider = api.providerID
        let request = UUID()
        listRefreshID = request
        listLoading = true
        defer { if listRefreshID == request { listLoading = false } }
        do {
            let result = try await api.call("thread/list", ["limit": 100])
            let newRecent = (result["data"] as? [CodexJSON] ?? []).compactMap { item -> DeskEntry? in
                guard let key = item["id"] as? String else { return nil }
                let serverName = item["name"] as? String ?? ""
                let preview = item["preview"] as? String ?? ""
                let path = item["cwd"] as? String ?? home
                let updated = (item["updatedAt"] as? NSNumber).map { timestamp -> Date in
                    let value = timestamp.doubleValue
                    return Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1000 : value)
                }
                let created = (item["createdAt"] as? NSNumber).map { timestamp -> Date in
                    let value = timestamp.doubleValue
                    return Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1000 : value)
                }
                return DeskEntry(id: key, title: displayTitle(for: key, serverName: serverName, preview: preview, provider: item["openedProvider"] as? String), folder: path, updated: updated, created: created, provider: item["openedProvider"] as? String)
            }
            guard !Task.isCancelled, (api.multiProviderSupported || provider == api.providerID), listRefreshID == request else { return }
            var nextFolders = folders
            if api.projectsEnabled, let entries = try? await api.workspaceDirectory(path: home) {
                nextFolders = entries.compactMap { node -> String? in
                    guard node["isDirectory"] as? Bool == true, let name = node["fileName"] as? String,
                          !name.hasPrefix(".") else { return nil }
                    return (home as NSString).appendingPathComponent(name)
                }.sorted()
            }
            guard !Task.isCancelled, (api.multiProviderSupported || provider == api.providerID), listRefreshID == request else { return }
            let known = Set(nextFolders + newRecent.map(\.folder).filter { $0 == home || $0.hasPrefix(home + "/") })
            if api.multiProviderSupported, let unavailable = result["unavailableProviders"] as? [String], !unavailable.isEmpty {
                recent = newRecent + recent.filter { entry in
                    entry.provider.map { unavailable.contains($0) } ?? false
                }
            } else { recent = newRecent }
            folders = known.filter { $0 != home }.sorted()
            if folder.isEmpty { folder = home }
            if folder != home && !folders.contains(folder) { folder = home }
        } catch { if !Task.isCancelled, listRefreshID == request { api.error = L10n.error(error) } }
    }

    private func reload() async {
        let key = id
        let opening = selection
        do {
            try await read()
            if !Task.isCancelled, key == id, opening == selection { retry = false }
        } catch {
            if !Task.isCancelled, key == id, opening == selection {
                retry = true
                api.error = L10n.error(error)
            }
        }
        if !Task.isCancelled, key == id, opening == selection { loading = false }
    }

    private func send(confirmedNative: Bool = false) {
        if api.nativeAccessRequired {
            guard api.nativeToolsAvailable else {
                api.error = L10n.text("Настройте разрешения Hermes на сервере.")
                return
            }
            guard confirmedNative else { confirmNativeTurn = true; return }
        }
        let text = prepared
        let original = draft
        let wasNew = id.isEmpty
        let jpg = api.supportsImages ? image : nil
        let directory = currentFolder
        let policy = api.nativeAccessRequired ? "dangerFullAccess" : (readOnly ? "readOnly" : "workspaceWrite")
        let model = api.model
        let effort = api.effort
        let fast = api.supportsFast ? (api.fast ? "fast" : "default") : nil
        guard !model.isEmpty, api.visibleIDs.contains(model) else {
            api.error = "Включите хотя бы одну доступную модель."
            return
        }
        guard !api.busy, active.isEmpty else { return }
        let opening = selection
        let optimisticText = text + (jpg == nil ? "" : "\n📷 " + L10n.text("Фото"))
        let optimisticID = "pending:" + UUID().uuidString
        focus = false
        wordLedger = ChatWordLedger()
        wordBaseline = Set(messages.map(\.id))
        chatScroll.follow()
        // The user's first message must be visible immediately, even while
        // the gateway creates the thread or waits for turn/start.
        messages.append(DeskMessage(id: optimisticID, kind: .user, text: optimisticText))
        api.run {
            var submitted = false
            defer {
                if !submitted, opening == selection {
                    messages.removeAll { $0.id == optimisticID }
                }
            }
            if !resumed {
                var options: CodexJSON = ["cwd":directory, "model":model]
                if !id.isEmpty { options["threadId"] = id }
                let response = try await api.call(id.isEmpty ? "thread/start" : "thread/resume", options)
                guard let thread = response["thread"] as? CodexJSON, let key = thread["id"] as? String
                else { throw GatewayError("Не удалось открыть чат") }
                guard opening == selection else { return }
                resumed = true
                id = key
                if wasNew { markNewTitle(key) }
                api.bindThread(key)
            }
            var input: [CodexJSON] = []
            if !text.isEmpty { input.append(["type":"text","text":text,"text_elements":[String]()]) }
            if let jpg { input.append(["type":"image","url":"data:image/jpeg;base64," + jpg.base64EncodedString()]) }
            var params: CodexJSON = ["threadId":id,"model":model,"input":input,
                                      "cwd":directory,"sandboxPolicy":["type":policy]]
            if !effort.isEmpty { params["effort"] = effort }
            if let fast { params["serviceTierForTurn"] = fast }
            guard try JSONSerialization.data(withJSONObject: params).count < 255000 else {
                throw GatewayError("Сократите сообщение или уменьшите вложение")
            }
            let result = try await api.call("turn/start", params)
            guard let turn = result["turn"] as? CodexJSON, let key = turn["id"] as? String
            else { throw GatewayError("Нет идентификатора ответа") }
            guard opening == selection else { return }
            submitted = true
            active = key
            let pending = ProcessHistory.codex(sessionID: id, turns: [["id": key, "status": "inProgress"]])
            processHistory = ProcessHistory.merge(old: processHistory, fresh: pending)
            // Convert the temporary echo to the active turn identity.
            // Keep it until the authoritative history includes the user item.
            if let index = messages.firstIndex(where: { $0.id == optimisticID }) {
                messages[index] = DeskMessage(id: key + ":optimistic", kind: .user, text: optimisticText)
            }
            if wasNew { unsent.removeValue(forKey: "new." + directory) }
            if draft == original { draft = "" }
            clearAttachment()
        }
    }

    private func read() async throws {
        let expected = id
        let opening = selection
        let result = try await api.call("thread/read", ["threadId": id, "includeTurns": true])
        try Task.checkCancellation()
        guard expected == id, opening == selection else { return }
        guard let thread = result["thread"] as? CodexJSON, let turns = thread["turns"] as? [CodexJSON]
        else { throw GatewayError("История недоступна") }
        updateContextualTitle(for: expected, turns: turns, thread: thread)
        var history: [DeskMessage] = []
        let browsers = (result["openedBrowsers"] as? [CodexJSON] ?? []).compactMap { SteelBrowserSession($0) }
        var renderedBrowsers = Set<String>()
        func turnStart(_ turn: CodexJSON) -> Double? {
            guard let value = (turn["startedAt"] ?? turn["createdAt"]) as? NSNumber else { return nil }
            return value.doubleValue > 100_000_000_000 ? value.doubleValue : value.doubleValue * 1000
        }
        for (turnIndex, turn) in turns.enumerated() {
            let turnKey = turn["id"] as? String ?? String(turnIndex)
            let items = turn["items"] as? [CodexJSON] ?? []
            // Some gateways expose assistant output before the user item is
            // returned by thread/read. Retain the echo above the answer.
            if !items.contains(where: { $0["type"] as? String == "userMessage" }),
               let echo = messages.first(where: { $0.id == turnKey + ":optimistic" }) {
                history.append(echo)
            }
            for (itemIndex, item) in items.enumerated() {
                let messageKey = item["id"] as? String ?? turnKey + ":" + String(itemIndex)
                switch item["type"] as? String {
                case "userMessage":
                    let content = item["content"] as? [CodexJSON] ?? []
                    history.append(DeskMessage(id: messageKey, kind: .user,
                        text: content.compactMap { ($0["text"] as? String) ?? ($0["type"] as? String == "image" ? "📷 " + L10n.text("Фото") : nil) }.joined(separator: "\n")))
                case "agentMessage":
                    history.append(DeskMessage(id: messageKey, kind: .assistant, text: ChatContextTitle.stripping(from: item["text"] as? String ?? ""),
                        model: item["model"] as? String ?? turn["model"] as? String,
                        complete: turn["status"] as? String == "completed"))
                case "commandExecution":
                    history.append(DeskMessage(id: messageKey, kind: .command, text: item["command"] as? String ?? ""))
                case "dynamicToolCall":
                    let tool = item["tool"] as? String ?? ""
                    let label: String
                    let symbol: String
                    switch tool {
                    case "opened_generate_image": label = L10n.text("Генерация изображения"); symbol = "photo.badge.plus"
                    case "opened_web_search", "opened_research_search": label = L10n.text("Поиск в интернете"); symbol = "magnifyingglass"
                    case "opened_browser", "mcp__steel__opened_browser": label = CatalogLanguage.text("Браузер Steel", "Steel browser", "Браузер Steel"); symbol = "safari"
                    case "opened_design": label = L10n.text("Генерация дизайна"); symbol = "paintbrush.pointed"
                    case "xtool_build": label = L10n.text("Сборка приложений"); symbol = "hammer"
                    default: continue
                    }
                    let status: ChatIntegrationStatus
                    switch item["status"] as? String {
                    case "completed": status = .complete
                    case "failed": status = .failed
                    case "inProgress", "running": status = .running
                    default: status = .checking
                    }
                    history.append(DeskMessage(id: messageKey, kind: .tool, text: label,
                                               toolSymbol: symbol, toolStatus: status))
                default: break
                }
            }
            if let start = turnStart(turn) {
                let next = turnIndex + 1 < turns.count ? turnStart(turns[turnIndex + 1]) : nil
                for browser in browsers where browser.createdAt >= start && (next.map { browser.createdAt < $0 } ?? (turnIndex == turns.count - 1)) {
                    history.append(DeskMessage(id: "steel:" + browser.id, kind: .browser, text: "", browser: browser))
                    renderedBrowsers.insert(browser.id)
                }
            }
            if let failure = turn["error"] as? CodexJSON, let message = failure["message"] as? String {
                history.append(DeskMessage(id: turnKey + ":error", kind: .error, text: message))
            }
        }
        for browser in browsers where !renderedBrowsers.contains(browser.id) {
            history.append(DeskMessage(id: "steel:" + browser.id, kind: .browser, text: "", browser: browser))
        }
        if !active.isEmpty && turns.last?["id"] as? String != active { return }
        let fresh = ProcessHistory.codex(sessionID: expected, turns: turns)
        let merged = ProcessHistory.merge(old: processHistory, fresh: fresh)
        if merged != processHistory {
            processHistory = merged
            ProcessHistory.saveQueued(merged, backend: "codex", server: api.serverAddress, sessionID: store.storageKey(expected))
        }
        let ipa = result["openedIPA"] as? CodexJSON
        let nextJob = ipa?["id"] as? String ?? ""
        let nextPath = ipa?["path"] as? String ?? ""
        if ipaJob != nextJob { ipaJob = nextJob }
        if ipaPath != nextPath { ipaPath = nextPath }
        if messages != history { messages = history }
        let wasRunning = !active.isEmpty
        active = turns.last?["status"] as? String == "inProgress" ? (turns.last?["id"] as? String ?? "") : ""
        if wasRunning && active.isEmpty {
            Task { await api.loadLimits(force: true) }
            if speakNextReply {
                speakNextReply = false
                if let last = turns.last,
                   last["status"] as? String == "completed",
                   let response = (last["items"] as? [CodexJSON])?.last(where: { $0["type"] as? String == "agentMessage" })?["text"] as? String {
                    voice.speak(ChatContextTitle.stripping(from: response), store: store)
                }
            }
        }
    }
}
