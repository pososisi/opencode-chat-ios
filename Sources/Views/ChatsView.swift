import Combine
import SwiftUI

enum ProjectRoute: Hashable {
    case project(Project)
    case session(SessionInfo)
    case sessionWithFile(SessionInfo, PromptAttachment)
}

struct ChatsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared
    @ObservedObject private var router = AppRouter.shared

    @State private var path: [ProjectRoute] = []
    @State private var showGitHubSettings = false
    @State private var showNewProject = false
    @State private var confirmDeleteProject = false
    @State private var deleteSummary: String?

    @AppStorage("openedchat.selected.project") private var selectedProjectID = ""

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

    private var gitRepo: String? {
        github.repo(for: selectedProject)
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                header
                chatsList
            }
            .background(AppBackdrop())
            .navigationTitle("Opened chat")
            .task {
                await bootstrap()
            }
            .onChange(of: selectedProjectID) { _ in
                Task { await loadSelected() }
            }
            .onChange(of: store.projects) { _ in
                ensureSelection()
            }
            .onReceive(router.$pendingChat.compactMap { $0 }) { pending in
                selectedProjectID = pending.project.id
                path = [.sessionWithFile(store.draftSession(project: pending.project), pending.attachment)]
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

                ToolbarItem(placement: .navigationBarTrailing) {
                    mainMenu
                }
            }
            .navigationDestination(for: ProjectRoute.self) { route in
                switch route {
                case .project(let project):
                    ProjectDetailView(project: project, path: $path)
                case .session(let session):
                    ChatView(session: session)
                case .sessionWithFile(let session, let attachment):
                    ChatView(session: session, initialAttachments: [attachment])
                }
            }
            .toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)
            .sheet(isPresented: $showGitHubSettings) {
                NavigationStack {
                    GitHubSettingsView()
                }
                .environmentObject(store)
            }
            .sheet(isPresented: $showNewProject) {
                DirectoryPickerView(
                    title: "Новый проект",
                    initialDirectory: commonProjectsParent,
                    confirmTitle: "Создать проект"
                ) { directory in
                    showNewProject = false
                    createProject(at: directory)
                }
                .environmentObject(store)
            }
            .confirmationDialog(
                deleteTitle,
                isPresented: $confirmDeleteProject,
                titleVisibility: .visible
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
            Button {
                Task { await refresh() }
            } label: {
                Label("Обновить", systemImage: "arrow.clockwise")
            }

            Divider()

            Menu {
                Button {
                    bindRepo(nil)
                } label: {
                    Label("Не выбран", systemImage: "minus.circle")
                }

                if github.isConfigured {
                    if github.repos.isEmpty {
                        Button {
                            Task { await github.refreshRepos() }
                        } label: {
                            Label("Загрузить список репозиториев", systemImage: "arrow.clockwise")
                        }
                    } else {
                        ForEach(github.repos) { repo in
                            Button {
                                bindRepo(repo.fullName)
                            } label: {
                                if gitRepo == repo.fullName {
                                    Label(repo.fullName, systemImage: "checkmark")
                                } else {
                                    Text(repo.fullName)
                                }
                            }
                        }
                    }
                }
            } label: {
                Label(
                    gitRepo ?? (github.isConfigured ? "Репозиторий GitHub" : "GitHub не подключён"),
                    systemImage: "arrow.triangle.branch"
                )
            }
            .disabled(!github.isConfigured || selectedProject == nil)

            Divider()

            Button {
                showGitHubSettings = true
            } label: {
                Label("Настроить GitHub…", systemImage: "chevron.left.forwardslash.chevron.right")
            }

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
                projectSelector

                if let catalogError = store.catalogError {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.warning)
                            .padding(.top, 1)

                        Text(catalogError)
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
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)

            if !sessions.isEmpty {
                sessionChips
                    .padding(.bottom, 10)
            }
        }
    }

    /// The Juice direction keeps recent sessions in a compact strip of glass
    /// chips above the feed, so a switch is one tap instead of a trip back to
    /// a list.
    private var sessionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(sessions.prefix(8))) { session in
                    Button {
                        path.append(.session(session))
                    } label: {
                        HStack(spacing: 7) {
                            Text(session.displayTitle)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Text(shortSessionID(session.id))
                                .font(AppFont.mono(9.5))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(Capsule(style: .continuous).fill(AppTheme.cardBackground))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(AppTheme.glassStroke, lineWidth: 0.7)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func shortSessionID(_ id: String) -> String {
        let suffix = id.suffix(4)
        return suffix.isEmpty ? "" : "ses_\(suffix)"
    }

    private var chatsList: some View {
        List {
            Section {
                if store.isLoading && sessions.isEmpty {
                    loadingRow
                } else if sessions.isEmpty {
                    emptyState
                } else {
                    ForEach(sessions) { session in
                        Button {
                            path.append(.session(session))
                        } label: {
                            SessionRow(session: session, gitRepo: gitRepo)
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
                Text("ЧАТЫ")
                    .font(AppFont.micro(10))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
            } footer: {
                if visibleProjects.isEmpty {
                    Text("Все проекты закрыты. Откройте проект в меню сверху.")
                } else if selectedProject == nil {
                    Text("Проекты создаются в OpenCode. Выберите проект сверху, чтобы увидеть его чаты.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .listRowSeparatorTint(AppTheme.glassStroke)
        .refreshable {
            await refresh()
        }
    }

    private var projectSelector: some View {
        Menu {
            if visibleProjects.isEmpty {
                Text("Нет открытых проектов")
            } else {
                ForEach(visibleProjects) { project in
                    Button {
                        selectedProjectID = project.id
                    } label: {
                        if project.id == selectedProject?.id {
                            Label(project.displayName, systemImage: "checkmark")
                        } else {
                            Text(project.displayName)
                        }
                    }
                }
            }

            Divider()

            Button {
                showNewProject = true
            } label: {
                Label("Новый проект", systemImage: "folder.badge.plus")
            }

            if !store.closedProjectIDs.isEmpty {
                Divider()
                Menu {
                    ForEach(store.projects.filter { store.closedProjectIDs.contains($0.id) }) { project in
                        Button {
                            store.reopenProject(project)
                            selectedProjectID = project.id
                        } label: {
                            Label(project.displayName, systemImage: "arrow.uturn.backward")
                        }
                    }
                } label: {
                    Label("Закрытые проекты", systemImage: "archivebox")
                }
            }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [AppTheme.accentBright, AppTheme.accent],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text("ПРОЕКТ")
                        .font(AppFont.micro(9))
                        .tracking(0.4)
                        .foregroundStyle(.secondary)
                    Text(selectedProject?.displayName ?? "Нет проекта")
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    if let canonical = selectedProject?.canonical, !canonical.isEmpty {
                        Text(canonical)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 8)

                if gitRepo != nil {
                    Label("git", systemImage: "arrow.triangle.branch")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                }

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(JuiceCardBackground(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            Text(visibleProjects.isEmpty ? "Нет открытых проектов" : "В этом проекте пока нет чатов")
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
        if store.projects.isEmpty {
            await store.refreshAll()
        }
        if github.isConfigured && github.repos.isEmpty {
            await github.refreshRepos()
        }
        ensureSelection()
        await loadSelected()
    }

    private func refresh() async {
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
        await store.loadCatalog(directory: selectedProject.canonical)
    }

    private func newChat() {
        guard let selectedProject else { return }
        path.append(.session(store.draftSession(project: selectedProject)))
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

    private var commonProjectsParent: String {
        let parents = store.projects.map {
            URL(fileURLWithPath: $0.canonical).deletingLastPathComponent().path
        }
        guard let first = parents.first else { return "/" }
        var components = first.split(separator: "/").map(String.init)
        for parent in parents.dropFirst() {
            let other = parent.split(separator: "/").map(String.init)
            var shared: [String] = []
            for (lhs, rhs) in zip(components, other) where lhs == rhs {
                shared.append(lhs)
            }
            components = shared
        }
        return components.isEmpty ? "/" : "/" + components.joined(separator: "/")
    }
}

private struct SessionRow: View {
    let session: SessionInfo
    let gitRepo: String?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.14))
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(AppTheme.accent.opacity(0.22), lineWidth: 0.8)
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 3) {
                Text(session.displayTitle)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let updated = session.updatedAt {
                        Text(updated, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    Text("ses_\(session.id.suffix(4))")
                        .font(AppFont.mono(9))
                        .foregroundStyle(.quaternary)

                    if let gitRepo {
                        HStack(spacing: 3) {
                            Text("git")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(AppTheme.accent))
                            Text(gitRepo)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.accent)
                                .lineLimit(1)
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.vertical, 3)
    }
}
