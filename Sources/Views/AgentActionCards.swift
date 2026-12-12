import SwiftUI

struct CodemagicStartBuildCard: View {
    let project: Project?
    let sessionID: String
    let isConnected: Bool
    let onConnect: () -> Void

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var codemagic = CodemagicStore.shared

    @State private var isStarting = false
    @State private var errorText: String?

    private var connection: CodemagicProjectConnection? {
        codemagic.connection(for: project)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.14))
                Image(systemName: "hammer.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 6) {
                Text("Codemagic CI")
                    .font(.subheadline.weight(.semibold))

                Text(isConnected
                     ? "Агент просит запустить сборку в Codemagic."
                     : "Агент просит собрать приложение, но Codemagic ещё не подключён к проекту.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let errorText {
                    Text(errorText)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if isConnected, let connection {
                    if connection.workflows.isEmpty {
                        Text("В codemagic.yaml нет секции workflows.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if connection.workflows.count == 1 {
                        startButton(connection.workflows[0])
                    } else {
                        Menu {
                            ForEach(0..<connection.workflows.count, id: \.self) { index in
                                let workflow = connection.workflows[index]
                                Button(workflow.displayName) {
                                    start(workflow)
                                }
                            }
                        } label: {
                            startLabel
                        }
                        .disabled(isStarting)
                    }
                } else {
                    Button("Подключить Codemagic", action: onConnect)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accent)
                        .controlSize(.small)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppTheme.accent.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(AppTheme.accent.opacity(0.16), lineWidth: 0.8)
        )
    }

    private var startLabel: some View {
        HStack(spacing: 6) {
            if isStarting {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: "play.fill")
            }
            Text(isStarting ? "Запускаем…" : "Start build")
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func startButton(_ workflow: CodemagicWorkflow) -> some View {
        Button {
            start(workflow)
        } label: {
            startLabel
        }
        .buttonStyle(.borderedProminent)
        .tint(AppTheme.accent)
        .controlSize(.small)
        .disabled(isStarting)
    }

    private func start(_ workflow: CodemagicWorkflow) {
        guard let project, !isStarting else { return }
        isStarting = true
        errorText = nil

        Task { @MainActor in
            do {
                let build = try await codemagic.startBuild(
                    project: project,
                    sessionID: sessionID,
                    workflowID: workflow.id
                )
                isStarting = false
                AppHaptics.medium()
                guard let connection = codemagic.connection(for: project) else { return }
                let signal = AgentSignals.codemagicBuildStarted(
                    connection: connection,
                    build: build,
                    projectPath: project.canonical
                )
                Task { await store.notifyAgent(signal, sessionID: sessionID) }
            } catch {
                isStarting = false
                errorText = error.localizedDescription
            }
        }
    }
}

struct GitHubWorkflowActionCard: View {
    let project: Project?
    let sessionID: String
    let repo: String?
    let requestedFile: String?

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared

    @State private var workflows: [GitHubWorkflow] = []
    @State private var isLoading = true
    @State private var isStarting = false
    @State private var errorText: String?
    @State private var branch = ""

    private var activeWorkflows: [GitHubWorkflow] {
        let active = workflows.filter { ($0.state ?? "active") == "active" }
        return active.isEmpty ? workflows : active
    }

    private var target: GitHubWorkflow? {
        guard let requestedFile, !requestedFile.isEmpty else { return nil }
        return activeWorkflows.first {
            $0.fileName == requestedFile
                || $0.path == requestedFile
                || $0.name == requestedFile
                || $0.fileName == URL(fileURLWithPath: requestedFile).lastPathComponent
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 6) {
                Text("GitHub Actions")
                    .font(.subheadline.weight(.semibold))

                Text(descriptionText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                requestedLabel
                errorLabel
                actions
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppTheme.accent.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(AppTheme.accent.opacity(0.16), lineWidth: 0.8)
        )
        .task(id: repo ?? "") {
            await load()
        }
    }

    private var icon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(AppTheme.accent.opacity(0.14))
            Image(systemName: "play.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
        }
        .frame(width: 38, height: 38)
    }

    private var descriptionText: String {
        if let repo, !repo.isEmpty {
            return "Агент просит запустить workflow в \(repo)."
        }
        return "Сначала выберите репозиторий GitHub в меню «…»."
    }

    @ViewBuilder
    private var requestedLabel: some View {
        if let requestedFile, !requestedFile.isEmpty {
            Text(requestedFile)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var errorLabel: some View {
        if let errorText {
            Text(errorText)
                .font(.caption2)
                .foregroundStyle(AppTheme.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if repo != nil {
            if isLoading {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Читаем workflows…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else if activeWorkflows.isEmpty {
                Text("В репозитории нет доступных workflows в .github/workflows.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if let target {
                runButton(target, title: "Run workflow")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<activeWorkflows.count, id: \.self) { index in
                        Button {
                            run(activeWorkflows[index].fileName)
                        } label: {
                            Text(activeWorkflows[index].displayName)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isStarting)
                    }
                }
            }
        }
    }

    private func runLabel(title: String) -> some View {
        HStack(spacing: 6) {
            if isStarting {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: "play.fill")
            }
            Text(isStarting ? "Запускаем…" : title)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func runButton(_ workflow: GitHubWorkflow, title: String) -> some View {
        Button {
            run(workflow.fileName)
        } label: {
            runLabel(title: title)
        }
        .buttonStyle(.borderedProminent)
        .tint(AppTheme.accent)
        .controlSize(.small)
        .disabled(isStarting)
    }

    private func load() async {
        guard let repo, !repo.isEmpty else {
            isLoading = false
            return
        }
        isLoading = true
        errorText = nil
        branch = await github.defaultBranch(for: repo)
        do {
            workflows = try await github.workflows(repo: repo)
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func run(_ file: String) {
        guard let project, let repo, !isStarting else { return }
        isStarting = true
        errorText = nil

        Task { @MainActor in
            do {
                let record = try await github.runWorkflow(
                    project: project,
                    sessionID: sessionID,
                    requestedFile: file
                )
                isStarting = false
                AppHaptics.medium()
                let signal = AgentSignals.githubWorkflowStarted(
                    repo: repo,
                    workflowFile: record.workflowFile,
                    branch: record.branch,
                    runURL: record.url,
                    projectPath: project.canonical
                )
                Task { await store.notifyAgent(signal, sessionID: sessionID) }
            } catch {
                isStarting = false
                errorText = error.localizedDescription
            }
        }
    }
}

struct GitHubWorkflowSheet: View {
    let project: Project
    let sessionID: String

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var workflows: [GitHubWorkflow] = []
    @State private var selectedFile = ""
    @State private var branch = ""
    @State private var isLoading = true
    @State private var isStarting = false
    @State private var errorText: String?

    private var repo: String? {
        github.repo(for: project)
    }

    private var activeWorkflows: [GitHubWorkflow] {
        let active = workflows.filter { ($0.state ?? "active") == "active" }
        return active.isEmpty ? workflows : active
    }

    var body: some View {
        NavigationStack {
            List {
                if let repo {
                    Section("Репозиторий") {
                        LabeledContent("GitHub") {
                            Text(repo)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        LabeledContent("Ветка") {
                            Text(branch.isEmpty ? "по умолчанию" : branch)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section {
                        if isLoading {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Читаем workflows…")
                                    .foregroundStyle(.secondary)
                            }
                        } else if activeWorkflows.isEmpty {
                            Text("В репозитории нет доступных workflows в .github/workflows.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(0..<activeWorkflows.count, id: \.self) { index in
                                Button {
                                    selectedFile = activeWorkflows[index].fileName
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(activeWorkflows[index].name)
                                                .font(.body)
                                                .foregroundStyle(.primary)
                                            Text(activeWorkflows[index].path)
                                                .font(.system(.caption2, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 6)
                                        if activeWorkflows[index].fileName == selectedFile {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(AppTheme.accent)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        Text("Workflow")
                    } footer: {
                        Text("Запуск выполняется на GitHub Actions с токеном, который хранится на устройстве. Агент получает только имя workflow и ссылку на запуск.")
                    }

                    if let errorText {
                        Section {
                            Text(errorText)
                                .font(.caption)
                                .foregroundStyle(AppTheme.danger)
                        }
                    }

                    Section {
                        Button {
                            start()
                        } label: {
                            HStack {
                                if isStarting {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text(isStarting ? "Запускаем…" : "Run workflow")
                                    .font(.body.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accent)
                        .disabled(selectedFile.isEmpty || isStarting)
                    }
                } else {
                    Section {
                        Text("Сначала выберите репозиторий GitHub в меню «…».")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("GitHub Actions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        dismiss()
                    }
                }
            }
            .task {
                await load()
            }
        }
    }

    private func load() async {
        guard let repo else {
            isLoading = false
            return
        }
        isLoading = true
        errorText = nil
        branch = await github.defaultBranch(for: repo)
        do {
            workflows = try await github.workflows(repo: repo)
            if selectedFile.isEmpty {
                selectedFile = activeWorkflows.first?.fileName ?? ""
            }
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func start() {
        guard !selectedFile.isEmpty, !isStarting else { return }
        isStarting = true
        errorText = nil

        Task { @MainActor in
            do {
                let record = try await github.runWorkflow(
                    project: project,
                    sessionID: sessionID,
                    requestedFile: selectedFile
                )
                isStarting = false
                AppHaptics.medium()
                dismiss()
                let signal = AgentSignals.githubWorkflowStarted(
                    repo: record.repo,
                    workflowFile: record.workflowFile,
                    branch: record.branch,
                    runURL: record.url,
                    projectPath: project.canonical
                )
                Task { await store.notifyAgent(signal, sessionID: sessionID) }
            } catch {
                isStarting = false
                errorText = error.localizedDescription
            }
        }
    }
}
