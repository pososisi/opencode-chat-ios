import SwiftUI

enum BuildHost {
    case openCode
    case codex(CodexGateway)
    case cloud

    var hasTerminal: Bool {
        if case .cloud = self { return false }
        return true
    }
}

private enum BuildProvider: String, CaseIterable {
    case actions = "GitHub Actions"
    case codemagic = "Codemagic"
    case xtool = "xtool"
    var icon: String {
        switch self {
        case .actions: return "arrow.triangle.branch"
        case .codemagic: return "cloud"
        case .xtool: return "terminal"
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

    private var options: [BuildProvider] {
        BuildProvider.allCases.filter { $0 != .actions || github.isConfigured }
    }

    private var selected: BuildProvider {
        if let provider = BuildProvider(rawValue: saved), options.contains(provider) {
            return provider
        }
        return magic.isConnected || !host.hasTerminal ? .codemagic : .xtool
    }

    var body: some View {
        List {
            Section("Где собрать приложение") {
                ForEach(options, id: \.self) { item in
                    Button { saved = item.rawValue } label: {
                        HStack {
                            Label(item.rawValue, systemImage: item.icon)
                            Spacer()
                            if selected == item { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(busy)
                }
            }
            if !github.isConfigured {
                NavigationLink("Подключить GitHub для Actions") { GitHubSettingsView() }
            }
            switch selected {
            case .actions: ActionsLauncher(busy: $busy)
            case .codemagic:
                if magic.isConnected { MagicLauncher(busy: $busy) }
                else { NavigationLink("Подключить Codemagic") { CodemagicSettingsView() } }
            case .xtool:
                if host.hasTerminal {
                    XtoolLauncher(host: host, initialDirectory: initialDirectory, busy: $busy)
                } else {
                    Text("Для xtool подключитесь к своему серверу OpenCode или Codex. В облаке OpenAI терминал недоступен.")
                }
            }
        }
        .scrollContentBackground(.hidden).background(AppBackdrop())
        .navigationTitle("Сборка приложений").navigationBarTitleDisplayMode(.inline)
    }
}

private struct ActionsLauncher: View {
    @Binding var busy: Bool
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
            Picker("Репозиторий", selection: $repo) {
                Text("Выберите").tag("")
                ForEach(github.repos) { Text($0.fullName).tag($0.fullName) }
            }
            .disabled(busy)
            .task(id: reload) {
                await github.refreshRepos()
                if !github.repos.contains(where: { $0.fullName == repo }) { repo = "" }
            }
            .task(id: repo + reload.uuidString) { await load() }
            if !repo.isEmpty {
                TextField("Ветка или тег", text: $branch)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).disabled(busy)
                Picker("Workflow", selection: $workflow) {
                    Text("Выберите").tag(nil as Int?)
                    ForEach(workflows) { Text($0.name).tag(Optional($0.id)) }
                }.disabled(busy)
            }
            if loading || github.isBusy || busy { ProgressView() }
            Button("Обновить список") { reload = UUID() }.disabled(busy || loading || github.isBusy)
            Button("Запустить workflow") { launch() }
                .disabled(busy || loading || workflow == nil || branch.trimmingCharacters(in: .whitespaces).isEmpty)
            if let issue = error ?? github.errorMessage { Text(issue).foregroundStyle(.red) }
            if let result { Link("Запрос принят · Открыть Actions", destination: result) }
        } header: { Text("GitHub Actions") } footer: {
            Text("Нужны workflow_dispatch без обязательных полей и право Actions на запись. Запуск использует выбранную ветку GitHub.")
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
        guard !busy, let workflow, let token = github.token,
              github.repos.contains(where: { $0.fullName == repo }) else { return }
        busy = true
        error = nil
        result = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                try await GitHubClient(token: token).dispatchWorkflow(fullName: repo, workflowID: workflow,
                                                                     ref: branch.trimmingCharacters(in: .whitespaces))
                result = URL(string: "https://github.com/\(repo)/actions")
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct MagicLauncher: View {
    @Binding var busy: Bool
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
            Picker("Приложение", selection: $appID) {
                Text("Выберите").tag("")
                ForEach(apps) { Text($0.name).tag($0.id) }
            }.disabled(busy || loading)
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
                Picker("Workflow ветки", selection: $workflow) {
                    Text("Выберите").tag("")
                    ForEach(discovered) { Text($0.displayName).tag($0.id) }
                }.disabled(busy)
            } else if let saved = magic.connections.values.first(where: { $0.appID == appID }) {
                Menu("Сохранённые workflow") {
                    ForEach(saved.workflows) { entry in
                        Button(entry.displayName) { workflow = entry.id }
                    }
                }.disabled(busy)
            }
            if busy || loading { ProgressView() }
            Button("Обновить список") { reload = UUID() }.disabled(busy || loading)
            Button("Запустить сборку") { launch() }
                .disabled(busy || loading || appID.isEmpty || branch.trimmingCharacters(in: .whitespaces).isEmpty ||
                          workflow.trimmingCharacters(in: .whitespaces).isEmpty)
            if let error { Text(error).foregroundStyle(.red) }
            if let result { Link("Открыть сборку и артефакты", destination: result) }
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
