import Combine
import SwiftUI

enum ProjectRoute: Hashable {
    case project(Project)
    case session(SessionInfo)
    case sessionWithFile(SessionInfo, PromptAttachment)
}

struct ChatsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chatRowsRevealed = false
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var engines = EngineRegistry.shared

    @State private var projectIntegration: ProjectIntegrationDestination?
    @State private var showModels = false
    @State private var projectsExpanded = false
    @State private var pendingProjectCreation = false
    @State private var refreshing = false
    @State private var showNewProject = false
    @State private var confirmDeleteProject = false
    @State private var deleteSummary: String?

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

    private var canRevealChats: Bool { engines.wakeStatus == .idle && !sessions.isEmpty }

    private var gitRepo: String? {
        github.repo(for: selectedProject)
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack(path: $router.chatsPath) {
            chatsList
            .background(AppBackdrop())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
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
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        newChat()
                    } label: {
                        Image(systemName: "plus.bubble")
                    }
                    .disabled(selectedProject == nil)
                    .accessibilityLabel("Новый чат")
                }

                ToolbarItem(placement: .principal) { WorkspaceBrandHeader() }

                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { showModels = true } label: { Image(systemName: "cpu") }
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
            .toolbar(router.chatsPath.isEmpty ? .visible : .hidden, for: .tabBar)
            .sheet(isPresented: $showModels) { ModelsView(showsCloseButton: true).environmentObject(store) }
            .sheet(item: $projectIntegration) { destination in
                ProjectIntegrationSheet(destination: destination, syncOpenCodeInstructions: true)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showNewProject) {
                OpenCodeNewProjectView { directory in
                    showNewProject = false
                    createProject(at: directory)
                }.environmentObject(store)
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

    private var mainMenu: some View {
        Menu {
            ProjectIntegrationMenu(project: selectedProject, bindRepo: bindRepo,
                                   present: { projectIntegration = $0 })
            Divider()

            Button {
                closeSelectedProject()
            } label: {
                Label("Закрыть проект", systemImage: "xmark.circle")
            }
            .disabled(selectedProject == nil)

            Button(role: .destructive) {
                confirmDeleteProject = true
            } label: {
                Label("Удалить все чаты…", systemImage: "trash")
            }
            .disabled(selectedProject == nil)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .semibold))
        }
        .accessibilityLabel("Ещё")
    }

    private var header: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                WorkspaceEngineHeading(name: engines.activeProfile?.name ?? "OpenCode")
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
        List {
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
                } else if sessions.isEmpty {
                    emptyState
                } else {
                    ForEach(sessions) { session in
                        Button {
                            router.chatsPath.append(.session(session))
                        } label: {
                            SessionRow(session: session, gitRepo: gitRepo)
                                .modifier(WorkspaceChatEntrance(revealed: chatRowsRevealed))
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .listRowBackground(AppTheme.cardBackground)
                        .contextMenu {
                            Button(role: .destructive) {
                                delete(session)
                            } label: {
                                Label("Удалить чат", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            delete(sessions[index])
                        }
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

    @MainActor
    private func revealChats() async {
        if !canRevealChats { chatRowsRevealed = false; return }
        if reduceMotion { chatRowsRevealed = true; return }
        do { try await Task.sleep(nanoseconds: 30_000_000) } catch { return }
        guard canRevealChats, !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.34)) { chatRowsRevealed = true }
    }

    private var projectSelector: some View {
        ProjectPickerAnchor(expanded: $projectsExpanded, onDismiss: {
            guard pendingProjectCreation else { return }
            pendingProjectCreation = false
            DispatchQueue.main.async { showNewProject = true }
        }) {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.actionInk)
                        .frame(width: 38, height: 38)
                        .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 11))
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
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(JuiceCardBackground(cornerRadius: 18))
                .contentShape(Rectangle())
        } content: {
            let closed = store.projects.filter { store.closedProjectIDs.contains($0.id) }
            ProjectPickerPanel(rowCount: max(1, visibleProjects.count) + closed.count,
                               sectionCount: closed.isEmpty ? 0 : 1, create: {
                    pendingProjectCreation = true
                    projectsExpanded = false
                }) {
                    if visibleProjects.isEmpty {
                        Text("Нет открытых проектов")
                            .foregroundStyle(.secondary).padding(12)
                    }
                    ForEach(visibleProjects) { project in
                        Button {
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
                                store.reopenProject(project)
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
            .buttonStyle(.bordered)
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

    private func createProject(at directory: String) {
        Task { @MainActor in
            do {
                let project = try await store.createProject(directory: directory)
                selectedProjectID = project.id
                await loadSelected()
            } catch {
                deleteSummary = error.localizedDescription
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

    private func delete(_ session: SessionInfo) {
        Task { @MainActor in
            _ = await store.deleteSession(session)
        }
    }

    private func deleteProjectChats() {
        guard let project = selectedProject else { return }
        let count = sessions.count
        Task { @MainActor in
            let result = await store.deleteChats(in: project)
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

    var body: some View {
        WorkspaceChatRow(title: session.displayTitle, reference: "ses_" + String(session.id.suffix(4)),
                         updated: session.createdAt ?? session.updatedAt, gitRepo: gitRepo)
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
    var body: some View {
        VStack(spacing: 0) {
            Text("Opened Chat")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(verbatim: CatalogLanguage.text("на базе", "powered by", "на базі"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}


struct WorkspaceEngineHeading: View {
    let name: String

    var body: some View {
        Text(verbatim: name)
            .font(.largeTitle.weight(.bold))
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

struct WorkspaceChatEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let revealed: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(reduceMotion || revealed ? 1 : 0.86, anchor: .top)
            .offset(y: reduceMotion || revealed ? 0 : -76)
            .opacity(reduceMotion || revealed ? 1 : 0)
    }
}
