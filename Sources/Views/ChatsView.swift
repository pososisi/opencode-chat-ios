import Combine
import SwiftUI

enum ProjectRoute: Hashable {
    case project(Project)
    case session(SessionInfo)
    case sessionWithFile(SessionInfo, PromptAttachment)
}

// One native sort submenu shared by all engines. Filtering is independent of ordering.
extension WorkspaceChatSort {
    var title: String {
        switch self {
        case .activity: return CatalogLanguage.text("По последней активности", "Last activity", "За останньою активністю")
        case .newest: return CatalogLanguage.text("Сначала новые", "Newest first", "Спочатку нові")
        case .oldest: return CatalogLanguage.text("Сначала старые", "Oldest first", "Спочатку старі")
        case .alphabetical: return CatalogLanguage.text("По названию", "By name", "За назвою")
        }
    }
    var symbol: String {
        switch self {
        case .activity: return "clock.arrow.circlepath"
        case .newest: return "calendar.badge.plus"
        case .oldest: return "calendar"
        case .alphabetical: return "textformat.abc"
        }
    }
}

@MainActor
struct WorkspaceChatSortMenu {
    @Binding var sort: WorkspaceChatSort
    @Binding var pinnedOnly: Bool

    func append(to tree: inout NativeMenuTree) {
        tree.submenu(CatalogLanguage.text("Сортировка", "Sort", "Сортування"), symbol: "arrow.up.arrow.down") { child in
            child.section(CatalogLanguage.text("Порядок чатов", "Chat order", "Порядок чатів")) { section in
                for option in WorkspaceChatSort.allCases {
                    section.item("sort." + option.rawValue, option.title, symbol: option.symbol, checked: sort == option) {
                        sort = option
                    }
                }
            }
            child.section { section in
                section.item("sort.pinned", CatalogLanguage.text("Только закреплённые", "Pinned only", "Лише закріплені"),
                             symbol: "pin", checked: pinnedOnly) { pinnedOnly.toggle() }
            }
        }
    }
}

struct WorkspaceNoPinnedChats: View {
    let clear: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "pin.slash").font(.largeTitle).foregroundStyle(.secondary)
            Text(verbatim: CatalogLanguage.text("Нет закреплённых чатов", "No pinned chats", "Немає закріплених чатів")).font(.headline)
            Button(action: clear) {
                Label(CatalogLanguage.text("Показать все чаты", "Show all chats", "Показати всі чати"), systemImage: "bubble.left.and.bubble.right")
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(AppTheme.accent)
        }.frame(maxWidth: .infinity).padding(.vertical, 24).listRowBackground(Color.clear)
    }
}

struct ChatsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chatPrint = WorkspaceChatPrintState()
    @EnvironmentObject private var store: AppStore
    private let github = GitHubStore.shared
    private let codemagic = CodemagicStore.shared
    @ObservedObject private var integrationMenuState = ProjectIntegrationMenuState.shared
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var engines = EngineRegistry.shared

    @StateObject private var projectBookMenu = ChatProjectBookMenuState()
    @State private var projectIntegration: ProjectIntegrationDestination?
    @State private var showModels = false
    @State private var projectsExpanded = false
    @State private var pendingProjectCreation = false
    @State private var refreshing = false
    @State private var showNewProject = false
    @State private var confirmDeleteProject = false
    @State private var pendingChatDeletion: SessionInfo?
    @State private var confirmChatDeletion = false
    @State private var deleteSummary: String?
    @State private var pinnedOnly = false
    @State private var listOrder = WorkspaceChatListOrderCache<SessionInfo>()
    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey("openedchat.chat.sort") ?? "openedchat.chat.sort") private var chatSort: WorkspaceChatSort = .activity
    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey("openedchat.chat.pins") ?? "openedchat.chat.pins") private var pinnedSessionData = Data()

    private var pinnedIDs: Set<String> { listOrder.pins(from: pinnedSessionData) }
    private func togglePin(_ id: String) {
        var pins = pinnedIDs
        if pins.contains(id) { pins.remove(id) } else { pins.insert(id) }
        if let data = try? JSONEncoder().encode(pins) { pinnedSessionData = data }
    }

    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey("openedchat.selected.project") ?? "openedchat.selected.project") private var selectedProjectID = ""

    private var visibleProjects: [Project] {
        store.visibleProjects
    }

    private var selectedProject: Project? {
        if let match = visibleProjects.first(where: { $0.id == selectedProjectID }) {
            return match
        }
        return visibleProjects.first
    }

    private var sessions: [SessionInfo] {
        guard let selectedProject else { return [] }
        return store.sessionsByProject[selectedProject.id] ?? []
    }

    private var visibleSessions: [SessionInfo] {
        listOrder.ordered(sessions, scope: store.menuReceiptScope + "|" + (selectedProject?.scopedID ?? ""),
                          language: AppLanguage.current.code, sort: chatSort, pinned: pinnedIDs, pinnedOnly: pinnedOnly,
                          id: { $0.id }, title: { $0.displayTitle }, created: { $0.createdAt }, updated: { $0.updatedAt })
    }
    private var canRevealChats: Bool { engines.wakeStatus == .idle && !visibleSessions.isEmpty }

    private var printRows: [WorkspaceChatPrintItem] {
        let pins = pinnedIDs
        let repo = gitRepo
        return visibleSessions.prefix(12).map { session in
            WorkspaceChatPrintItem(id: session.id, title: session.displayTitle,
                                   reference: "ses_" + String(session.id.suffix(4)),
                                   updated: session.createdAt ?? session.updatedAt, gitRepo: repo, pinned: pins.contains(session.id))
        }
    }

    private var gitRepo: String? {
        integrationMenuState.snapshot.repo(for: selectedProject)
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack(path: $router.chatsPath) {
            chatsList
            .modifier(projectBookControls)
            .scrollDisabled(canRevealChats && !chatPrint.displaysRows(reduceMotion: reduceMotion))
            .modifier(WorkspaceChatPrintOverlay(state: $chatPrint))
            .onChange(of: visibleSessions.prefix(12).map(\.id)) { _ in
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
            .task(id: canRevealChats) {
                await revealChats()
            }
            .task {
                await bootstrap()
            }
            .task(id: selectedProject?.id) { await loadSelected() }
            .onChange(of: store.projects) { _ in
                if !refreshing { ensureSelection() }
            }
            .onReceive(router.$pendingChat.compactMap { $0 }) { pending in
                selectedProjectID = pending.project.id
                router.chatsPath = [.sessionWithFile(store.draftSession(project: pending.project), pending.attachment)]
                router.pendingChat = nil
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button {
                        newChat()
                    } label: {
                        Image(systemName: "plus.bubble").accentActionForeground()
                    }
                    .disabled(selectedProject == nil)
                    .accessibilityLabel("Новый чат")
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
            .navigationDestination(for: ProjectRoute.self) { route in
                switch route {
                case .project(let project):
                    ProjectDetailView(project: project, path: $router.chatsPath)
                case .session(let session):
                    ChatView(session: session)
                case .sessionWithFile(let session, let attachment):
                    ChatView(session: session, initialAttachments: [attachment])
                }
            }
            .sheet(isPresented: $showModels) {
                if store.isOpenCodeFree { NavigationStack { OmniRouteProviderListView(showsCloseButton: true) } }
                else { ModelsView(showsCloseButton: true).environmentObject(store) }
            }
            .sheet(item: $projectIntegration) { destination in
                ProjectIntegrationSheet(destination: destination, syncOpenCodeInstructions: true)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showNewProject) {
                NewProjectView(loadRoot: { try await store.openCodeProjectsRoot() },
                               currentScope: { store.menuReceiptScope },
                               createFolder: { root, name, scope in
                    try await store.createFreshProject(root: root, name: name, expectedScope: scope)
                }, onPick: { created, scope in
                    guard store.menuReceiptScope == scope else { return }
                    showNewProject = false
                    createProject(at: created.path, expectedScope: scope)
                })
            }
            .confirmationDialog("Удалить чат", isPresented: $confirmChatDeletion, titleVisibility: .visible, presenting: pendingChatDeletion) { session in
                Button("Удалить чат", role: .destructive) {
                    pendingChatDeletion = nil
                    delete(session)
                }
                Button("Отмена", role: .cancel) { pendingChatDeletion = nil }
            } message: { session in
                Text(session.displayTitle)
            }
            .alert(
                deleteTitle,
                isPresented: $confirmDeleteProject
            ) {
                Button("Удалить \(sessions.count) чатов", role: .destructive) {
                    deleteProjectChats()
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Проект останется в OpenCode. Будут удалены только чаты выбранного проекта и его привязки GitHub/Codemagic.")
            }
            .alert("Проект", isPresented: deleteSummaryBinding) {
                Button("OK") {
                    deleteSummary = nil
                }
            } message: {
                Text(deleteSummary ?? "")
            }
        }
    }

    // Status is read only for the selected project on the main chat list,
    // never while a conversation is visible or the engine is inactive.
    private var projectBookScope: ChatProjectBookScope? {
        guard router.chatsPath.isEmpty, engines.wakeStatus == .idle,
              let profile = engines.activeProfile, profile.kind.usesOpenCode,
              profile.id == store.diagnosticsProfileID, store.connection != nil,
              store.isNetworkActive, !store.menuReceiptScope.isEmpty,
              let project = selectedProject,
              store.visibleProjects.contains(where: { $0.scopedID == project.scopedID && $0.canonical == project.canonical }) else { return nil }
        return .init(auth: store.menuReceiptScope, project: project.canonical,
                     chat: "project-list|" + profile.id.uuidString + "|" + project.scopedID)
    }

    private var canConnectProjectBook: Bool { store.busySessions.isEmpty }
    private func currentProjectBook(_ expected: ChatProjectBookScope) -> Bool { projectBookScope == expected }
    private func requestProjectBook(_ expected: ChatProjectBookScope, enable: Bool) async throws -> ProjectBookReceipt {
        guard currentProjectBook(expected), !Task.isCancelled, !enable || canConnectProjectBook else { throw CancellationError() }
        let result = try await store.obsidianVault(project: expected.project, enable: enable, expectedScope: expected.auth)
        guard currentProjectBook(expected), !Task.isCancelled else { throw CancellationError() }
        return result
    }

    private func refreshProjectBookForMenu() {
        let scope = projectBookScope
        Task { await projectBookMenu.refresh(scope: scope, current: currentProjectBook, request: requestProjectBook, menu: true) }
    }

    private var projectBookControls: ChatProjectBookMenuControls {
        .init(state: projectBookMenu, scope: projectBookScope,
              current: currentProjectBook, request: requestProjectBook)
    }

    private var mainMenu: some View {
        let projectID = selectedProject?.scopedID
        let projectPath = selectedProject?.scopedCanonical
        let server = store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        WorkspaceChatSortMenu(sort: $chatSort, pinnedOnly: $pinnedOnly).append(to: &tree)
        tree.section { section in
            ProjectIntegrationMenu(project: selectedProject, bindRepo: bindRepo,
                                   present: { projectIntegration = $0 }, snapshot: integrationMenuState.snapshot).append(to: &section)
        }
        tree.section { section in
            projectBookMenu.append(to: &section, scope: projectBookScope, enabled: canConnectProjectBook, current: currentProjectBook)
            section.item("project.close", L10n.text("Закрыть проект"), symbol: "xmark.circle", enabled: selectedProject != nil) {
                closeSelectedProject()
            }
            section.item("project.deleteChats", L10n.text("Удалить все чаты…"), symbol: "trash",
                         enabled: selectedProject != nil, destructive: true) { confirmDeleteProject = true }
        }
        let guarded = tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && server == store.menuReceiptScope && selectedProject?.scopedID == projectID && selectedProject?.scopedCanonical == projectPath
        }
        return PersistentNativeMenu(scope: server + "|chat-list|" + (projectID ?? "") + "|" + (projectPath ?? ""), tree: guarded,
                                    accessibilityTitle: L10n.text("Ещё"), onOpen: refreshProjectBookForMenu) {
            Image(systemName: "ellipsis").accentActionForeground()
                .font(.system(size: 18, weight: .semibold)).frame(minWidth: 32, minHeight: 32)
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                if engines.wakeStatus == .idle { projectSelector }
                else { EngineWakeBanner() }

                if let catalogError = store.catalogError {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.warning)
                            .padding(.top, 1)

                        Text(verbatim: L10n.diagnostic(catalogError))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        Button("Повторить") {
                            Task {
                                await store.loadCatalog(directory: selectedProject?.canonical)
                            }
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.accent)
                    }
                    .padding(.horizontal, 4)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var chatsList: some View {
        let visible = visibleSessions
        let pins = pinnedIDs
        let repo = gitRepo
        return List {
            Section {
                header
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            Section {
                if engines.wakeStatus != .idle {
                    EmptyView()
                } else if store.isLoading && sessions.isEmpty {
                    loadingRow
                } else if pinnedOnly && visible.isEmpty {
                    WorkspaceNoPinnedChats { pinnedOnly = false }
                } else if visible.isEmpty {
                    emptyState
                } else if !chatPrint.displaysRows(reduceMotion: reduceMotion) {
                    ForEach(visible) { session in
                        WorkspaceChatPrintPlaceholder(state: $chatPrint, id: session.id) {
                            SessionRow(session: session, gitRepo: repo, pinned: pins.contains(session.id))
                        }
                        .listRowInsets(WorkspaceChatPrintLayout.insets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                } else {
                    ForEach(visible) { session in
                        chatContextRow(session, repo: repo, pinned: pins.contains(session.id))
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { requestChatDeletion(session) } label: {
                                Label("Удалить чат", systemImage: "trash")
                            }
                        }
                        .listRowInsets(WorkspaceChatPrintLayout.insets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(WorkspaceChatPrintCardBackground())
                    }
                }
            } header: {
                if engines.wakeStatus == .idle {
                    Text("ЧАТЫ")
                        .font(AppFont.micro(10))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                if engines.wakeStatus != .idle { EmptyView() }
                else if visibleProjects.isEmpty {
                    Text("Все проекты закрыты. Откройте проект в меню сверху.")
                } else if selectedProject == nil {
                    Text("Проекты создаются в OpenCode. Выберите проект сверху, чтобы увидеть его чаты.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .listRowSeparatorTint(AppTheme.glassStroke)
        .refreshable {
            await refresh()
        }
    }

    private func chatContextRow(_ session: SessionInfo, repo: String?, pinned: Bool) -> some View {
        let server = store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        let project = selectedProject?.scopedID
        func current() -> SessionInfo? {
            guard store.menuReceiptScope == server, EngineRegistry.shared.activeProfile?.id == profile,
                  selectedProject?.scopedID == project else { return nil }
            return sessions.first { $0.id == session.id }
        }
        return StableMenuContent(snapshot: MenuContentSnapshot(server, profile, project, session.id,
            session.displayTitle, session.createdAt ?? session.updatedAt, repo, pinned, AppLanguage.current.code, paletteRevision)) {
            Button {
                if let fresh = current() { router.chatsPath.append(.session(fresh)) }
            } label: {
                SessionRow(session: session, gitRepo: repo, pinned: pinned)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .contextMenu {
                Button { if current() != nil { togglePin(session.id) } } label: {
                    Label(pinned ? CatalogLanguage.text("Открепить", "Unpin", "Відкріпити") : CatalogLanguage.text("Закрепить", "Pin", "Закріпити"),
                          systemImage: pinned ? "pin.slash" : "pin")
                }
                Button(role: .destructive) { if let fresh = current() { requestChatDeletion(fresh) } } label: {
                    Label("Удалить чат", systemImage: "trash")
                }
            }
        }.equatable()
    }

    @MainActor
    private func revealChats() async {
        await WorkspaceChatPrintState.reveal(ready: canRevealChats, reduceMotion: reduceMotion, rows: printRows, state: $chatPrint)
    }

    private var projectSelector: some View {
        let server = store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        func isCurrent() -> Bool {
            EngineRegistry.shared.activeProfile?.id == profile && store.menuReceiptScope == server
        }
        return ProjectPickerAnchor(expanded: $projectsExpanded, scope: server + "|" + (profile?.uuidString ?? ""), onDismiss: {
            guard pendingProjectCreation else { return }
            guard isCurrent() else { pendingProjectCreation = false; return }
            pendingProjectCreation = false
            DispatchQueue.main.async { if isCurrent() { showNewProject = true } }
        }) {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.actionInk)
                        .frame(width: 38, height: 38)
                        .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ПРОЕКТ").font(AppFont.micro(9)).tracking(0.4).foregroundStyle(.secondary)
                        Text(verbatim: selectedProject?.displayName ?? L10n.text("Нет проекта"))
                            .font(.body.weight(.semibold)).lineLimit(1)
                        if let canonical = selectedProject?.canonical, !canonical.isEmpty {
                            Text(canonical).font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 8)
                    if gitRepo != nil {
                        Label("git", systemImage: "arrow.triangle.branch")
                            .font(.caption2.weight(.semibold)).foregroundStyle(AppTheme.accent)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .projectPickerCard()
        } content: {
            let closed = store.projects.filter { store.closedProjectIDs.contains($0.id) }
            ProjectPickerPanel(rowCount: max(1, visibleProjects.count) + closed.count,
                               sectionCount: closed.isEmpty ? 0 : 1, create: {
                    guard isCurrent() else { return }
                    pendingProjectCreation = true
                    projectsExpanded = false
                }) {
                    if visibleProjects.isEmpty {
                        Text("Нет открытых проектов")
                            .foregroundStyle(.secondary).padding(12)
                    }
                    ForEach(visibleProjects) { project in
                        Button {
                            guard isCurrent(), visibleProjects.contains(where: { $0.id == project.id }) else { projectsExpanded = false; return }
                            selectedProjectID = project.id
                            projectsExpanded = false
                        } label: {
                            ProjectPickerRow(name: project.displayName, path: project.canonical,
                                             selected: project.id == selectedProject?.id)
                        }.buttonStyle(.plain)
                    }
                    if !closed.isEmpty {
                        Divider().padding(.horizontal, 12)
                        Text("Закрытые проекты").font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                        ForEach(closed) { project in
                            Button {
                                guard isCurrent(), let fresh = store.projects.first(where: { $0.id == project.id }), store.closedProjectIDs.contains(project.id) else { projectsExpanded = false; return }
                                store.reopenProject(fresh)
                                selectedProjectID = project.id
                                projectsExpanded = false
                            } label: {
                                ProjectPickerRow(name: project.displayName, path: project.canonical,
                                                 selected: false, symbol: "archivebox")
                            }.buttonStyle(.plain)
                        }
                    }
                }
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("Загружаем чаты…")
                .foregroundStyle(.secondary)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(LocalizedStringKey(visibleProjects.isEmpty ? "Нет открытых проектов" : "В этом проекте пока нет чатов"))
                .font(.headline)
            Text("Напишите первое сообщение — чат создастся сам и получит название после начала диалога.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                newChat()
            } label: {
                Label("Новый чат", systemImage: "plus.bubble")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule)
            .tint(AppTheme.accent)
            .disabled(selectedProject == nil)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .listRowBackground(Color.clear)
    }

    private var deleteTitle: String {
        "Удалить все чаты проекта «\(selectedProject?.displayName ?? "")»?"
    }

    private var deleteSummaryBinding: Binding<Bool> {
        Binding(
            get: { deleteSummary != nil },
            set: { value in
                if !value {
                    deleteSummary = nil
                }
            }
        )
    }

    private func bindRepo(_ fullName: String?) {
        guard let project = selectedProject else { return }
        github.bind(project: project, repo: fullName)
        Task { await store.syncProjectInstructions(project: project) }
    }

    private func closeSelectedProject() {
        guard let project = selectedProject else { return }
        store.closeProject(project)
        ensureSelection()
        Task { await loadSelected() }
    }

    private func createProject(at directory: String, expectedScope: String) {
        Task { @MainActor in
            guard store.menuReceiptScope == expectedScope else { return }
            do {
                let project = try await store.createProject(directory: directory)
                guard store.menuReceiptScope == expectedScope, !Task.isCancelled else { return }
                selectedProjectID = project.id
                await loadSelected()
            } catch {
                if store.menuReceiptScope == expectedScope, !Task.isCancelled { deleteSummary = error.localizedDescription }
            }
        }
    }

    private func bootstrap() async {
        if !store.didLoadInitialWorkspace {
            await store.refreshAll()
        }
        if github.isConfigured && github.repos.isEmpty {
            await github.refreshRepos()
        }
        ensureSelection()
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        await store.refreshAll()
        if github.isConfigured {
            await github.refreshRepos()
        }
        ensureSelection()
        await loadSelected()
    }

    private func ensureSelection() {
        if !visibleProjects.contains(where: { $0.id == selectedProjectID }) {
            selectedProjectID = visibleProjects.first?.id ?? ""
        }
    }

    private func loadSelected() async {
        guard let selectedProject else { return }
        await store.loadSessions(projectID: selectedProject.id)
        guard !Task.isCancelled, selectedProject.id == self.selectedProject?.id else { return }
        await store.loadCatalog(directory: selectedProject.canonical)
    }

    private func newChat() {
        guard let selectedProject else { return }
        router.chatsPath.append(.session(store.draftSession(project: selectedProject)))
    }

    private func requestChatDeletion(_ session: SessionInfo) {
        pendingChatDeletion = session
        confirmChatDeletion = true
    }

    private func delete(_ session: SessionInfo) {
        Task { @MainActor in
            if await store.deleteSession(session), pinnedIDs.contains(session.id) { togglePin(session.id) }
        }
    }

    private func deleteProjectChats() {
        guard let project = selectedProject else { return }
        let ids = Set(sessions.map(\.id))
        let count = sessions.count
        Task { @MainActor in
            let result = await store.deleteChats(in: project)
            if result.failed == 0 && store.errorMessage == nil,
               let data = try? JSONEncoder().encode(pinnedIDs.subtracting(ids)) { pinnedSessionData = data }
            github.unbind(project: project)
            codemagic.disconnect(project: project)
            if let error = store.errorMessage {
                deleteSummary = "Не удалось удалить чаты: \(error)"
                store.clearError()
            } else if result.failed > 0 {
                deleteSummary = "Удалено \(result.deleted) из \(count). Не удалось удалить: \(result.failed)."
            } else {
                deleteSummary = "Удалено чатов: \(result.deleted)."
            }
        }
    }


}

private struct SessionRow: View {
    let session: SessionInfo
    let gitRepo: String?
    let pinned: Bool

    var body: some View {
        WorkspaceChatRow(title: session.displayTitle, reference: "ses_" + String(session.id.suffix(4)),
                         updated: session.createdAt ?? session.updatedAt, gitRepo: gitRepo, pinned: pinned)
    }
}

struct WorkspaceChatRow: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let reference: String
    var updated: Date? = nil
    var gitRepo: String? = nil
    var pinned = false

    var body: some View {
        let _ = paletteRevision
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.14))
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(AppTheme.accent.opacity(0.22), lineWidth: 0.8)
                Image(systemName: pinned ? "pin.fill" : "bubble.left.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let updated {
                        TimelineView(.periodic(from: .now, by: 60)) { clock in
                            Text(verbatim: ChatAge.label(since: updated, now: clock.date))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(verbatim: reference).font(AppFont.mono(9)).foregroundStyle(.tertiary)
                    if let gitRepo {
                        HStack(spacing: 3) {
                            Text("git").font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Capsule().fill(AppTheme.accent))
                            Text(gitRepo).font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.accent).lineLimit(1)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.vertical, 3)
    }
}


// Chat age is a single quiet unit, not a continuously ticking stopwatch.
private enum ChatAge {
    static func label(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        guard seconds >= 60 else { return L10n.text("Только что") }
        let unit: NSCalendar.Unit
        let interval: TimeInterval
        if seconds >= 31_536_000 { unit = .year; interval = 31_536_000 }
        else if seconds >= 2_592_000 { unit = .month; interval = 2_592_000 }
        else if seconds >= 86_400 { unit = .day; interval = 86_400 }
        else if seconds >= 3_600 { unit = .hour; interval = 3_600 }
        else { unit = .minute; interval = 60 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = L10n.locale
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.allowedUnits = [unit]
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 1
        formatter.zeroFormattingBehavior = .dropAll
        let units = Int(seconds / interval)
        var components = DateComponents()
        switch unit {
        case .year: components.year = units
        case .month: components.month = units
        case .day: components.day = units
        case .hour: components.hour = units
        default: components.minute = units
        }
        return formatter.string(from: components) ?? L10n.text("Только что")
    }
}

struct WorkspaceBrandHeader: View {
    @Environment(\.paletteRevision) private var paletteRevision
    var showsBeta = false

    var body: some View {
        let _ = paletteRevision
        HStack(spacing: 6) {
            Text(verbatim: "Opened Chat")
                .font(.title2.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(showsBeta ? 0.58 : 0.75)
            if showsBeta {
                Text(verbatim: "BETA")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(AppTheme.actionInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(AppTheme.accent, in: Capsule())
                    .fixedSize(horizontal: true, vertical: true)
                    .layoutPriority(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
