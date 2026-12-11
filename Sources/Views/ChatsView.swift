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
    @State private var showCodemagicSettings = false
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

    private var codemagicConfig: CodemagicProjectConfig? {
        codemagic.config(for: selectedProject)
    }

    private var codemagicAppName: String? {
        guard let name = codemagicConfig?.appName.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        return name
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                header
                chatsList
            }
            .background(Color(uiColor: .systemGroupedBackground))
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
            .sheet(isPresented: $showGitHubSettings) {
                NavigationStack {
                    GitHubSettingsView()
                }
                .environmentObject(store)
            }
            .sheet(isPresented: $showCodemagicSettings) {
                NavigationStack {
                    CodemagicSettingsView()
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

            Menu {
                Button {
                    bindCodemagic(nil)
                } label: {
                    Label("Не выбран", systemImage: "minus.circle")
                }

                if codemagic.apps.isEmpty && codemagic.isConnected {
                    Button {
                        Task { await codemagic.refreshApps() }
                    } label: {
                        Label("Загрузить список приложений", systemImage: "arrow.clockwise")
                    }
                } else {
                    ForEach(codemagic.apps) { app in
                        Button {
                            bindCodemagic(app)
                        } label: {
                            if codemagicConfig?.appID == app.id {
                                Label(app.name, systemImage: "checkmark")
                            } else {
                                Text(app.name)
                            }
                        }
                    }
                }
            } label: {
                Label(
                    codemagicAppName ?? (codemagic.isConnected ? "Проект Codemagic" : "Codemagic не подключён"),
                    systemImage: "hammer"
                )
            }
            .disabled(!codemagic.isConnected || selectedProject == nil)

            Divider()

            Button {
                showGitHubSettings = true
            } label: {
                Label("Настроить GitHub…", systemImage: "chevron.left.forwardslash.chevron.right")
            }

            Button {
                showCodemagicSettings = true
            } label: {
                Label("Настроить Codemagic…", systemImage: "gearshape.2")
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
        projectSelector
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .background(Color(uiColor: .systemGroupedBackground))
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
                Text("Чаты")
            } footer: {
                if let selectedProject {
                    Text(selectedProject.canonical)
                        .font(.caption2)
                } else if visibleProjects.isEmpty {
                    Text("Все проекты закрыты. Откройте проект в меню сверху.")
                } else {
                    Text("Проекты создаются в OpenCode. Выберите проект сверху, чтобы увидеть его чаты.")
                }
            }
        }
        .listStyle(.insetGrouped)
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
                    Text("Проект")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(selectedProject?.displayName ?? "Нет проекта")
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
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
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            )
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

    private func bindCodemagic(_ app: CodemagicApp?) {
        guard let project = selectedProject else { return }
        codemagic.bind(project: project, app: app)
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
        if codemagic.isConnected {
            await codemagic.refreshApps()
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
            codemagic.remove(project: project)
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
                Circle()
                    .fill(AppTheme.accent.opacity(0.14))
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
