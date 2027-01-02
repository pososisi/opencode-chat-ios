import SwiftUI
import Combine

enum BuildHost {
    case openCode
    case codex(CodexGateway)
}

private enum BuildProvider: String, CaseIterable {
    case actions = "GitHub Actions"
    case codemagic = "Codemagic"
    var icon: String {
        switch self {
        case .actions: return "arrow.triangle.branch"
        case .codemagic: return "cloud"
        }
    }
}

struct BuildCenter: View {
    let host: BuildHost
    var initialDirectory = ""
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var magic = CodemagicStore.shared
    @AppStorage("opened.build.provider") private var saved = ""
    @State private var busy = false
    @State private var pullRefreshRevision: UUID?

    private var options: [BuildProvider] {
        BuildProvider.allCases.filter { $0 != .actions || github.isConfigured }
    }

    private var selected: BuildProvider {
        if let provider = BuildProvider(rawValue: saved), options.contains(provider) {
            return provider
        }
        return magic.isConnected || !github.isConfigured ? .codemagic : .actions
    }

    private var buildProviderMenu: some View {
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        for item in options {
            tree.item("build." + item.rawValue, item.rawValue, symbol: item.icon, checked: selected == item) {
                guard !busy, options.contains(item) else { return }; saved = item.rawValue
            }
        }
        return PersistentNativeMenu(scope: (profile?.uuidString ?? "") + "|build-provider", tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && !busy
        }, accessibilityTitle: L10n.text("Сервис сборки"), enabled: !busy) {
            LabeledContent(L10n.text("Сервис сборки")) {
                HStack(spacing: 4) {
                    Label(selected.rawValue, systemImage: selected.icon)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }.foregroundStyle(AppTheme.accent)
            }
        }
    }

    var body: some View {
        List {
            Section {
                buildProviderMenu
                if !github.isConfigured {
                    NavigationLink("Подключить GitHub Actions") { GitHubSettingsView() }
                }
            }
            switch selected {
            case .actions: ActionsLauncher(busy: $busy)
            case .codemagic:
                if magic.isConnected { MagicLauncher(busy: $busy) }
                else { NavigationLink("Подключить Codemagic") { CodemagicSettingsView() } }
            }
        }
        .environment(\.openedPullRefreshRevision, pullRefreshRevision)
        .refreshable { if !busy { pullRefreshRevision = UUID() } }
        .scrollContentBackground(.hidden).background(AppBackdrop())
        .navigationTitle(Text("Сборка приложений")).navigationBarTitleDisplayMode(.inline)
    }
}


// Shared project-scoped entries for the chats list, not a generic catalog.
enum ProjectIntegrationDestination: Identifiable {
    case githubSettings
    case codemagicSettings
    case codemagicConnect(Project)
    case codemagicBuild(Project)

    var id: String {
        switch self {
        case .githubSettings: return "github-settings"
        case .codemagicSettings: return "codemagic-settings"
        case .codemagicConnect(let project): return "codemagic-connect/" + project.canonical
        case .codemagicBuild(let project): return "codemagic-build/" + project.canonical
        }
    }
}

/// Native menus should update on configuration changes, not CI progress
/// polling. The projected state contains only values shown in the menu.
@MainActor
final class ProjectIntegrationMenuState: ObservableObject {
    struct BuildLink: Equatable {
        let repo: String
        let appName: String
        let complete: Bool
    }

    struct Snapshot: Equatable {
        let githubConfigured: Bool
        let repositories: [String]
        let projectRepos: [String: String]
        let codemagicAvailable: Bool
        let connections: [String: BuildLink]

        func repo(for project: Project?) -> String? {
            guard let project else { return nil }
            return projectRepos[project.scopedCanonical] ?? projectRepos[project.scopedID]
        }

        func connection(for project: Project?) -> BuildLink? {
            guard let project else { return nil }
            return connections[project.scopedCanonical]
        }

        func menuContent(for project: Project?) -> MenuContentSnapshot {
            let build = connection(for: project)
            return MenuContentSnapshot(project?.scopedID, project?.scopedCanonical,
                                       githubConfigured, repositories, repo(for: project),
                                       codemagicAvailable, build?.repo, build?.appName, build?.complete)
        }
    }

    static let shared = ProjectIntegrationMenuState()
    @Published private(set) var snapshot: Snapshot
    private var observation: AnyCancellable?

    private init() {
        snapshot = Self.current()
        // objectWillChange fires before assignment, so read the settled state
        // on the main queue and emit only different menu contents.
        observation = GitHubStore.shared.objectWillChange
            .merge(with: CodemagicStore.shared.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let next = Self.current()
                if next != self.snapshot { self.snapshot = next }
            }
    }

    private static func current() -> Snapshot {
        let github = GitHubStore.shared
        let codemagic = CodemagicStore.shared
        return Snapshot(githubConfigured: github.isConfigured,
                        repositories: Array(Set(github.repos.map(\.fullName))).sorted { menuNameOrder($0, $0, $1, $1) },
                        projectRepos: github.projectRepos,
                        codemagicAvailable: codemagic.isAvailable,
                        connections: codemagic.connections.mapValues { link in
                            BuildLink(repo: link.repo,
                                      appName: link.appName.isEmpty ? link.appID : link.appName,
                                      complete: link.isComplete)
                        })
    }
}

@MainActor
struct ProjectIntegrationMenu {
    let project: Project?
    let bindRepo: (String?) -> Void
    let present: (ProjectIntegrationDestination) -> Void
    let snapshot: ProjectIntegrationMenuState.Snapshot

    private var repo: String? { snapshot.repo(for: project) }
    private var connection: ProjectIntegrationMenuState.BuildLink? { snapshot.connection(for: project) }
    private var hasMatchingBuildConnection: Bool {
        guard let repo, let connection else { return false }
        return connection.repo.caseInsensitiveCompare(repo) == .orderedSame && connection.complete && snapshot.codemagicAvailable
    }
    private var githubTitle: String {
        repo ?? CatalogLanguage.text("GitHub не подключён", "GitHub not connected", "GitHub не підключено")
    }
    private var codemagicTitle: String {
        if let connection, hasMatchingBuildConnection {
            return "Codemagic · " + connection.appName
        }
        return CatalogLanguage.text("Codemagic не подключён", "Codemagic not connected", "Codemagic не підключено")
    }

    func append(to tree: inout NativeMenuTree) {
        tree.submenu(githubTitle, symbol: "arrow.triangle.branch", enabled: snapshot.githubConfigured && project != nil) { child in
            child.item("github.none", CatalogLanguage.text("Не выбран", "None selected", "Не вибрано"), symbol: "minus.circle") { if GitHubStore.shared.isConfigured, project != nil { bindRepo(nil) } }
            if snapshot.repositories.isEmpty {
                child.text(CatalogLanguage.text("Потяните список чатов вниз", "Pull the chat list down", "Потягніть список чатів вниз"))
            } else {
                for name in snapshot.repositories {
                    child.item("github.repo." + name, name, checked: repo == name) {
                        guard GitHubStore.shared.isConfigured, project != nil,
                              GitHubStore.shared.repos.contains(where: { $0.fullName == name }) else { return }
                        bindRepo(name)
                    }
                }
            }
        }
        tree.item("github.settings", CatalogLanguage.text("Настроить GitHub…", "Configure GitHub…", "Налаштувати GitHub…"), symbol: "chevron.left.forwardslash.chevron.right") { present(.githubSettings) }
        tree.section { section in
            section.submenu(codemagicTitle, symbol: "hammer", enabled: project != nil && repo != nil) { child in
                if let project {
                    if hasMatchingBuildConnection {
                        child.item("codemagic.build", CatalogLanguage.text("Собрать приложение", "Build app", "Зібрати застосунок"), symbol: "hammer") {
                            guard let currentRepo = GitHubStore.shared.repo(for: project),
                                  let current = CodemagicStore.shared.connection(for: project),
                                  current.repo.caseInsensitiveCompare(currentRepo) == .orderedSame,
                                  current.isComplete, CodemagicStore.shared.isAvailable else { return }
                            present(.codemagicBuild(project))
                        }
                    }
                    child.item("codemagic.link", CatalogLanguage.text("Привязать приложение…", "Link app…", "Прив’язати застосунок…"), symbol: "link") {
                        guard GitHubStore.shared.repo(for: project) != nil else { return }
                        present(.codemagicConnect(project))
                    }
                }
            }
            section.item("codemagic.settings", CatalogLanguage.text("Настроить Codemagic…", "Configure Codemagic…", "Налаштувати Codemagic…"), symbol: "gearshape") { present(.codemagicSettings) }
        }
    }

}

struct ProjectIntegrationSheet: View {
    let destination: ProjectIntegrationDestination
    let syncOpenCodeInstructions: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch destination {
        case .githubSettings:
            settings { GitHubSettingsView() }
        case .codemagicSettings:
            settings { CodemagicSettingsView() }
        case .codemagicConnect(let project):
            CodemagicConnectSheet(project: project, sessionID: nil,
                                  syncOpenCodeInstructions: syncOpenCodeInstructions)
        case .codemagicBuild(let project):
            CodemagicBuildSheet(project: project, sessionID: nil)
        }
    }

    private func settings<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content().toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) }
                }
            }
        }
    }
}

// Each service owns its launcher; no duplicate generic row in Integrations.
struct ServiceBuildLauncher: View {
    let useActions: Bool
    @State private var busy = false
    @State private var pullRefreshRevision: UUID?
    var body: some View {
        List {
            if useActions { ActionsLauncher(busy: $busy) }
            else { MagicLauncher(busy: $busy) }
        }
        .settingsSurface()
        .environment(\.openedPullRefreshRevision, pullRefreshRevision)
        .refreshable { if !busy { pullRefreshRevision = UUID() } }
        .navigationTitle(useActions ? "GitHub Actions" : "Codemagic")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ActionsLauncher: View {
    @Binding var busy: Bool
    @Environment(\.openedPullRefreshRevision) private var pullRefreshRevision
    @ObservedObject private var github = GitHubStore.shared
    @State private var repo = ""
    @State private var branch = ""
    @State private var workflows: [GitHubWorkflow] = []
    @State private var workflow: Int?
    @State private var error: String?
    @State private var result: URL?
    @State private var loading = false
    @State private var reload = UUID()

    var body: some View {
        Section {
            persistentValuePicker(scope: "actions.repo", currentScope: { "actions.repo" }, title: L10n.text("Репозиторий"),
                choices: [("", L10n.text("Выберите"))] + github.repos.map { ($0.fullName, $0.fullName) }, selection: $repo, enabled: !busy,
                validChoice: { value in !busy && (value.isEmpty || github.repos.contains(where: { $0.fullName == value })) })
            .task(id: reload) {
                await github.refreshRepos()
                if !github.repos.contains(where: { $0.fullName == repo }) { repo = "" }
            }
            .task(id: repo + reload.uuidString) { await load() }
            if !repo.isEmpty {
                TextField("Ветка или тег", text: $branch)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).disabled(busy)
                persistentValuePicker(scope: "actions.workflow|" + repo, currentScope: { "actions.workflow|" + repo }, title: "Workflow",
                    choices: [(nil as Int?, L10n.text("Выберите"))] + workflows.map { (Optional($0.id), $0.name) },
                    selection: $workflow, enabled: !busy, validChoice: { value in !busy && (value == nil || workflows.contains(where: { $0.id == value })) })
            }
            if loading || github.isBusy || busy { ProgressView() }
            Button("Запустить workflow") { launch() }
                .disabled(busy || loading || !github.isConfigured || workflow == nil || branch.trimmingCharacters(in: .whitespaces).isEmpty)
            if let issue = error ?? github.errorMessage { Text(issue).foregroundStyle(.red) }
            if let result { Link("Запрос принят · Открыть Actions", destination: result) }
        } header: { Text("GitHub Actions") } footer: {
            Text("Нужны workflow_dispatch без обязательных полей и право Actions на запись. Запуск использует выбранную ветку GitHub.")
        }
        .onChange(of: pullRefreshRevision) { revision in
            if revision != nil && !busy && !loading && !github.isBusy { reload = UUID() }
        }
    }

    private func load() async {
        workflows = []
        workflow = nil
        result = nil
        error = nil
        loading = false
        guard let item = github.repos.first(where: { $0.fullName == repo }) else { return }
        branch = item.defaultBranch
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        do {
            let items = try await github.workflows(repo: repo)
            try Task.checkCancellation()
            workflows = items.filter { ($0.state ?? "active") == "active" }
            if workflows.isEmpty { error = "Нет активных workflow" }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func launch() {
        guard !busy, let workflow, github.isConfigured,
              github.repos.contains(where: { $0.fullName == repo }) else { return }
        let selectedRepo = repo
        let selectedBranch = branch.trimmingCharacters(in: .whitespaces)
        busy = true
        error = nil
        result = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                try await github.dispatchWorkflow(repo: selectedRepo, workflowID: workflow, ref: selectedBranch)
                result = URL(string: "https://github.com/\(selectedRepo)/actions")
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct MagicLauncher: View {
    @Binding var busy: Bool
    @Environment(\.openedPullRefreshRevision) private var pullRefreshRevision
    @ObservedObject private var magic = CodemagicStore.shared
    @ObservedObject private var github = GitHubStore.shared
    @State private var discovered: [CodemagicWorkflow] = []
    @State private var apps: [CodemagicApp] = []
    @State private var appID = ""
    @State private var branch = ""
    @State private var workflow = ""
    @State private var error: String?
    @State private var result: URL?
    @State private var reload = UUID()
    @State private var loading = false

    private var repository: String? {
        if let saved = magic.connections.values.first(where: { $0.appID == appID }) { return saved.repo }
        guard let raw = apps.first(where: { $0.id == appID })?.repositoryURL,
              let repo = CodemagicStore.normalizedRepository(raw),
              repo.range(of: #"^[a-z0-9_.-]+/[a-z0-9_.-]+$"#, options: .regularExpression) != nil
        else { return nil }
        return repo
    }

    var body: some View {
        Section("Codemagic") {
            persistentValuePicker(scope: "codemagic.app", currentScope: { "codemagic.app" }, title: L10n.text("Приложение"),
                choices: [("", L10n.text("Выберите"))] + apps.map { ($0.id, $0.name) },
                selection: $appID, enabled: !busy && !loading,
                validChoice: { value in !busy && !loading && (value.isEmpty || apps.contains(where: { $0.id == value })) })
                .onChange(of: appID) { value in
                    discovered = []
                    let saved = magic.connections.values.first { $0.appID == value }
                    branch = saved?.branch ?? ""
                    workflow = saved?.selectedWorkflowID ?? ""
                    result = nil
                }
            TextField("Ветка", text: $branch).onChange(of: branch) { _ in discovered = [] }
                .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
            TextField("ID workflow из codemagic.yaml", text: $workflow)
                .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
            if github.isConfigured, let repo = repository {
                Button("Загрузить workflow из GitHub") { discover(repo) }
                    .disabled(busy || branch.isEmpty)
            }
            if !discovered.isEmpty {
                persistentValuePicker(scope: "codemagic.branch|" + appID + "|" + branch,
                    currentScope: { "codemagic.branch|" + appID + "|" + branch }, title: L10n.text("Workflow ветки"),
                    choices: [("", L10n.text("Выберите"))] + discovered.map { ($0.id, $0.displayName) },
                    selection: $workflow, enabled: !busy,
                    validChoice: { value in !busy && (value.isEmpty || discovered.contains(where: { $0.id == value })) })
            } else if let saved = magic.connections.values.first(where: { $0.appID == appID }) {
                persistentValuePicker(scope: "codemagic.saved|" + appID, currentScope: { "codemagic.saved|" + appID },
                    title: L10n.text("Сохранённые workflow"), choices: saved.workflows.map { ($0.id, $0.displayName) },
                    selection: $workflow, enabled: !busy, validChoice: { value in
                        !busy && magic.connections.values.first(where: { $0.appID == appID })?.workflows.contains(where: { $0.id == value }) == true
                    })
            }
            if busy || loading { ProgressView() }
            Button("Запустить сборку") { launch() }
                .disabled(busy || loading || appID.isEmpty || branch.trimmingCharacters(in: .whitespaces).isEmpty ||
                          workflow.trimmingCharacters(in: .whitespaces).isEmpty)
            if let error { Text(error).foregroundStyle(.red) }
            if let result { Link("Открыть сборку и артефакты", destination: result) }
        }
        .onChange(of: pullRefreshRevision) { revision in
            if revision != nil && !busy && !loading { reload = UUID() }
        }
        .task(id: reload) {
            guard let token = magic.token else { return }
            loading = true
            defer { loading = false }
            error = nil
            do {
                apps = try await CodemagicClient(token: token).apps()
                if !apps.contains(where: { $0.id == appID }) { appID = "" }
                if apps.isEmpty { error = "В Codemagic пока нет приложений" }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func discover(_ repo: String) {
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                discovered = try await magic.githubWorkflows(repo: repo, branch: branch)
                if !discovered.contains(where: { $0.id == workflow }) { workflow = "" }
                if discovered.isEmpty { error = "В этой ветке нет workflow Codemagic" }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func launch() {
        guard !busy, let token = magic.token, apps.contains(where: { $0.id == appID }) else { return }
        busy = true
        error = nil
        result = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let id = try await CodemagicClient(token: token).startBuild(appID: appID,
                    workflowID: workflow.trimmingCharacters(in: .whitespaces),
                    branch: branch.trimmingCharacters(in: .whitespaces))
                result = CodemagicClient.buildURL(appID: appID, buildID: id)
            } catch { self.error = error.localizedDescription }
        }
    }
}
