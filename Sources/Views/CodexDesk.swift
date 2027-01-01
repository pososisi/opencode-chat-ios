import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import CryptoKit

private struct DeskEntry: Codable, Identifiable, Equatable {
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

private struct DeskMovieReference: Equatable {
    let id: String
    let ext: String
    let frameCount: Int

    var instruction: String {
        "[Opened Chat video attachment: OpenedChatMedia/\(id)/video.\(ext); JPEG previews: frame-01.jpg through frame-0\(frameCount).jpg in the same directory. Do not commit or share the local attachment without owner instruction.]"
    }

    static func extract(_ text: String) -> (text: String, movie: DeskMovieReference?) {
        let pattern = #"^\[Opened Chat video attachment: OpenedChatMedia/([a-f0-9]{32})/video\.(mp4|mov|m4v); JPEG previews: frame-01\.jpg through frame-0([1-4])\.jpg in the same directory\. Do not commit or share the local attachment without owner instruction\.\]$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]),
              let match = regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).last,
              let full = Range(match.range, in: text),
              let id = Range(match.range(at: 1), in: text),
              let ext = Range(match.range(at: 2), in: text),
              let count = Range(match.range(at: 3), in: text),
              let frameCount = Int(text[count]) else { return (text, nil) }
        let movie = Self(id: String(text[id]), ext: String(text[ext]), frameCount: frameCount)
        var remaining = text
        remaining.removeSubrange(full)
        return (remaining.trimmingCharacters(in: .whitespacesAndNewlines), movie)
    }
}

private struct DeskSentMovieTile: View {
    @EnvironmentObject private var api: CodexGateway
    let project: String
    let reference: DeskMovieReference?
    let initialPoster: Data?
    @State private var poster: UIImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let poster {
                InteractiveImagePreview(image: poster, maxHeight: 120, squareThumbnailSize: 120)
            } else {
                RoundedRectangle(cornerRadius: 14).fill(AppTheme.controlFill)
                Image(systemName: "film").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Label(CatalogLanguage.text("Видео", "Video", "Відео"), systemImage: "film")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(6)
                .background(.black.opacity(0.68), in: Capsule())
                .padding(5)
        }
        .frame(width: 120, height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: reference?.id) {
            if let initialPoster { poster = UIImage(data: initialPoster); return }
            guard api.supportsVideoAttachments, let reference else { return }
            guard let result = try? await api.call("workspace/mediaThumbnail", ["project": project, "id": reference.id]),
                  let raw = result["dataBase64"] as? String, raw.count <= 53336,
                  let bytes = Data(base64Encoded: raw), bytes.count <= 40000,
                  !Task.isCancelled else { return }
            poster = UIImage(data: bytes)
        }
    }
}

private struct DeskVoiceReference: Equatable {
    let path: String
    let size: Int
    let hash: String
    private static let pathPattern = #"OpenedChatAttachments/[a-f0-9]{32}/voice-[a-zA-Z0-9-]{1,80}\.m4a"#

    static func isVoice(_ file: PromptAttachment) -> Bool {
        file.mimeType == "audio/mp4" && file.name.range(of: #"^voice-[a-zA-Z0-9-]{1,80}\.m4a$"#, options: .regularExpression) != nil
    }

    init?(path: String, data: Data) {
        guard path.range(of: "^" + Self.pathPattern + "$", options: .regularExpression) != nil,
              !data.isEmpty, data.count <= 20 * 1024 * 1024 else { return nil }
        self.path = path
        self.size = data.count
        self.hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private init(path: String, size: Int, hash: String) {
        self.path = path; self.size = size; self.hash = hash
    }

    var instruction: String {
        "[Opened Chat voice attachment: \(path); bytes=\(size); sha256=\(hash). Use transcript if audio inference is unavailable. Do not commit or share the attachment without owner instruction.]"
    }

    static func extract(_ text: String) -> (text: String, voice: DeskVoiceReference?) {
        let prefix = #"^\[Opened Chat voice attachment: ("# + pathPattern + #"); bytes=([0-9]{1,8}); sha256=([a-f0-9]{64})\. Use transcript if audio inference is unavailable\. Do not commit or share the attachment without owner instruction\.\]$"#
        guard let regex = try? NSRegularExpression(pattern: prefix, options: [.anchorsMatchLines]),
              let match = regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).last,
              let full = Range(match.range, in: text),
              let path = Range(match.range(at: 1), in: text),
              let sizeRange = Range(match.range(at: 2), in: text),
              let hash = Range(match.range(at: 3), in: text),
              let size = Int(text[sizeRange]), (1...20 * 1024 * 1024).contains(size) else { return (text, nil) }
        let voice = DeskVoiceReference(path: String(text[path]), size: size, hash: String(text[hash]))
        var remaining = text
        remaining.removeSubrange(full)
        return (remaining.trimmingCharacters(in: .whitespacesAndNewlines), voice)
    }

    func validated(_ result: CodexJSON) throws -> Data {
        guard let encoded = result["dataBase64"] as? String, encoded.utf8.count <= ((size + 2) / 3) * 4,
              let bytes = Data(base64Encoded: encoded), bytes.count == size,
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == hash else {
            throw VoiceAudioError.playbackFailed
        }
        return bytes
    }
}

private struct DeskMessage: Identifiable, Equatable {
    enum Kind: Equatable { case user, assistant, tool, command, error, browser }
    let id: String
    let kind: Kind
    let text: String
    var modelLabel: String? = nil
    var complete = true
    var toolSymbol: String? = nil
    var toolStatus: ChatIntegrationStatus? = nil
    var browser: SteelBrowserActivity? = nil
    var movie: DeskMovieReference? = nil
    var moviePoster: Data? = nil
    var voice: DeskVoiceReference? = nil
    var voiceData: Data? = nil
}
private final class DeskFinalReplyCache {
    private var outputs: [String: [CodexJSON]] = [:]
    private var order: [String] = []
    private var scope = ""
    func reconciled(_ turns: [CodexJSON], scope key: String) -> [CodexJSON] {
        guard key == scope else { return turns }
        return turns.map { turn in
            guard let id = turn["id"] as? String, let previous = outputs[id] else { return turn }
            var merged = turn
            var items = turn["items"] as? [CodexJSON] ?? []
            for reply in previous {
                guard let itemID = reply["id"] as? String else { continue }
                if let index = items.firstIndex(where: { $0["id"] as? String == itemID }) {
                    let priorText = reply["text"] as? String ?? ""
                    let incomingText = items[index]["text"] as? String ?? ""
                    if !Self.visible(items[index]) || (priorText.count > incomingText.count && priorText.hasPrefix(incomingText)) {
                        items[index] = reply
                    }
                } else { items.append(reply) }
            }
            merged["items"] = items
            if ["inProgress", "running", "pending", "queued", "stopping"].contains(turn["status"] as? String ?? "") {
                merged["status"] = "completed"
            }
            return merged
        }
    }
    func remember(_ turns: [CodexJSON], scope key: String) {
        if scope != key { scope = key; outputs.removeAll(); order.removeAll() }
        for turn in turns where ["completed", "finished", "success"].contains(turn["status"] as? String ?? "") {
            guard let id = turn["id"] as? String else { continue }
            let replies = (turn["items"] as? [CodexJSON] ?? []).filter(Self.visible)
            guard !replies.isEmpty else { continue }
            if outputs[id] == nil { order.append(id) }
            outputs[id] = replies
        }
        while order.count > 12 { outputs.removeValue(forKey: order.removeFirst()) }
    }
    private static func visible(_ item: CodexJSON) -> Bool {
        item["type"] as? String == "agentMessage" &&
        !ChatContextTitle.stripping(from: item["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        item["id"] is String
    }
}


/// Poll identity and final-answer bookkeeping are not view data. Mutating a
/// reference held by State (not an ObservableObject) does not invalidate the
/// parent every time a read begins or checks the same finishing turn.
private final class DeskReadInternals {
    var receipt = UUID()
    var settlingReads = 0
    var settlingStarted: Date?
    var settlingAnswerSignature: String?
    var settlingAnswerHits = 0
}

struct CodexDesk: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ipaJob = ""
    @State private var ipaPath = ""
    @EnvironmentObject private var api: CodexGateway
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var engines = EngineRegistry.shared
    @ObservedObject private var integrationMenuState = ProjectIntegrationMenuState.shared
    @StateObject private var voiceNotes = VoiceMessageRecorder()
    @EnvironmentObject private var store: AppStore
    @State private var submittedModelSnapshots: [String: String] = [:]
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
    @State private var choosePhoto = false
    @State private var chooseCamera = false
    @State private var attachmentImportToken = UUID()
    @State private var loadingPhotoAttachment = false
    @State private var unsent: [String:String] = [:]
    @Environment(\.scenePhase) private var phase
    @State private var showFile = false
    @State private var showAttachmentPopup = false
    @State private var isDropTargeted = false
    @State private var isTranscriptDropTargeted = false
    private var dropHighlighted: Bool { (isDropTargeted || isTranscriptDropTargeted) && !loadingPhotoAttachment }
    @State private var composerTool: GatewayComposerTool?
    @State private var showTelegramSessionWarning = false
    @State private var image: Data?
    @State private var movie: ComposerPickedMovie?
    @State private var movieFrames: [Data] = []
    @State private var movieReceipt: DeskMovieReference?
    @State private var mediaUploadProgress: Double?
    @State private var fileText = ""
    @State private var documentAttachments: [PromptAttachment] = []
    @State private var documentReceipts: [UUID: String] = [:]
    @State private var filename = ""
    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey("openedchat.permission.readOnly") ?? "openedchat.permission.readOnly") private var readOnly = false
    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey(NativeChatAccessMode.storageKey) ?? NativeChatAccessMode.storageKey) private var nativeModeRaw = NativeChatAccessMode.confirm.rawValue
    private var nativeMode: NativeChatAccessMode { NativeChatAccessMode(rawValue: nativeModeRaw) ?? .blocked }
    private var nativeModeBinding: Binding<NativeChatAccessMode> {
        Binding(get: { nativeMode }, set: { nativeModeRaw = $0.rawValue })
    }
    private var nativeLaunchAllowed: Bool {
        !api.nativeAccessRequired || (nativeMode != .blocked && (nativeMode != .plan || api.supportsAdvisoryPlan))
    }
    private var needsNativeLaunchConfirmation: Bool { api.nativeAccessRequired && !["hermes", "ensemble"].contains(api.engineID) }
    private var nativeConfirmationMessage: String {
        let warning = api.engineID == "ensemble"
            ? CatalogLanguage.text("Ensemble запустит несколько агентов с правами сервера. Каждый использует свой тариф.", "Ensemble launches several agents with server permissions. Each uses its own plan.", "Ensemble запустить кілька агентів із правами сервера. Кожен використовує свій тариф.")
            : CatalogLanguage.text("Hermes использует права сервера, без изоляции проекта.", "Hermes uses server permissions, without project isolation.", "Hermes використовує права сервера, без ізоляції проєкту.")
        if nativeMode == .plan {
            return CatalogLanguage.text("Агенту будет предложено только составить план. Запись технически не заблокирована. ", "The agent is instructed to plan only. Writes are not technically blocked. ", "Агенту буде запропоновано лише скласти план. Запис технічно не заблоковано. ") + warning
        }
        return warning
    }
    @State private var confirmNativeTurn = false
    @State private var sendIssue: String?
    @State private var id = ""
    @State private var threadTitle = ""
    @State private var restoredCanChooseProvider = false
    @State private var renameDraft = ""
    @State private var showRenameChat = false
    @State private var showRemoveChat = false
    @State private var pendingListRemoval: DeskEntry?
    @State private var showListRemoval = false

    @State private var draft = ""
    @State private var active = ""
    @State private var resumed = false
    @State private var messages: [DeskMessage] = []
    @State private var processHistory: [SessionProgress] = []
    @State private var pendingHermesApproval: HermesPendingApproval?
    @State private var submittingHermesApproval = false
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
    @State private var readInternals = DeskReadInternals()
    private var readReceipt: UUID {
        get { readInternals.receipt }
        nonmutating set { readInternals.receipt = newValue }
    }
    @State private var finalReplyCache = DeskFinalReplyCache()
    @State private var settlingTurn: String?
    private var settlingReads: Int {
        get { readInternals.settlingReads }
        nonmutating set { readInternals.settlingReads = newValue }
    }
    private var settlingStarted: Date? {
        get { readInternals.settlingStarted }
        nonmutating set { readInternals.settlingStarted = newValue }
    }
    private var settlingAnswerSignature: String? {
        get { readInternals.settlingAnswerSignature }
        nonmutating set { readInternals.settlingAnswerSignature = newValue }
    }
    private var settlingAnswerHits: Int {
        get { readInternals.settlingAnswerHits }
        nonmutating set { readInternals.settlingAnswerHits = newValue }
    }
    @State private var finalResponseMissing = false
    private var awaitingFinalResponse: Bool { !active.isEmpty && settlingTurn == active }
    private var readScope: String { api.nativeAuthScope + "|" + api.providerID }

    @FocusState private var focus: Bool

    private var home: String { api.cwd }
    private var projects: [String] { folders }
    private var entries: [DeskEntry] { recent }
    private var currentFolder: String { folder.isEmpty ? ProjectLayout.defaultPath(root: home) : folder }
    private var selectedIntegrationProject: Project? {
        guard !currentFolder.isEmpty else { return nil }
        return Project(id: currentFolder, canonical: currentFolder, name: nil, time: nil, storageScope: api.profileScope)
    }
    private var folderTitle: String { projectName(currentFolder) }
    private var filtered: [DeskEntry] {
        chatSort.ordered(entries.filter { $0.folder == currentFolder }, id: { $0.id }, title: { $0.title },
                         created: { $0.created }, updated: { $0.updated }, pinned: Set(library.pins), pinnedOnly: pinnedOnly)
    }
    private var canRevealChats: Bool { engines.wakeStatus == .idle && !filtered.isEmpty }
    private var printRows: [WorkspaceChatPrintItem] {
        filtered.prefix(12).map { entry in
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
            .scrollDisabled(canRevealChats && !chatPrint.displaysRows(reduceMotion: reduceMotion))
            .modifier(WorkspaceChatPrintOverlay(state: $chatPrint))
            .onChange(of: printRows.map(\.id)) { _ in
                // A changed project/order should never send a stale snapshot
                // flying into the new list.
                guard chatPrint.printing else { return }
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { chatPrint.settleImmediately() }
            }
            .background(AppBackdrop())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .tabBar)
            .task(id: canRevealChats) { await revealChats() }

            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button { open(nil, at: currentFolder) } label: {
                        Image(systemName: "plus.bubble").accentActionForeground()
                    }.disabled(api.busy || !projects.contains(currentFolder)).accessibilityLabel("Новый чат")
                }
                ToolbarItem(placement: .principal) {
                    WorkspaceBrandHeader(showsBeta: true)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { showModels = true } label: { Image(systemName: "cpu").accentActionForeground() }
                        .accessibilityLabel("Модели")
                    mainMenu
                }
            }
            .navigationDestination(isPresented: $showingThread) {
                // Same floating chrome and scroll surface across all
                // gateway engines, not a clipped rectangular viewport.
                transcript
                    .contentShape(Rectangle())
                    .onDrop(of: ComposerDropReader.types, isTargeted: $isTranscriptDropTargeted) { providers in
                        handleDrop(providers)
                    }
                    .chatFloatingChrome(keyboardFocused: focus) {
                        header
                    } footer: {
                        composer
                    }
                .composerAttachmentPopup(presented: $showAttachmentPopup, attachments: attachmentMenuActions, commands: attachmentCommandActions)
                .modifier(ComposerPhotoPickerModifier(isPresented: $choosePhoto, maxSelectionCount: max(1, gallerySlots),
                                                       allowsVideos: galleryVideos, allowsImages: galleryImages) { items in
                    importMedia(items)
                })
                .sheet(item: $composerTool) { tool in
                    gatewayComposerTool(tool)
                }
                .background(InteractivePopGesture().frame(width: 0, height: 0).allowsHitTesting(false))
                .navigationBarBackButtonHidden(true)
                .toolbar(.hidden, for: .navigationBar)
                .toolbar(focus ? .hidden : .visible, for: .tabBar)
                .alert("Переименовать чат", isPresented: $showRenameChat) {
                    TextField("Название", text: $renameDraft)
                    Button("Сохранить") { renameCurrentChat() }
                    Button("Отмена", role: .cancel) {}
                }
                .alert(
                    Text(verbatim: CatalogLanguage.text("Подтвердить запуск", "Confirm launch", "Підтвердити запуск")),
                    isPresented: $confirmNativeTurn
                ) {
                    Button(CatalogLanguage.text("Разрешить один запуск", "Allow one launch", "Дозволити один запуск")) {
                        send(confirmedNative: true)
                    }
                    Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
                } message: {
                    Text(verbatim: nativeConfirmationMessage)
                }
                .confirmationDialog(removeChatTitle, isPresented: $showRemoveChat, titleVisibility: .visible) {
                    Button(removeChatTitle, role: .destructive) { removeCurrentChat() }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    Text(api.engineID == "codex"
                         ? CatalogLanguage.text("История этого чата будет удалена с сервера Codex. Файлы проекта останутся.", "This chat's history will be deleted from the Codex server. Project files will remain.", "Історію цього чату буде видалено із сервера Codex. Файли проєкту залишаться.")
                         : CatalogLanguage.text("Чат исчезнет из списка Opened Chat. История на сервере сохранится.", "The chat will disappear from Opened Chat. Its server history will be retained.", "Чат зникне зі списку Opened Chat. Історія на сервері залишиться."))
                }
                .sheet(isPresented: $showProcess) {
                    processSheet
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $creating) {
                NewProjectView(loadRoot: { home }, createFolder: { root, name in
                    let result = try await api.call("project/create", ["name": name])
                    guard let path = result["path"] as? String else { throw WorkspaceError.invalidPath }
                    return path
                }, onPick: { path in
                    folders = ProjectLayout.ordered(folders + [path], root: home)
                    folder = path
                    creating = false
                    Task { await refresh() }
                })
            }
        }
        .onChange(of: showingThread) { visible in
            returnRefreshTask?.cancel()
            returnRefreshTask = nil
            if !visible {
                focus = false
                voiceNotes.cancel()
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
                        Button { showModels = false } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) }
                    }
                }
            }
        }
        .sheet(item: $projectIntegration) { destination in
            ProjectIntegrationSheet(destination: destination, syncOpenCodeInstructions: false)
                .environmentObject(store)
        }
        .sheet(isPresented: $chooseCamera) {
            CameraPicker(onCancel: { chooseCamera = false }) { captured in
                chooseCamera = false
                importCamera(captured)
            }
            .ignoresSafeArea()
        }
        .onChange(of: phase) { next in
            if next == .active {
                Task { await api.loadLimits() }
                if showingThread && !id.isEmpty && !api.busy && (!active.isEmpty || retry || finalResponseMissing) {
                    poll = UUID()
                    if active.isEmpty { Task { await reload(); poll = UUID() } }
                }
            }
            if next == .background { voiceNotes.cancel() }
        }
        .sheet(isPresented: $showFile) {
            DocumentPicker { urls in
                showFile = false
                importDocuments(urls)
            }.ignoresSafeArea()
        }
        .modifier(TelegramSessionWarningModifier(warning: $showTelegramSessionWarning, api: api, directory: currentFolder))
        .onChange(of: voiceNotes.busy) { recording in
            if recording {
                NotificationCenter.default.post(name: .openedVoicePlaybackStop, object: nil)
                focus = false; showAttachmentPopup = false
            }
        }
        .onChange(of: active) { turn in
            if !turn.isEmpty { voiceNotes.cancel() }
        }
        .onDisappear {
            returnRefreshTask?.cancel()
            voiceNotes.cancel()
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
            var failures = 0
            while !Task.isCancelled && !active.isEmpty {
                let delay: UInt64 = (awaitingFinalResponse || api.engineID == "ensemble") ? 700_000_000 : 2_000_000_000
                do { try await Task.sleep(nanoseconds: delay) } catch { return }
                guard !Task.isCancelled, !active.isEmpty else { return }
                await reload(quiet: true)
                guard !Task.isCancelled else { return }
                if retry {
                    failures += 1
                    if failures < 6 { continue }
                    return
                }
                failures = 0
            }
        }
    }

    private var mainMenu: some View {
        StableMenuContent(snapshot: MenuContentSnapshot(
            integrationMenuState.snapshot.menuContent(for: selectedIntegrationProject).values,
            chatSort.rawValue, pinnedOnly, AppLanguage.current.code
        )) {
        Menu {
            WorkspaceChatSortMenu(sort: $chatSort, pinnedOnly: $pinnedOnly)
            Divider()
            ProjectIntegrationMenu(project: selectedIntegrationProject, bindRepo: { repo in
                guard let project = selectedIntegrationProject else { return }
                GitHubStore.shared.bind(project: project, repo: repo)
            }, present: { projectIntegration = $0 }, snapshot: integrationMenuState.snapshot)
        } label: {
            Image(systemName: "ellipsis").accentActionForeground().font(.system(size: 18, weight: .semibold))
        }.accessibilityLabel("Ещё")
        }.equatable()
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
                        .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ПРОЕКТ").font(AppFont.micro(9)).tracking(0.4).foregroundStyle(.secondary)
                        Text(verbatim: projectName(currentFolder)).font(.body.weight(.semibold)).lineLimit(1)
                        Text(currentFolder).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .projectPickerCard()
        } content: {
            let paths = projects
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
        ProjectLayout.title(path)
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
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(AppTheme.accent)
                    }.frame(maxWidth: .infinity).padding(.vertical, 32).listRowBackground(Color.clear)
                } else if !chatPrint.displaysRows(reduceMotion: reduceMotion) {
                    ForEach(filtered) { entry in
                        WorkspaceChatPrintPlaceholder(state: $chatPrint, id: entry.id) {
                            WorkspaceChatRow(title: entry.title, reference: "cod_" + String(entry.id.suffix(4)),
                                             updated: entry.created ?? entry.updated, pinned: library.pins.contains(entry.id))
                        }
                        .listRowInsets(WorkspaceChatPrintLayout.insets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                } else {
                    ForEach(filtered) { entry in
                        Button { open(entry, at: entry.folder) } label: {
                            WorkspaceChatRow(title: entry.title, reference: "cod_" + String(entry.id.suffix(4)),
                                             updated: entry.created ?? entry.updated, pinned: library.pins.contains(entry.id))
                        }.buttonStyle(.plain)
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
                            Button(role: .destructive) { requestListRemoval(entry) } label: {
                                Label(removeChatTitle, systemImage: api.engineID == "codex" ? "trash" : "archivebox")
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { requestListRemoval(entry) } label: {
                                Label(removeChatTitle, systemImage: api.engineID == "codex" ? "trash" : "archivebox")
                            }
                        }
                        .listRowInsets(WorkspaceChatPrintLayout.insets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(WorkspaceChatPrintCardBackground())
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
            .confirmationDialog(removeChatTitle, isPresented: $showListRemoval, titleVisibility: .visible, presenting: pendingListRemoval) { entry in
                Button(removeChatTitle, role: .destructive) { removeListedChat(entry) }
                Button("Отмена", role: .cancel) { pendingListRemoval = nil }
            } message: { entry in
                Text(entry.title + "\n" + (api.engineID == "codex"
                    ? CatalogLanguage.text("История чата будет удалена. Файлы проекта останутся.", "Chat history will be deleted. Project files will remain.", "Історію чату буде видалено. Файли проєкту залишаться.")
                    : CatalogLanguage.text("Чат будет скрыт из списка. История на сервере сохранится.", "The chat will be removed from the list. Server history will be retained.", "Чат буде приховано зі списку. Історія на сервері залишиться.")))
            }
    }

    private func requestListRemoval(_ entry: DeskEntry) {
        guard !api.busy, !(entry.id == id && !active.isEmpty) else { return }
        guard api.supportsThreadManagement else {
            api.error = CatalogLanguage.text("Обновите сервер для управления чатами.", "Update the server to manage chats.", "Оновіть сервер для керування чатами.")
            return
        }
        pendingListRemoval = entry
        showListRemoval = true
    }

    private func removeListedChat(_ entry: DeskEntry) {
        pendingListRemoval = nil
        guard !api.busy, api.supportsThreadManagement, !(entry.id == id && !active.isEmpty),
              recent.contains(where: { $0.id == entry.id && $0.provider == entry.provider }) else { return }
        let server = api.serverAddress, profile = api.profileScope
        let provider = entry.provider ?? api.providerID
        let method = api.engineID == "codex" ? "thread/delete" : "thread/archive"
        var params: CodexJSON = ["threadId": entry.id]
        if api.multiProviderSupported { params["openedProvider"] = provider }
        api.run {
            _ = try await api.call(method, params)
            guard server == api.serverAddress, profile == api.profileScope else { return }
            listRefreshID = UUID()
            listLoading = false
            recent.removeAll { $0.id == entry.id && $0.provider == entry.provider }
            library.pins.removeAll { $0 == entry.id }
            library.contextualTitles?.removeValue(forKey: titleKey(entry.id, provider: provider))
            if id == entry.id && provider == api.providerID {
                draft = ""
                resetThread(at: currentFolder)
            }
            unsent.removeValue(forKey: entry.id)
            persist()
        }
    }

    @MainActor
    private func revealChats() async {
        await WorkspaceChatPrintState.reveal(ready: canRevealChats, reduceMotion: reduceMotion, rows: printRows, state: $chatPrint)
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
                               onStop: processStopAction,
                               approval: selectedProcessID == pendingHermesApproval?.turnID ? pendingHermesApproval : nil,
                               onApproval: respondToHermesApproval)
        }
    }

    private func respondToHermesApproval(_ request: HermesPendingApproval, _ allow: Bool) {
        guard api.engineID == "hermes", pendingHermesApproval == request,
              request.turnID == active, !request.requestID.isEmpty, !submittingHermesApproval,
              (allow ? request.canApprove : request.canDeny) else { return }
        let thread = id, opening = selection, turn = active
        submittingHermesApproval = true
        api.run {
            defer { submittingHermesApproval = false }
            _ = try await api.call("turn/approval", ["threadId": thread, "turnId": turn,
                "requestID": request.requestID, "choice": allow ? "once" : "deny", "confirmed": true], allowWakeRetry: false)
            guard selection == opening, id == thread else { return }
            if pendingHermesApproval == request { pendingHermesApproval = nil }
            await reload()
        }
    }

    private var processStopAction: (() -> Void)? {
        guard selectedProcessID == active, !active.isEmpty, !awaitingFinalResponse else { return nil }
        return {
            guard !active.isEmpty, !awaitingFinalResponse else { return }
            api.run { _ = try await api.call("turn/interrupt", ["threadId": id, "turnId": active]) }
        }
    }

    private var header: some View {
        let menuChat = id, menuOpening = selection, menuFolder = currentFolder
        let menuServer = api.nativeAuthScope
        return ChatHeaderChrome(
            title: threadTitle.isEmpty ? L10n.text("Новый чат") : threadTitle,
            subtitle: [api.modelTitle(api.model), codexReasoningTitle(api.effort)].filter { !$0.isEmpty }.joined(separator: " · "),
            connected: api.reachable,
            fast: api.fast && api.supportsFast,
            onBack: { showingThread = false }
        ) {
            if api.supportsLimits { CodexQuotaButton() }
            CodexModelMenu(reviewDirectory: currentFolder, reviewChat: id.isEmpty ? selection.uuidString : id,
                           canChooseProvider: id.isEmpty || restoredCanChooseProvider, turnRunning: !active.isEmpty,
                           canManageChat: !id.isEmpty && !loading && !retry,
                           readOnly: $readOnly, nativeMode: nativeModeBinding,
                           accessLocked: loading || retry || confirmNativeTurn || voiceNotes.busy,
                           chatScope: id + "|" + currentFolder,
                           actionScopeIsCurrent: {
                               id == menuChat && selection == menuOpening && currentFolder == menuFolder && api.nativeAuthScope == menuServer
                           },
                           onRename: { if checkChatManagement() { renameDraft = threadTitle; showRenameChat = true } },
                           onRemove: { if checkChatManagement() { showRemoveChat = true } })
        }
    }

    private var removeChatTitle: String {
        api.engineID == "codex" ? L10n.text("Удалить чат") :
            CatalogLanguage.text("Архивировать чат", "Archive chat", "Архівувати чат")
    }

    private func checkChatManagement() -> Bool {
        guard !id.isEmpty, !api.busy, !loading, active.isEmpty, !retry else { return false }
        guard api.supportsThreadManagement else {
            api.error = CatalogLanguage.text("Обновите сервер для управления чатами.", "Update the server to manage chats.", "Оновіть сервер для керування чатами.")
            return false
        }
        return true
    }

    private func renameCurrentChat() {
        guard checkChatManagement() else { return }
        let title = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 160 else {
            api.error = CatalogLanguage.text("Введите название до 160 символов.", "Enter a title up to 160 characters.", "Введіть назву до 160 символів.")
            return
        }
        let target = id, opening = selection, provider = api.providerID, scope = api.menuReceiptScope
        api.run {
            _ = try await api.call("thread/name/set", ["threadId":target, "name":title])
            guard id == target, selection == opening, provider == api.providerID, scope == api.menuReceiptScope else { return }
            var titles = library.contextualTitles ?? [:]
            titles[titleKey(target, provider: provider)] = title
            library.contextualTitles = titles
            threadTitle = title
            if let index = recent.firstIndex(where: { $0.id == target && ($0.provider ?? provider) == provider }) {
                recent[index].title = title
            }
            persist()
        }
    }

    private func removeCurrentChat() {
        guard checkChatManagement() else { return }
        let target = id, opening = selection, provider = api.providerID, scope = api.menuReceiptScope
        let method = api.engineID == "codex" ? "thread/delete" : "thread/archive"
        api.run {
            _ = try await api.call(method, ["threadId":target])
            guard id == target, selection == opening, provider == api.providerID, scope == api.menuReceiptScope else { return }
            listRefreshID = UUID()
            listLoading = false
            recent.removeAll { $0.id == target && ($0.provider ?? provider) == provider }
            library.pins.removeAll { $0 == target }
            library.contextualTitles?.removeValue(forKey: titleKey(target, provider: provider))
            persist()
            draft = ""
            resetThread(at: currentFolder)
            unsent.removeValue(forKey: target)
            showingThread = false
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
                            if messages.isEmpty && active.isEmpty && !api.busy {
                                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                            }
                        } else if retry {
                            Button("Загрузить ещё раз") { Task { await reload(); poll = UUID() } }.disabled(api.busy)
                        } else if messages.isEmpty && active.isEmpty && !finalResponseMissing {
                            ChatEmptyState(title: threadTitle.isEmpty ? L10n.text("Новый чат") : threadTitle, model: api.modelTitle(api.model),
                                           provider: api.providerName)
                        }

                        ForEach(messages) { item in
                            transcriptRow(item)
                                .environment(\.chatWordScope, wordScope(for: item))
                        }
                        if finalResponseMissing && active.isEmpty && !retry {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: CatalogLanguage.text("Ответ завершён, но текст от сервера пока не получен.", "The turn completed, but the response text has not arrived yet.", "Відповідь завершено, але текст із сервера ще не отримано.")).font(.footnote).foregroundStyle(.secondary)
                                Button("Загрузить ещё раз") { Task { await reload(); poll = UUID() } }.disabled(api.busy)
                            }
                        }
                        if let approval = pendingHermesApproval {
                            HermesApprovalCard(approval: approval, onDecision: respondToHermesApproval)
                                .disabled(submittingHermesApproval)
                        }
                        if !active.isEmpty {
                            Button {
                                selectedProcessID = active
                                showProcessHistory = false
                                showProcess = true
                            } label: {
                                HStack(spacing: 7) {
                                    ThinkingGlyph(size: 15)
                                    Text(verbatim: awaitingFinalResponse ? CatalogLanguage.text("Получаем ответ…", "Receiving response…", "Отримуємо відповідь…") : L10n.text("Думаю…"))
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(AppTheme.working)
                                    Image(systemName: "chevron.right").font(.caption2)
                                }
                                .padding(.horizontal, 11).padding(.vertical, 7)
                                .background(Capsule().fill(AppTheme.cardBackground.opacity(0.9)))
                                .overlay(Capsule().strokeBorder(AppTheme.working.opacity(0.16), lineWidth: 1))
                            }.buttonStyle(.plain)
                        } else if api.engineID == "ensemble" && api.busy && messages.last?.id.hasPrefix("pending:") == true {
                            HStack(spacing: 7) {
                                ThinkingGlyph(size: 15)
                                Text(verbatim: CatalogLanguage.text("Запускаем команду…", "Starting team…", "Запускаємо команду…"))
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(AppTheme.working)
                            }
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(Capsule().fill(AppTheme.cardBackground.opacity(0.9)))
                            .overlay(Capsule().strokeBorder(AppTheme.working.opacity(0.16), lineWidth: 1))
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
                                .nativeStretchActionButton().disabled(api.busy)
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
            .chatTranscriptEdges()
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
        return ChatWordScope(ledger: wordLedger, messageID: item.id, isEnsembleSnapshot: api.engineID == "ensemble")
    }

    @ViewBuilder
    private func transcriptRow(_ item: DeskMessage) -> some View {
        switch item.kind {
        case .user:
            VStack(alignment: .trailing, spacing: 6) {
                if item.movie != nil || item.moviePoster != nil {
                    DeskSentMovieTile(project: currentFolder, reference: item.movie, initialPoster: item.moviePoster)
                }
                if item.voice != nil || item.voiceData != nil {
                    deskVoiceTile(item).disabled(voiceNotes.busy)
                }
                if !item.text.isEmpty { MessageBubble(isUser: true, text: item.text) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            let visibleText = ChatContextTitle.stripping(from: item.text)
            let menu = item.complete ? OpenedMenuRequest.extract(visibleText) : (text: visibleText, requests: [])
            let memory = item.complete ? AgentMemoryRequest.extract(menu.text) : (text: menu.text, requests: [])
            let videos = item.complete ? ProjectVideoRequest.extract(memory.text) : (text: memory.text, requests: [])
            let rawText = XtoolChatRequest.stripping(from: videos.text)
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
                    MessageBubble(isUser: false, modelLabel: item.modelLabel ?? MessageModelLabel.title(engine: api.engineName, model: nil), text: content)
                } else if !visibleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ModelAttributionCaption(label: item.modelLabel ?? MessageModelLabel.title(engine: api.engineName, model: nil))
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
                ForEach(videos.requests, id: \.self) { request in
                    ProjectVideoCard(request: request, directory: currentFolder, api: api)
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
                SteelBrowserCard(activity: browser, api: api, threadID: id)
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
            MessageBubble(isUser: false, isError: true, modelLabel: item.modelLabel ?? MessageModelLabel.title(engine: api.engineName, model: nil), text: item.text)
        }
    }

    private func deskVoiceTile(_ item: DeskMessage) -> some View {
        let opening = selection
        let directory = currentFolder
        let scope = api.nativeAuthScope
        return SentVoiceMessageTile(name: item.voice.map { URL(fileURLWithPath: $0.path).lastPathComponent } ?? "voice.m4a", data: item.voiceData, loadData: {
            guard let reference = item.voice, opening == selection, scope == api.nativeAuthScope,
                  ProjectLayout.isDirectChild(directory, root: home), directory == currentFolder else {
                throw CancellationError()
            }
            let result = try await api.readVoiceAttachment(path: directory + "/" + reference.path, expectedScope: scope)
            guard !Task.isCancelled, opening == selection, scope == api.nativeAuthScope,
                  directory == currentFolder else { throw CancellationError() }
            return try reference.validated(result)
        })
    }

    private var voiceScope: String { readScope + "|" + selection.uuidString + "|" + id }

    private var composer: some View {
        let scope = voiceScope
        return VoiceMessageComposer(recorder: voiceNotes, microphoneVisible: voiceShortcut,
            scopeID: scope, isCurrentScope: { voiceScope == scope },
            onSendText: sendVoiceText, onSendAudio: sendVoiceAudio,
            normalContent: { normalComposer })
    }

    private var normalComposer: some View {
        VStack(spacing: 8) {
            if let sendIssue {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AppTheme.danger)
                    Text(verbatim: L10n.diagnostic(sendIssue))
                        .font(.footnote).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { self.sendIssue = nil } label: {
                        Image(systemName: "xmark").font(.caption.weight(.semibold)).padding(8)
                    }.buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: CatalogLanguage.text("Закрыть", "Close", "Закрити")))
                }
                .padding(10)
                .background(GlassRoundedBackground(cornerRadius: 16))
                .accessibilityElement(children: .contain)
            }
            if (readOnly && !api.nativeAccessRequired) || (api.nativeAccessRequired && (nativeMode != .confirm || !nativeLaunchAllowed)) {
                Label(api.nativeAccessRequired ? nativeMode.title :
                      (api.engineID == "claude" ? "Plan" : L10n.text("Только чтение")), systemImage: "hand.raised")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let progress = mediaUploadProgress {
                HStack(spacing: 10) {
                    ProgressView(value: progress).tint(AppTheme.accent)
                    Text(verbatim: "\(Int(progress * 100))%").font(.caption.monospacedDigit())
                }
                .padding(.horizontal, 10)
            }
            if dropHighlighted {
                Label(CatalogLanguage.text("Отпустите файл, чтобы прикрепить", "Drop to attach", "Відпустіть файл, щоб прикріпити"), systemImage: "arrow.down.doc.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
            }
            if loadingPhotoAttachment {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: CatalogLanguage.text("Прикрепляю медиа…", "Adding media…", "Прикріплюю медіа…"))
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 4) {
                if !documentAttachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(documentAttachments) { attachment in
                                ComposerMediaTile(data: attachment.data, identity: attachment.id,
                                                  mimeType: attachment.mimeType, name: attachment.name, onRemove: {
                                    documentAttachments.removeAll { $0.id == attachment.id }
                                    documentReceipts.removeValue(forKey: attachment.id)
                                }).disabled(api.busy || loadingPhotoAttachment)
                            }
                        }.padding(.horizontal, 4).padding(.top, 6)
                    }
                }
                if !filename.isEmpty {
                    if let movie {
                        ComposerMediaTile(data: movie.data, identity: attachmentImportToken,
                                          mimeType: movie.mimeType, name: filename,
                                          onRemove: clearAttachment)
                            .disabled(api.busy || loadingPhotoAttachment)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 4)
                            .padding(.top, 6)
                    } else if let image {
                        ComposerMediaTile(data: image, identity: attachmentImportToken,
                                          mimeType: "image/jpeg", name: filename,
                                          onRemove: clearAttachment)
                            .disabled(api.busy || loadingPhotoAttachment)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 4)
                            .padding(.top, 6)
                    } else {
                        ComposerMediaTile(data: Data(), identity: attachmentImportToken,
                            mimeType: UTType(filenameExtension: URL(fileURLWithPath: filename).pathExtension)?.preferredMIMEType ?? "application/octet-stream",
                            name: filename, onRemove: clearAttachment)
                            .disabled(api.busy || loadingPhotoAttachment)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 4)
                            .padding(.top, 6)
                    }
                }

                HStack(alignment: .bottom, spacing: 9) {
                    ComposerAttachmentButton(presented: $showAttachmentPopup)
                        .disabled(api.busy || loadingPhotoAttachment)

                    TextField(L10n.text(active.isEmpty ? "Сообщение…" : "Можно печатать…"), text: $draft, axis: .vertical)
                        .font(.body).textFieldStyle(.plain)
                        .lineLimit(1...6).focused($focus)
                        .padding(.vertical, 9).frame(minHeight: 40, alignment: .center)

                    if voiceShortcut {
                        Color.clear.frame(width: 40, height: 40).accessibilityHidden(true)
                    } else {
                    Button {
                        if !active.isEmpty && !awaitingFinalResponse {
                            api.run { _ = try await api.call("turn/interrupt", ["threadId": id, "turnId": active]) }
                        } else if canSend {
                            send()
                        }
                    } label: {
                        ZStack {
                            Circle().fill(canSend ? AnyShapeStyle(AppTheme.actionGradient) : AnyShapeStyle(AppTheme.controlFill))
                                .frame(width: 40, height: 40)
                                .shadow(color: canSend ? AppTheme.accent.opacity(0.42) : .clear, radius: 9, x: 0, y: 3)
                            if api.busy || awaitingFinalResponse {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: !active.isEmpty ? "stop.fill" : "arrow.up")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(canSend ? Color(red: 0.08, green: 0.04, blue: 0.01) : Color.primary.opacity(0.34))
                            }
                        }
                    }.buttonStyle(.plain).disabled(awaitingFinalResponse || !canSend)
                    .accessibilityLabel(Text(verbatim: awaitingFinalResponse ? CatalogLanguage.text("Получаем ответ…", "Receiving response…", "Отримуємо відповідь…") : L10n.text(!active.isEmpty ? "Остановить ответ" : "Отправить сообщение")))
                    }
                }
            }
            .padding(.horizontal, 7).padding(.vertical, 6)
            .background(GlassRoundedBackground(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(dropHighlighted ? AppTheme.accent : (focus ? AppTheme.accent.opacity(0.45) : .clear), lineWidth: dropHighlighted ? 2 : 1.1))
            .onDrop(of: ComposerDropReader.types, isTargeted: $isDropTargeted) { providers in
                handleDrop(providers)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
    }

    // Gallery availability describes transport, not native vision capability.
    // Text-only Hermes/Ensemble still accept actual media as uploaded files.
    private var mediaPolicy: ComposerMediaPolicy {
        ComposerMediaPolicy(nativeImages: api.supportsImages, videoAttachments: api.supportsVideoAttachments,
                            fileAttachments: api.supportsFileAttachments)
    }
    private var galleryImages: Bool { mediaPolicy.allowsPhotos }
    private var galleryVideos: Bool { mediaPolicy.allowsVideos }
    private var nativeMediaCount: Int { image != nil || movie != nil ? 1 : 0 }
    private var remainingAttachmentSlots: Int { max(0, 20 - documentAttachments.count - nativeMediaCount) }
    private var gallerySlots: Int {
        mediaPolicy.gallerySlots(remaining: remainingAttachmentSlots, nativeSlotOccupied: nativeMediaCount > 0)
    }
    private var attachmentBytes: Int { documentAttachments.reduce(0) { $0 + $1.byteCount } + (image?.count ?? 0) + (movie?.data.count ?? 0) }

    private var attachmentMenuActions: [ComposerAttachmentAction] {
        var actions = [
            ComposerAttachmentAction(id: "files", title: L10n.text("Файлы"), symbol: "folder", enabled: remainingAttachmentSlots > 0 && !loadingPhotoAttachment) {
                focus = false; showFile = true
            }
        ]
        if galleryImages || galleryVideos {
            let title = galleryVideos && galleryImages
                ? CatalogLanguage.text("Медиа", "Media", "Медіа")
                : galleryVideos ? CatalogLanguage.text("Видео", "Videos", "Відео") : CatalogLanguage.text("Фотографии", "Photos", "Фотографії")
            actions.append(ComposerAttachmentAction(id: "photos", title: title, symbol: "photo.on.rectangle", enabled: gallerySlots > 0 && !loadingPhotoAttachment) {
                focus = false; choosePhoto = true
            })
        }
        if galleryImages && UIImagePickerController.isSourceTypeAvailable(.camera) {
            actions.append(ComposerAttachmentAction(id: "camera", title: L10n.text("Камера"), symbol: "camera", enabled: gallerySlots > 0 && !loadingPhotoAttachment) {
                focus = false; chooseCamera = true
            })
        }
        return actions
    }

    private var attachmentCommandActions: [ComposerAttachmentAction] {
        let ready = !api.busy && active.isEmpty && projects.contains(currentFolder)
        return [
            ComposerAttachmentAction(id: "mention", title: L10n.text("@ — файл проекта"), symbol: "at", enabled: ready) { focus = false; composerTool = .file },
            ComposerAttachmentAction(id: "commands", title: L10n.text("/ — команды"), symbol: "terminal", enabled: ready) { focus = false; composerTool = .commands },
            ComposerAttachmentAction(id: "shell", title: L10n.text("! — терминал проекта"), symbol: "chevron.left.forwardslash.chevron.right", enabled: ready) { focus = false; composerTool = .terminal }
        ]
    }

    @ViewBuilder private func gatewayComposerTool(_ tool: GatewayComposerTool) -> some View {
        let opened = selection
        let scope = api.profileScope
        let directory = currentFolder
        switch tool {
        case .file:
            GatewayComposerFilePicker(api: api, project: directory) { relative in
                guard opened == selection, scope == api.profileScope, directory == currentFolder else { return }
                appendComposerText("@" + (relative.contains(where: { $0.isWhitespace }) ? String(reflecting: relative) : relative))
            }
        case .commands:
            GatewayComposerCommandPicker(api: api) { name in
                guard opened == selection, scope == api.profileScope, directory == currentFolder else { return }
                appendComposerText(CatalogLanguage.text("Выполни сохранённую команду агента «\(name)».", "Run the saved agent command ‘\(name)’.", "Виконай збережену команду агента «\(name)»."))
            }
        case .terminal:
            NavigationStack {
                TerminalTabView(codex: api, projectDirectory: directory, embedsNavigation: false)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button { composerTool = nil } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) } } }
            }
        }
    }

    private func appendComposerText(_ text: String) {
        if !draft.isEmpty && draft.last?.isWhitespace != true { draft += " " }
        draft += text + " "
    }

    private var voiceSendAllowed: Bool {
        showingThread && nativeLaunchAllowed && !api.busy && !loading && !loadingPhotoAttachment && !retry
            && !awaitingFinalResponse && !confirmNativeTurn && active.isEmpty
    }

    private func sendVoiceText(_ transcript: String) -> Bool {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard voiceSendAllowed, !text.isEmpty else { return false }
        draft = [draft, text].filter { !$0.isEmpty }.joined(separator: " ")
        if canSend { send() }
        return true
    }

    private func sendVoiceAudio(_ recording: VoiceMessageDraft) -> Bool {
        guard voiceSendAllowed, !recording.data.isEmpty else { return false }
        let item = PromptAttachment(name: recording.filename, mimeType: recording.mimeType, data: recording.data)
        guard !TelegramSessionAttachment.looksLikeSession(name: item.name, data: item.data) else {
            showTelegramSessionWarning = true
            return false
        }
        guard remainingAttachmentSlots > 0, attachmentBytes + item.byteCount <= 20 * 1024 * 1024 else {
            sendIssue = CatalogLanguage.text("Достигнут лимит вложений 20 МБ.", "The 20 MB attachment limit has been reached.", "Досягнуто ліміт вкладень 20 МБ.")
            return false
        }
        documentAttachments.append(item)
        let label = CatalogLanguage.text("Голосовое сообщение", "Voice message", "Голосове повідомлення")
        let transcript = recording.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = transcript.isEmpty
            ? label + "\n" + CatalogLanguage.text("Расшифровка недоступна; модель может не поддерживать аудио.", "Transcript unavailable; the model may not support audio.", "Розшифрування недоступне; модель може не підтримувати аудіо.")
            : label + "\n" + CatalogLanguage.text("Расшифровка:", "Transcript:", "Розшифрування:") + " " + transcript
        draft = [draft, text].filter { !$0.isEmpty }.joined(separator: "\n\n")
        if canSend { send() }
        return true
    }

    private var voiceShortcut: Bool {
        nativeLaunchAllowed && !api.busy && !loading && !loadingPhotoAttachment && !retry
            && !awaitingFinalResponse && !confirmNativeTurn && active.isEmpty && prepared.isEmpty
            && image == nil && movie == nil && filename.isEmpty && documentAttachments.isEmpty
    }

    private var prepared: String {
        [draft.trimmingCharacters(in: .whitespacesAndNewlines), fileText].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    private var canSend: Bool {
        !api.busy && !loading && !awaitingFinalResponse && (!active.isEmpty || (nativeLaunchAllowed && !loadingPhotoAttachment && !api.model.isEmpty && !retry && (!prepared.isEmpty || image != nil || movie != nil || !documentAttachments.isEmpty)))
    }

    private func clearAttachment() {
        attachmentImportToken = UUID()
        loadingPhotoAttachment = false
        image = nil
        movie = nil
        movieFrames = []
        movieReceipt = nil
        mediaUploadProgress = nil
        filename = ""
        fileText = ""
    }

    private func importDocuments(_ urls: [URL]) {
        guard !urls.isEmpty, !loadingPhotoAttachment else { return }
        let threadSelection = selection
        let token = UUID()
        attachmentImportToken = token
        loadingPhotoAttachment = true
        Task { @MainActor in
            defer { if token == attachmentImportToken { loadingPhotoAttachment = false } }
            var errors: [String] = []
            let slots = remainingAttachmentSlots
            if urls.count > slots { errors.append("Не более 20 файлов.") }
            for url in urls.prefix(slots) {
                do {
                    let item = try await Task.detached(priority: .userInitiated) {
                        try ComposerDocumentReader.readAttachment(at: url)
                    }.value
                    guard token == attachmentImportToken, threadSelection == selection else { return }
                    let total = attachmentBytes
                    guard total + item.byteCount <= 20 * 1024 * 1024 else {
                        errors.append("«\(item.name)»: лимит вложений 20 МБ.")
                        continue
                    }
                    documentAttachments.append(item)
                } catch is TelegramSessionWarning {
                    guard token == attachmentImportToken, threadSelection == selection else { return }
                    showTelegramSessionWarning = true
                } catch { errors.append(error.localizedDescription) }
            }
            guard token == attachmentImportToken, threadSelection == selection else { return }
            if !errors.isEmpty { api.error = errors.joined(separator: "\n") }
            if !documentAttachments.isEmpty { focus = true }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty, !loadingPhotoAttachment, !api.busy, remainingAttachmentSlots > 0 else { return false }
        let token = UUID(), threadSelection = selection, scope = api.profileScope
        attachmentImportToken = token
        isDropTargeted = false; isTranscriptDropTargeted = false
        loadingPhotoAttachment = true
        // Start every NSItemProvider load synchronously inside the drop action.
        return ComposerDropReader.load(providers, limit: remainingAttachmentSlots, byteLimit: max(0, 20 * 1024 * 1024 - attachmentBytes)) { results, excess in
            Task { @MainActor in
                defer { if token == attachmentImportToken { loadingPhotoAttachment = false } }
                guard token == attachmentImportToken, threadSelection == selection, scope == api.profileScope else { return }
                var errors: [String] = []
                if excess > 0 { errors.append("Не более 20 вложений.") }
                for result in results {
                    do {
                        let attachment = try result.get()
                        guard token == attachmentImportToken, threadSelection == selection, scope == api.profileScope else { return }
                        if attachment.mimeType.hasPrefix("image/") || attachment.mimeType.hasPrefix("video/") {
                            try await addMedia(attachment, token: token, threadSelection: threadSelection, scope: scope)
                        } else {
                            guard remainingAttachmentSlots > 0, attachmentBytes + attachment.byteCount <= 20 * 1024 * 1024 else {
                                throw GatewayError("Лимит вложений 20 МБ.")
                            }
                            documentAttachments.append(attachment)
                        }
                    } catch is CancellationError { return }
                    catch is TelegramSessionWarning { showTelegramSessionWarning = true }
                    catch { errors.append(error.localizedDescription) }
                }
                guard token == attachmentImportToken, threadSelection == selection, scope == api.profileScope else { return }
                if !errors.isEmpty { api.error = errors.joined(separator: "\n") }
                if nativeMediaCount > 0 || !documentAttachments.isEmpty { focus = true }
            }
        }
    }

    private func importMedia(_ items: [ComposerGalleryItem]) {
        guard !items.isEmpty, !loadingPhotoAttachment, !api.busy, gallerySlots > 0 else { return }
        let token = UUID(), threadSelection = selection, scope = api.profileScope
        let slots = gallerySlots
        attachmentImportToken = token
        loadingPhotoAttachment = true
        Task { @MainActor in
            defer { if token == attachmentImportToken { loadingPhotoAttachment = false } }
            var errors: [String] = []
            if items.count > slots { errors.append("Не более 20 вложений.") }
            for item in items.prefix(slots) {
                do {
                    let attachment = try await ComposerMediaImporter.attachment(from: item)
                    guard token == attachmentImportToken, threadSelection == selection, scope == api.profileScope else { return }
                    try await addMedia(attachment, token: token, threadSelection: threadSelection, scope: scope)
                } catch is CancellationError { return }
                catch { errors.append(error.localizedDescription) }
            }
            guard token == attachmentImportToken, threadSelection == selection, scope == api.profileScope else { return }
            if !errors.isEmpty { api.error = errors.joined(separator: "\n") }
            if nativeMediaCount > 0 || !documentAttachments.isEmpty { focus = true }
        }
    }

    private func importCamera(_ original: UIImage) {
        guard galleryImages, gallerySlots > 0, !loadingPhotoAttachment, !api.busy else { return }
        let token = UUID(), threadSelection = selection, scope = api.profileScope
        attachmentImportToken = token
        loadingPhotoAttachment = true
        Task { @MainActor in
            defer { if token == attachmentImportToken { loadingPhotoAttachment = false } }
            do {
                guard let data = original.jpegData(compressionQuality: 0.85), !data.isEmpty, data.count <= 20 * 1024 * 1024 else {
                    throw GatewayError("Выберите изображение меньшего размера")
                }
                let attachment = PromptAttachment(name: "camera-" + String(UUID().uuidString.prefix(8)) + ".jpg",
                                                  mimeType: "image/jpeg", data: data)
                try await addMedia(attachment, token: token, threadSelection: threadSelection, scope: scope)
                guard token == attachmentImportToken, threadSelection == selection, scope == api.profileScope else { return }
                focus = true
            } catch is CancellationError { return }
            catch { if token == attachmentImportToken, threadSelection == selection, scope == api.profileScope { api.error = error.localizedDescription } }
        }
    }

    private func addMedia(_ attachment: PromptAttachment, token: UUID, threadSelection: UUID, scope: String) async throws {
        func verify() throws {
            try Task.checkCancellation()
            guard token == attachmentImportToken, threadSelection == selection, scope == api.profileScope else { throw CancellationError() }
        }
        try verify()
        guard remainingAttachmentSlots > 0 else { throw GatewayError("Не более 20 вложений.") }
        let route = mediaPolicy.route(mime: attachment.mimeType, nativeSlotOccupied: nativeMediaCount > 0)
        // Preserve the direct vision payload for one photo when supported.
        // Remaining media uses the existing hash-verified project-file transport.
        if route == .nativePhoto,
           let original = UIImage(data: attachment.data),
           let thumbnail = await original.byPreparingThumbnail(ofSize: CGSize(width: 900, height: 900)) {
            try verify()
            for quality in [0.62, 0.45, 0.30, 0.18] {
                if api.supportsImages, let jpg = thumbnail.jpegData(compressionQuality: quality), jpg.count <= 155000,
                   attachmentBytes + jpg.count <= 20 * 1024 * 1024 {
                    image = jpg; filename = "photo.jpg"; fileText = ""
                    return
                }
            }
        }
        if route == .videoWithFrames,
           attachmentBytes + attachment.byteCount <= 20 * 1024 * 1024 {
            let picked = ComposerPickedMovie(data: attachment.data, name: attachment.name, mimeType: attachment.mimeType)
            do {
                let frames = try await picked.agentFrames()
                try verify()
                guard api.supportsVideoAttachments else { throw GatewayError("Видео недоступно на выбранном сервере.") }
                movie = picked; movieFrames = frames; movieReceipt = nil; filename = picked.name; fileText = ""
                return
            } catch is CancellationError { throw CancellationError() }
            catch {
                // The selected video is still a valid file. A failed preview
                // must not prevent attachment on a file-capable backend.
                if !api.supportsFileAttachments { throw error }
            }
        }
        try verify()
        guard api.supportsFileAttachments else {
            if route == .nativePhoto { throw GatewayError("Выберите изображение меньшего размера") }
            throw GatewayError(CatalogLanguage.text("Обновите сервер для отправки медиафайлов.", "Update the server to send media files.", "Оновіть сервер для надсилання медіафайлів."))
        }
        guard attachmentBytes + attachment.byteCount <= 20 * 1024 * 1024 else {
            throw GatewayError(CatalogLanguage.text("Медиа превышает остаток лимита 20 МБ.", "Media exceeds the remaining 20 MB limit.", "Медіа перевищує залишок ліміту 20 МБ."))
        }
        documentAttachments.append(attachment)
    }

    private func open(_ entry: DeskEntry?, at path: String) {
        guard ProjectLayout.isDirectChild(path, root: home), projects.contains(path) else { return }
        resetThread(at: path, entry: entry)
        showingThread = true
    }

    private func resetThread(at path: String, entry: DeskEntry? = nil) {
        voiceNotes.cancel()
        showAttachmentPopup = false
        isDropTargeted = false; isTranscriptDropTargeted = false
        composerTool = nil
        confirmNativeTurn = false
        sendIssue = nil
        unsent[id.isEmpty ? "new." + (draftFolder.isEmpty ? currentFolder : draftFolder) : id] = draft
        folder = path
        draftFolder = path
        id = entry?.id ?? ""
        restoredCanChooseProvider = false
        processHistory = []
        pendingHermesApproval = nil
        submittingHermesApproval = false
        showProcess = false
        showProcessHistory = false
        selectedProcessID = nil
        threadTitle = entry?.title ?? ""
        api.activateThread(id, provider: entry?.provider)
        selection = UUID()
        draft = (unsent[id.isEmpty ? "new." + currentFolder : id] ?? "")
        clearAttachment()
        documentAttachments = []; documentReceipts = [:]
        ipaJob = ""
        ipaPath = ""
        messages = []
        wordLedger = ChatWordLedger()
        wordBaseline = nil
        chatScroll.reset()
        active = ""
        finalReplyCache = DeskFinalReplyCache()
        readReceipt = UUID(); settlingTurn = nil; settlingReads = 0; settlingStarted = nil; settlingAnswerSignature = nil; settlingAnswerHits = 0; finalResponseMissing = false
        resumed = false
        retry = false
        loading = entry != nil
    }

    private func titleKey(_ threadID: String, provider: String? = nil) -> String {
        let scope = [api.serverAddress, api.engineID, provider ?? api.providerID, threadID].joined(separator: "\u{1f}")
        return SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func displayTitle(for key: String, serverName: String, preview: String, provider: String? = nil) -> String {
        if let title = library.contextualTitles?[titleKey(key, provider: provider)], !title.isEmpty {
            return title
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
            if threadTitle != current { threadTitle = current }
            return
        }
        var openingQuestion: String?
        var openingAnswer: String?
        var resolvedTitle: String?
        let nativeName = thread["name"] as? String
        let nativePreview = thread["preview"] as? String
        for turn in turns {
            guard ["completed", "finished", "success"].contains(turn["status"] as? String ?? ""),
                  turn["error"] == nil || turn["error"] is NSNull,
                  let items = turn["items"] as? [CodexJSON],
                  let user = items.first(where: { $0["type"] as? String == "userMessage" }),
                  let parts = user["content"] as? [CodexJSON] else { continue }
            let reply = items.compactMap { item -> String? in
                guard item["type"] as? String == "agentMessage" else { return nil }
                return item["text"] as? String
            }.joined(separator: "\n")
            let answer = ConfirmedToolRequest.stripping(XtoolChatRequest.stripping(from: reply))
            guard !ChatContextTitle.stripping(from: answer).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            // Attachment-only turns carry no UI-language placeholder.
            // The title model falls back to the real assistant response.
            let question = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            if openingQuestion == nil {
                openingQuestion = question
                openingAnswer = answer
            }
            if let title = ChatContextTitle.make(question: openingQuestion ?? question, answer: answer,
                                                 completed: true, nativeTitle: nativeName, nativePreview: nativePreview,
                                                 openingAnswer: openingAnswer, preserveNativeTitle: titles[index] == nil),
               ChatContextTitle.isNativeTitle(title, preview: nativePreview,
                                                question: openingQuestion ?? question, answer: openingAnswer ?? answer) {
                resolvedTitle = title
                break
            }
        }
        guard let title = resolvedTitle else {
            let next = displayTitle(for: key, serverName: nativeName ?? "", preview: nativePreview ?? "")
            if threadTitle != next { threadTitle = next }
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
            if api.projectsEnabled {
                nextFolders = try await api.projectDirectories()
            }
            guard !Task.isCancelled, (api.multiProviderSupported || provider == api.providerID), listRefreshID == request else { return }
            if api.multiProviderSupported, let unavailable = result["unavailableProviders"] as? [String], !unavailable.isEmpty {
                let next = newRecent + recent.filter { entry in
                    entry.provider.map { unavailable.contains($0) } ?? false
                }
                if recent != next { recent = next }
            } else if recent != newRecent { recent = newRecent }
            let orderedFolders = ProjectLayout.ordered(nextFolders, root: home)
            if folders != orderedFolders { folders = orderedFolders }
            if !folders.contains(folder) { folder = folders.first ?? "" }
        } catch { if !Task.isCancelled, listRefreshID == request { api.error = L10n.error(error) } }
    }

    private func reload(quiet: Bool = false) async {
        let key = id
        let opening = selection
        let scope = readScope
        let receipt = UUID()
        readReceipt = receipt
        func current() -> Bool { !Task.isCancelled && key == id && opening == selection && scope == readScope && receipt == readReceipt }
        do {
            try await read()
            if current(), retry { retry = false }
        } catch {
            if current() {
                if !retry { retry = true }
                if !quiet { api.error = L10n.error(error) }
            }
        }
        if current(), loading { loading = false }
    }

    private func send(confirmedNative: Bool = false) {
        sendIssue = nil
        guard nativeLaunchAllowed else {
            sendIssue = CatalogLanguage.text("Проверьте режим доступа в «…».", "Check agent access in ….", "Перевірте режим доступу в «…».")
            return
        }
        if api.nativeAccessRequired {
            guard api.nativeToolsAvailable else {
                sendIssue = CatalogLanguage.text("Разрешите нативные запуски выбранного движка на сервере.", "Enable native launches for this engine on the server.", "Дозвольте нативні запуски вибраного рушія на сервері.")
                return
            }
            guard confirmedNative || !needsNativeLaunchConfirmation else { focus = false; confirmNativeTurn = true; return }
        }
        let pickedDocuments = documentAttachments
        var legacyDocuments: [String] = []
        if !api.supportsFileAttachments {
            var bytes = 0
            for item in pickedDocuments {
                bytes += item.byteCount
                guard bytes <= 48000, let text = String(data: item.data, encoding: .utf8), !text.contains("\0") else {
                    sendIssue = CatalogLanguage.text("Обновите сервер для отправки любых файлов.", "Update the server to send arbitrary files.", "Оновіть сервер для надсилання будь-яких файлів.")
                    return
                }
                legacyDocuments.append("Файл " + item.name + "\n" + text)
            }
        }
        let text = prepared
        let original = draft
        let wasNew = id.isEmpty
        guard image == nil || api.supportsImages else {
            sendIssue = CatalogLanguage.text("Прикрепите фото заново на выбранном движке.", "Reattach the photo on the selected engine.", "Прикріпіть фото знову на вибраному рушії.")
            return
        }
        let jpg = api.supportsImages ? image : nil
        let pickedMovie = movie
        let frames = movieFrames
        let pickedToken = attachmentImportToken
        let directory = currentFolder
        guard projects.contains(directory), ProjectLayout.isDirectChild(directory, root: home) else {
            sendIssue = L10n.text("Нет проекта")
            return
        }
        if pickedMovie != nil && !api.supportsVideoAttachments {
            sendIssue = CatalogLanguage.text("Обновите сервер для отправки видео.", "Update the server to send video.", "Оновіть сервер для надсилання відео.")
            return
        }
        let policy = api.nativeAccessRequired ? nativeMode.policy : (readOnly ? "readOnly" : "workspaceWrite")
        let model = api.model
        let effort = api.effort
        let fast = api.supportsFast ? (api.fast ? "fast" : "default") : nil
        guard !model.isEmpty, api.visibleIDs.contains(model) else {
            sendIssue = "Включите хотя бы одну доступную модель."
            return
        }
        guard !api.busy, !loadingPhotoAttachment, active.isEmpty else { return }
        let opening = selection
        let roleAuthScope = api.nativeAuthScope
        // Freeze the selected models with the rest of the composer snapshot.
        let selectedEnsembleRoles = api.engineID == "ensemble"
            ? api.ensembleRoleSelections(chat: wasNew ? opening.uuidString : id, team: model) : [:]
        if !selectedEnsembleRoles.isEmpty {
            guard let team = api.catalog(for: api.engineID).first(where: { ($0["model"] as? String) == model }),
                  let members = team["openedEnsembleMembers"] as? [String], members.count == 2,
                  selectedEnsembleRoles.allSatisfy({ role, selected in
                      api.ensembleRoleModelVisible(selected, role: role, program: members[role == "main" ? 0 : 1])
                  }) else {
                sendIssue = CatalogLanguage.text("Выбранная модель скрыта. Выберите другую в «…» или сбросьте выбор.", "A selected model is hidden. Choose another in the chat menu or clear selection.", "Вибрану модель приховано. Оберіть іншу в меню чату або скиньте вибір.")
                return
            }
        }
        readReceipt = UUID(); settlingTurn = nil; settlingReads = 0; settlingStarted = nil; settlingAnswerSignature = nil; settlingAnswerHits = 0; finalResponseMissing = false
        let pickedVoice = pickedDocuments.first(where: DeskVoiceReference.isVoice)
        let optimisticText = ([text] + pickedDocuments.filter { $0.id != pickedVoice?.id }.map { "📎 " + $0.name }).filter { !$0.isEmpty }.joined(separator: "\n") + (jpg == nil ? "" : "\n📷 " + L10n.text("Фото"))
        let optimisticID = "pending:" + UUID().uuidString
        let draftKey = wasNew ? "new." + directory : id
        // Commit the composer locally before any thread or upload request.
        // The request owns its snapshot, not the live text field.
        draft = ""
        unsent.removeValue(forKey: draftKey)
        focus = false
        wordLedger = ChatWordLedger()
        wordBaseline = Set(messages.map(\.id))
        chatScroll.follow()
        // The user's first message must be visible immediately, even while
        // the gateway creates the thread or waits for turn/start.
        messages.append(DeskMessage(id: optimisticID, kind: .user, text: optimisticText,
                                    moviePoster: pickedMovie == nil ? nil : frames.first, voiceData: pickedVoice?.data))
        api.run {
            var submitted = false
            var recoveryKey = draftKey
            defer {
                if opening == selection { mediaUploadProgress = nil }
                if !submitted {
                    // Never erase new typing or leak a failed draft into
                    // another chat if the user navigates away during send.
                    if opening == selection {
                        messages.removeAll { $0.id == optimisticID }
                        draft = [original, draft].filter { !$0.isEmpty }.joined(separator: "\n\n")
                    } else if !original.isEmpty {
                        unsent[recoveryKey] = [original, unsent[recoveryKey] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
                    }
                }

            }
            do {
                if !resumed {
                    var options: CodexJSON = ["cwd":directory, "model":model]
                    if !id.isEmpty { options["threadId"] = id }
                    let response = try await api.call(id.isEmpty ? "thread/start" : "thread/resume", options)
                    guard let thread = response["thread"] as? CodexJSON, let key = thread["id"] as? String
                    else { throw GatewayError("Не удалось открыть чат") }
                    guard opening == selection else { return }
                    resumed = true
                    if wasNew {
                        api.migrateEGMReviewer(from: opening.uuidString, to: key)
                        api.migrateEnsembleRoleSelections(from: opening.uuidString, to: key, team: model)
                    }
                    id = key
                    recoveryKey = key
                    if wasNew { markNewTitle(key) }
                    api.bindThread(key)
                }
                var reference: DeskMovieReference?
                if let pickedMovie {
                    guard opening == selection, pickedToken == attachmentImportToken else { return }
                    if let receipt = movieReceipt {
                        reference = receipt
                    } else {
                        mediaUploadProgress = 0
                        let receipt = try await api.uploadChatMovie(data: pickedMovie.data, ext: pickedMovie.fileExtension,
                                                                   frames: frames, directory: directory,
                                                                   stillSelected: { opening == selection && pickedToken == attachmentImportToken && currentFolder == directory },
                                                                   progress: { sent, total in mediaUploadProgress = Double(sent) / Double(total) })
                        guard opening == selection, pickedToken == attachmentImportToken else { return }
                        let uploaded = DeskMovieReference(id: receipt.id, ext: pickedMovie.fileExtension, frameCount: receipt.frameCount)
                        reference = uploaded
                        movieReceipt = uploaded
                    }
                }
                var documentInstructions = legacyDocuments
                var voiceReference: DeskVoiceReference?
                if api.supportsFileAttachments {
                    let total = max(1, pickedDocuments.reduce(0) { $0 + $1.byteCount })
                    var prior = 0
                    for file in pickedDocuments {
                        guard opening == selection, pickedToken == attachmentImportToken, currentFolder == directory else { return }
                        let path: String
                        if let receipt = documentReceipts[file.id] { path = receipt }
                        else {
                            mediaUploadProgress = Double(prior) / Double(total)
                            path = try await api.uploadChatAttachment(file, directory: directory,
                                stillSelected: { opening == selection && pickedToken == attachmentImportToken && currentFolder == directory },
                                progress: { sent, _ in mediaUploadProgress = Double(prior + sent) / Double(total) })
                            guard opening == selection, pickedToken == attachmentImportToken else { return }
                            documentReceipts[file.id] = path
                        }
                        prior += file.byteCount
                        if file.id == pickedVoice?.id, let reference = DeskVoiceReference(path: path, data: file.data) {
                            voiceReference = reference
                            documentInstructions.append(reference.instruction)
                            continue
                        }
                        documentInstructions.append("User attached a file in the project: " + String(reflecting: directory + "/" + path))
                        if file.mimeType.hasPrefix("image/") || file.mimeType.hasPrefix("video/") {
                            documentInstructions.append("This is a user-selected media file. Use available file/vision tools when appropriate, and say if visual interpretation is unavailable.")
                        }
                    }
                }
                if let reference, !api.supportsImages {
                    documentInstructions.append("Video files and frames are in: " + String(reflecting: directory + "/OpenedChatMedia/" + reference.id))
                }
                let prompt = ([text, reference?.instruction ?? ""] + documentInstructions).filter { !$0.isEmpty }.joined(separator: "\n\n")
                var input: [CodexJSON] = []
                if !prompt.isEmpty { input.append(["type":"text","text":prompt,"text_elements":[String]()]) }
                if let jpg { input.append(["type":"image","url":"data:image/jpeg;base64," + jpg.base64EncodedString()]) }
                var params: CodexJSON = ["threadId":id,"model":model,"input":input,
                                          "cwd":directory,"sandboxPolicy":["type":policy]]
                if !selectedEnsembleRoles.isEmpty {
                    // The selected models are exact, not advisory. Recheck the
                    // current signed gateway before the turn can reach an old adapter.
                    try await api.confirmEnsembleRoleLaunch(team: model, selections: selectedEnsembleRoles, expectedScope: roleAuthScope)
                    guard opening == selection, api.nativeAuthScope == roleAuthScope else { throw CancellationError() }
                    params["openedRoleModels"] = selectedEnsembleRoles
                }
                if !effort.isEmpty { params["effort"] = effort }
                if let fast { params["serviceTierForTurn"] = fast }
                guard try JSONSerialization.data(withJSONObject: params).count < 255000 else {
                    throw GatewayError("Сократите сообщение или уменьшите вложение")
                }
                let result = try await api.call("turn/start", params)
                guard let turn = result["turn"] as? CodexJSON, let key = turn["id"] as? String
                else { throw GatewayError("Нет идентификатора ответа") }
                submitted = true
                guard opening == selection else { return }
                restoredCanChooseProvider = false
                active = key
                submittedModelSnapshots[id + ":" + key] = model
                let pending = ProcessHistory.codex(sessionID: id, turns: [["id": key, "status": "inProgress"]])
                processHistory = ProcessHistory.merge(old: processHistory, fresh: pending)
                // Convert the temporary echo to the active turn identity.
                // Keep it until the authoritative history includes the user item.
                if let index = messages.firstIndex(where: { $0.id == optimisticID }) {
                    messages[index] = DeskMessage(id: key + ":optimistic", kind: .user, text: optimisticText,
                                                  movie: reference, moviePoster: pickedMovie == nil ? nil : frames.first,
                                                  voice: voiceReference, voiceData: pickedVoice?.data)
                }
                clearAttachment()
                documentAttachments = []; documentReceipts = [:]
            } catch {
                if opening == selection, api.nativeAuthScope == roleAuthScope, !(error is CancellationError) {
                    sendIssue = L10n.error(error)
                }
                throw error
            }
        }
    }

    private func read() async throws {
        let expected = id
        let opening = selection
        let receipt = readReceipt
        let scope = readScope
        let sentActive = active
        let result = try await api.call("thread/read", ["threadId": id, "includeTurns": true])
        try Task.checkCancellation()
        guard expected == id, opening == selection, scope == readScope, receipt == readReceipt, sentActive == active else { return }
        guard let thread = result["thread"] as? CodexJSON, let rawTurns = thread["turns"] as? [CodexJSON]
        else { throw GatewayError("История недоступна") }
        if !sentActive.isEmpty && rawTurns.last?["id"] as? String != sentActive { return }
        let cacheScope = scope + "|" + expected
        func cleanEnsembleFeed(_ turns: [CodexJSON]) -> [CodexJSON] {
            guard api.engineID == "ensemble" else { return turns }
            return turns.map { turn in
                var clean = turn
                if let items = turn["items"] as? [CodexJSON] {
                    clean["items"] = items.filter { item in
                        guard item["type"] as? String == "agentMessage" else { return true }
                        return item["openedMember"] as? String != "ensemble"
                            && (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) != "<<COLLAB_DONE>>"
                    }
                }
                return clean
            }
        }
        let turns = cleanEnsembleFeed(finalReplyCache.reconciled(cleanEnsembleFeed(rawTurns), scope: cacheScope))
        let restoredCanChoose = thread["openedRestored"] as? Bool == true && thread["openedContinuationStarted"] as? Bool != true
        if restoredCanChooseProvider != restoredCanChoose { restoredCanChooseProvider = restoredCanChoose }
        updateContextualTitle(for: expected, turns: turns, thread: thread)
        var history: [DeskMessage] = []
        let browsers = (result["openedBrowsers"] as? [CodexJSON] ?? []).compactMap { SteelBrowserSession($0) }
        func turnStart(_ turn: CodexJSON) -> Double? {
            guard let value = (turn["startedAt"] ?? turn["createdAt"]) as? NSNumber else { return nil }
            return value.doubleValue > 100_000_000_000 ? value.doubleValue : value.doubleValue * 1000
        }
        func isBrowserItem(_ item: CodexJSON) -> Bool {
            let kind = item["type"] as? String ?? ""
            guard ["dynamicToolCall", "mcpToolCall", "toolCall"].contains(kind) else { return false }
            let name = item["tool"] as? String ?? item["name"] as? String ?? ""
            return SteelBrowserActivity.isTool(name)
        }
        func browserArguments(_ item: CodexJSON) -> CodexJSON {
            if let args = item["arguments"] as? CodexJSON { return args }
            if let text = item["arguments"] as? String, text.utf8.count < 20000,
               let args = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? CodexJSON { return args }
            return [:]
        }
        func browserResult(_ item: CodexJSON) -> SteelBrowserSession? {
            for key in ["result", "contentItems", "output"] {
                guard let value = item[key] else { continue }
                if let text = value as? String, let session = SteelBrowserSession.parse(.string(text)) { return session }
                guard JSONSerialization.isValidJSONObject(value),
                      let bytes = try? JSONSerialization.data(withJSONObject: value),
                      bytes.count < 50000,
                      let parsed = try? JSONDecoder().decode(JSONValue.self, from: bytes),
                      let session = SteelBrowserSession.parse(parsed) else { continue }
                return session
            }
            return nil
        }
        // Historical tool results and current server records describe actual
        // Steel sessions, independent of turns or tabs. Merge metadata first,
        // with ended/expired status sticky even across stale live results.
        let grouping = SteelBrowserGrouping()
        func evidence(_ item: CodexJSON) -> (String?, SteelBrowserSession?) {
            let result = browserResult(item)
            let supplied = SteelBrowserGrouping.canonicalSession(browserArguments(item)["sessionId"] as? String)
            let actual = SteelBrowserGrouping.canonicalSession(result?.id)
            if let supplied, let actual, supplied != actual { return (supplied, nil) }
            return (supplied ?? actual, result)
        }
        var bestSessions: [String: SteelBrowserSession] = [:]
        func mergeSession(_ session: SteelBrowserSession) {
            guard let key = SteelBrowserGrouping.canonicalSession(session.id) else { return }
            let prior = bestSessions[key]
            if SteelBrowserGrouping.mayReplace(previousStatus: prior?.status, previousExpiry: prior?.expiresAt,
                                               incomingStatus: session.status) {
                bestSessions[key] = session
            }
        }
        var referencedSessions = Set<String>()
        var stepStatuses: [String: ChatIntegrationStatus] = [:]
        for turn in turns {
            for item in (turn["items"] as? [CodexJSON] ?? []) where isBrowserItem(item) {
                let (reference, result) = evidence(item)
                if let reference {
                    referencedSessions.insert(reference)
                    stepStatuses[reference] = SteelBrowserActivity.toolStatus(item["status"] as? String)
                }
                if let result { mergeSession(result) }
            }
        }
        for browser in browsers { mergeSession(browser) }

        // A record without a tool reference still gets a card at its recorded
        // creation time. This covers gateways that omit browser tool history.
        var recordsByTurn: [Int: [SteelBrowserSession]] = [:]
        let lastBrowserTurn = turns.indices.last { index in
            (turns[index]["items"] as? [CodexJSON] ?? []).contains(where: isBrowserItem)
        }
        for browser in bestSessions.values where !referencedSessions.contains(SteelBrowserGrouping.canonicalSession(browser.id) ?? "") {
            let index = turns.indices.last { index in
                turnStart(turns[index]).map { $0 <= browser.createdAt } ?? false
            } ?? lastBrowserTurn ?? turns.indices.last
            if let index { recordsByTurn[index, default: []].append(browser) }
        }
        var shownGroups = Set<String>()
        func appendBrowser(reference: String?, turnKey: String, status: ChatIntegrationStatus,
                           pendingOperation: String? = nil) {
            let groupID = grouping.group(for: turnKey, session: reference, pendingOperation: pendingOperation)
            guard shownGroups.insert(groupID).inserted else { return }
            let key = SteelBrowserGrouping.canonicalSession(reference)
            let activity = SteelBrowserActivity(id: groupID, session: key.flatMap { bestSessions[$0] },
                                                status: key.flatMap { stepStatuses[$0] } ?? status)
            history.append(DeskMessage(id: activity.id, kind: .browser, text: "", browser: activity))
        }
        for (turnIndex, turn) in turns.enumerated() {
            let turnKey = turn["id"] as? String ?? String(turnIndex)
            let items = turn["items"] as? [CodexJSON] ?? []
            let browserItems = items.filter(isBrowserItem)
            let records = (recordsByTurn[turnIndex] ?? []).sorted {
                $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
            }
            let knownInTurn = browserItems.contains { evidence($0).0 != nil } || !records.isEmpty
            // Some gateways expose assistant output before the user item is
            // returned by thread/read. Retain the echo above the answer.
            if !items.contains(where: { $0["type"] as? String == "userMessage" }),
               let echo = messages.first(where: { $0.id == turnKey + ":optimistic" }) {
                history.append(echo)
            }
            for (itemIndex, item) in items.enumerated() {
                let messageKey = item["id"] as? String ?? turnKey + ":" + String(itemIndex)
                if isBrowserItem(item) {
                    let reference = evidence(item).0
                    let status = SteelBrowserActivity.toolStatus(item["status"] as? String)
                    let pendingStart = reference == nil && browserArguments(item)["action"] as? String == "start"
                        && (status == .running || status == .checking)
                    if let reference {
                        appendBrowser(reference: reference, turnKey: turnKey, status: status)
                    } else if pendingStart && !records.contains(where: { $0.live }) {
                        appendBrowser(reference: nil, turnKey: turnKey, status: status, pendingOperation: messageKey)
                    } else if !knownInTurn {
                        appendBrowser(reference: nil, turnKey: turnKey, status: status)
                    }
                    continue
                }
                switch item["type"] as? String {
                case "userMessage":
                    let content = item["content"] as? [CodexJSON] ?? []
                    let raw = content.compactMap { ($0["text"] as? String) ?? ($0["type"] as? String == "image" ? "📷 " + L10n.text("Фото") : nil) }.joined(separator: "\n")
                    let parsed = DeskMovieReference.extract(raw)
                    let voice = DeskVoiceReference.extract(parsed.text)
                    let poster = parsed.movie.flatMap { reference in messages.first(where: { $0.movie?.id == reference.id })?.moviePoster }
                    let audio = voice.voice.flatMap { reference in
                        messages.first(where: { $0.voice == reference })?.voiceData
                    }
                    history.append(DeskMessage(id: messageKey, kind: .user, text: voice.text,
                                               movie: parsed.movie, moviePoster: poster, voice: voice.voice, voiceData: audio))
                case "agentMessage":
                    history.append(DeskMessage(id: messageKey, kind: .assistant, text: ChatContextTitle.stripping(from: item["text"] as? String ?? ""),
                        modelLabel: MessageModelLabel.desk(engineID: api.engineID, engine: api.engineName, turn: turn, item: item,
                            requested: submittedModelSnapshots[expected + ":" + turnKey]),
                        complete: ["completed", "finished", "success"].contains(turn["status"] as? String ?? "")))
                case "commandExecution":
                    history.append(DeskMessage(id: messageKey, kind: .command, text: item["command"] as? String ?? ""))
                case "dynamicToolCall":
                    let tool = item["tool"] as? String ?? ""
                    let label: String
                    let symbol: String
                    switch tool {
                    case "opened_generate_image": label = L10n.text("Генерация изображения"); symbol = "photo.badge.plus"
                    case "opened_web_search", "opened_research_search": label = L10n.text("Поиск в интернете"); symbol = "magnifyingglass"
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
            for record in records {
                appendBrowser(reference: record.id, turnKey: turnKey, status: .complete)
            }
            if let failure = turn["error"] as? CodexJSON, let message = failure["message"] as? String {
                history.append(DeskMessage(id: turnKey + ":error", kind: .error, text: message,
                    modelLabel: MessageModelLabel.desk(engineID: api.engineID, engine: api.engineName, turn: turn,
                        requested: submittedModelSnapshots[expected + ":" + turnKey])))
            }
        }
        if turns.isEmpty {
            for record in bestSessions.values.sorted(by: {
                $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
            }) {
                appendBrowser(reference: record.id, turnKey: "initial", status: .complete)
            }
        }
        if !active.isEmpty && turns.last?["id"] as? String != active { return }
        // Ensemble publishes complete snapshots; display them independently
        // of the serial archive/trace queue. Other engines keep existing pacing.
        if api.engineID == "ensemble" {
            guard !Task.isCancelled, expected == id, opening == selection, scope == readScope,
                  receipt == readReceipt, sentActive == active else { return }
            finalReplyCache.remember(turns, scope: cacheScope)
            if retry { retry = false }
            if loading { loading = false }
            if messages != history { messages = history }
        }
        let fresh = await ProcessHistory.codexQueued(sessionID: expected, turns: turns)
        guard !Task.isCancelled, expected == id, opening == selection, scope == readScope,
              receipt == readReceipt, sentActive == active else { return }
        finalReplyCache.remember(turns, scope: cacheScope)
        if retry { retry = false }
        if loading { loading = false }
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
        let latest = turns.last
        let latestID = latest?["id"] as? String ?? ""
        let latestStatus = latest?["status"] as? String ?? ""
        let rawLatest = rawTurns.last
        let latestItems = rawLatest?["items"] as? [CodexJSON] ?? []
        let rawTerminal = ["completed", "finished", "success"].contains(rawLatest?["status"] as? String ?? "")
        let success = ["completed", "finished", "success"].contains(latestStatus)
        let finalPending = latest?["openedFinalPending"] as? Bool == true
        let running = ["inProgress", "running", "pending", "queued", "stopping"].contains(latestStatus)
        let visibleAnswer = latestItems.last(where: { item in
            item["type"] as? String == "agentMessage" && !ChatContextTitle.stripping(from: item["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })?["text"] as? String ?? ""
        let mergedAnswer = (latest?["items"] as? [CodexJSON])?.last(where: { item in
            item["type"] as? String == "agentMessage" && !(item["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })?["text"] as? String ?? ""
        let confirmedAnswer = !visibleAnswer.isEmpty && mergedAnswer.hasPrefix(visibleAnswer) ? mergedAnswer : visibleAnswer
        let answer = rawTerminal ? confirmedAnswer : ""
        let hasUser = latestItems.contains { $0["type"] as? String == "userMessage" }
        if api.engineID == "hermes", let latest = turns.last,
           latest["status"] as? String == "inProgress", let turn = latest["id"] as? String,
           let approval = latest["openedApproval"] as? CodexJSON, let message = approval["message"] as? String {
            let next = HermesPendingApproval(turnID: turn, requestID: approval["requestID"] as? String ?? "",
                message: message, canApprove: approval["canApprove"] as? Bool == true, canDeny: approval["canDeny"] as? Bool == true)
            if pendingHermesApproval != next { pendingHermesApproval = next }
        } else if pendingHermesApproval != nil { pendingHermesApproval = nil }
        // Do not stop polling just because terminal status arrived ahead of
        // the visible assistant result. Confirm two more snapshots if present;
        // allow delayed output a bounded window without replaying the prompt.
        if success, !latestID.isEmpty, (wasRunning || finalPending || (answer.isEmpty && hasUser && !finalResponseMissing)) {
            if settlingTurn != latestID {
                settlingTurn = latestID; settlingReads = 0; settlingStarted = Date()
                settlingAnswerSignature = nil; settlingAnswerHits = 0
            }
            settlingReads += 1
            if answer.isEmpty {
                settlingAnswerSignature = nil; settlingAnswerHits = 0
            } else {
                let signature = SHA256.hash(data: Data(answer.utf8)).map { String(format: "%02x", $0) }.joined()
                if settlingAnswerSignature == signature { settlingAnswerHits += 1 }
                else { settlingAnswerSignature = signature; settlingAnswerHits = 1 }
            }
            let elapsed = Date().timeIntervalSince(settlingStarted ?? Date())
            if elapsed < 45 && settlingReads < 65 && (finalPending || settlingAnswerHits < 2) {
                if active != latestID { active = latestID }
                if finalResponseMissing { finalResponseMissing = false }
                return
            }
        }
        let missing = success && answer.isEmpty && (!latestID.isEmpty && (hasUser || wasRunning || finalResponseMissing))
        if finalResponseMissing != missing { finalResponseMissing = missing }
        if settlingTurn != nil { settlingTurn = nil }
        settlingReads = 0; settlingStarted = nil; settlingAnswerSignature = nil; settlingAnswerHits = 0
        let nextActive = running ? latestID : ""
        if active != nextActive { active = nextActive }
        if wasRunning && active.isEmpty {
            Task { await api.loadLimits(force: true) }

        }
    }
}
