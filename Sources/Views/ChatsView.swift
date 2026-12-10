import SwiftUI

enum ProjectRoute: Hashable {
    case project(Project)
    case session(SessionInfo)
    case sessionWithFile(SessionInfo, PromptAttachment)
}

private enum MainSection: String, CaseIterable, Identifiable {
    case chats = "Чаты"
    case files = "Файлы"

    var id: String { rawValue }
}

struct ChatsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared

    @State private var path: [ProjectRoute] = []
    @State private var mode: MainSection = .chats
    @State private var showGitHubSettings = false
    @State private var showCodemagicSettings = false
    @State private var confirmDeleteProject = false
    @State private var deleteSummary: String?

    @AppStorage("openedchat.selected.project") private var selectedProjectID = ""

    private var selectedProject: Project? {
        if let match = store.projects.first(where: { $0.id == selectedProjectID }) {
            return match
        }
        return store.projects.first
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
                content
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
                    Menu {
                        Button {
                            Task { await refresh() }
                        } label: {
                            Label("Обновить", systemImage: "arrow.clockwise")
                        }

                        Button {
                            showGitHubSettings = true
                        } label: {
                            Label("Подключить репозиторий GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                        }

                        Button {
                            showCodemagicSettings = true
                        } label: {
                            Label("Подключить проект Codemagic", systemImage: "hammer")
                        }

                        Divider()

                        Button(role: .destructive) {
                            confirmDeleteProject = true
                        } label: {
                            Label("Удалить проект", systemImage: "trash")
                        }
                        .disabled(selectedProject == nil)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 18, weight: .semibold))
                    }
                    .accessibilityLabel("Ещё")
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

    private var header: some View {
        VStack(spacing: 10) {
            projectSelector

            Picker("Раздел", selection: $mode) {
                ForEach(MainSection.allCases) { section in
                    Text(section.rawValue).tag(section)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    @ViewBuilder
    private var content: some View {
        if mode == .chats {
            chatsList
        } else if let selectedProject {
            ProjectFilesView(project: selectedProject) { attachment in
                mode = .chats
                path.append(.sessionWithFile(store.draftSession(project: selectedProject), attachment))
            }
            .environmentObject(store)
        } else {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "folder")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Сначала выберите проект")
                    .font(.headline)
                Text("Файлы появятся, когда OpenCode загрузит проекты.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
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
            if store.projects.isEmpty {
                Text("Проекты OpenCode ещё не загружены")
            } else {
                ForEach(store.projects) { project in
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
                newChat()
            } label: {
                Label("Новый чат", systemImage: "plus.bubble")
            }
            .disabled(selectedProject == nil)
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
            Text("В этом проекте пока нет чатов")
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

    private func bootstrap() async {
        if store.projects.isEmpty {
            await store.refreshAll()
        }
        ensureSelection()
        await loadSelected()
    }

    private func refresh() async {
        await store.refreshAll()
        await github.refreshRepos()
        await codemagic.refreshApps()
        ensureSelection()
        await loadSelected()
    }

    private func ensureSelection() {
        if !store.projects.contains(where: { $0.id == selectedProjectID }) {
            selectedProjectID = store.projects.first?.id ?? ""
        }
    }

    private func loadSelected() async {
        guard let selectedProject else { return }
        await store.loadSessions(projectID: selectedProject.id)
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
