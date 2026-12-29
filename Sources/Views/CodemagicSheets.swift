import SwiftUI

struct CodemagicSuggestionCard: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let repo: String
    let onConnect: () -> Void

    var body: some View {
        let _ = paletteRevision
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.14))
                Image(systemName: "hammer.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 5) {
                Text("Codemagic CI")
                    .font(.subheadline.weight(.semibold))

                ChatWordText(CatalogLanguage.text("Агент предлагает подключить сборки к ", "The agent suggests connecting builds to ", "Агент пропонує підключити збірки до ") + repo + ".", field: "codemagic.suggestion")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Подключить") {
                    onConnect()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .controlSize(.small)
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
}

struct CodemagicConnectSheet: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared
    @Environment(\.dismiss) private var dismiss

    let project: Project
    var sessionID: String?
    var syncOpenCodeInstructions = true

    @State private var isConnecting = false
    @State private var errorText: String?

    private var repo: String? {
        github.repo(for: project)
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Codemagic компилирует приложение у себя на машине", systemImage: "cloud")
                            .font(.subheadline.weight(.semibold))
                        Text("Агент не получит ваш ключ. Запросы к Codemagic отправляет Opened chat с вашего устройства.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Сборка запускается в облаке Codemagic по коду из GitHub. API-токен хранится в Keychain на устройстве.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }

                Section("Проект") {
                    LabeledContent("GitHub") {
                        Text(repo ?? "Репозиторий не выбран")
                            .foregroundStyle(repo == nil ? AppTheme.danger : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    LabeledContent("Workflow") {
                        Text("из codemagic.yaml")
                            .foregroundStyle(.secondary)
                    }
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
                        connect()
                    } label: {
                        HStack {
                            if isConnecting {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(LocalizedStringKey(isConnecting ? "Подключаем…" : "Подключить"))
                                .font(.body.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .nativeStretchActionButton()
                    .tint(AppTheme.accent)
                    .disabled(isConnecting || repo == nil || !codemagic.isAvailable)
                } footer: {
                    if !codemagic.isAvailable {
                        Text("Сначала подключите GitHub и Codemagic API token в настройках.")
                    } else if repo == nil {
                        Text("Сначала выберите репозиторий GitHub в меню «…».")
                    } else {
                        Text("Приложение Codemagic будет найдено по репозиторию GitHub. Если его ещё нет в Codemagic, Opened chat попробует добавить публичный репозиторий автоматически.")
                    }
                }
            }
            .integrationSurface()
            .scrollIndicators(.hidden)
            .navigationTitle(Text("Подключить Codemagic"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }
                }
            }
        }
        .integrationSheetBackdrop()
    }

    private func connect() {
        guard repo != nil else {
            errorText = CodemagicError.repositoryRequired.errorDescription
            return
        }
        isConnecting = true
        errorText = nil

        Task { @MainActor in
            defer { isConnecting = false }
            do {
                let connection = try await codemagic.connectProject(project)
                if syncOpenCodeInstructions {
                    await store.syncProjectInstructions(project: project)
                }
                AppHaptics.medium()
                dismiss()
                if let sessionID {
                    let signal = AgentSignals.codemagicConnected(
                        connection,
                        projectPath: project.canonical
                    )
                    Task { await store.notifyAgent(signal, sessionID: sessionID) }
                }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

struct CodemagicBuildSheet: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let project: Project
    let sessionID: String?

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var codemagic = CodemagicStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedWorkflowID = ""
    @State private var isStarting = false
    @State private var isRefreshing = false
    @State private var errorText: String?
    @State private var buildResult: CodemagicBuildLink?

    private var connection: CodemagicProjectConnection? {
        codemagic.connection(for: project)
    }

    private var canStart: Bool {
        guard let connection else { return false }
        return connection.workflows.contains { $0.id == selectedWorkflowID }
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            List {
                if let connection {
                    Section("Приложение") {
                        LabeledContent("Codemagic") {
                            Text(connection.appName.isEmpty ? connection.appID : connection.appName)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        LabeledContent("GitHub") {
                            Text(connection.repo)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        LabeledContent("Ветка") {
                            Text(connection.branch)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section {
                        if connection.workflows.isEmpty {
                            Text("В репозитории нет workflow. Добавьте codemagic.yaml с секцией workflows и обновите список.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(connection.workflows) { workflow in
                                Button {
                                    selectedWorkflowID = workflow.id
                                    codemagic.selectWorkflow(workflow.id, for: project)
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(workflow.name?.isEmpty == false ? workflow.name! : workflow.id)
                                                .font(.body)
                                                .foregroundStyle(.primary)
                                            Text(workflow.id)
                                                .font(.system(.caption2, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 6)
                                        if workflow.id == selectedWorkflowID {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(AppTheme.accent)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Button {
                            refresh()
                        } label: {
                            HStack {
                                Label("Обновить из codemagic.yaml", systemImage: "arrow.clockwise")
                                Spacer()
                                if isRefreshing {
                                    ProgressView()
                                        .controlSize(.mini)
                                }
                            }
                        }
                        .disabled(isRefreshing || isStarting)
                    } header: {
                        Text("Workflow")
                    } footer: {
                        Text("Список читается из codemagic.yaml или codemagic.yml в ветке GitHub по умолчанию.")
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
                                Text(LocalizedStringKey(isStarting ? "Запускаем…" : "Запустить сборку"))
                                    .font(.body.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .nativeStretchActionButton()
                        .tint(AppTheme.accent)
                        .disabled(!canStart || isStarting || isRefreshing)
                    }
                    if let buildResult {
                        Section {
                            Label(buildResult.id, systemImage: "checkmark.circle")
                            if let url = buildResult.url {
                                Link(CatalogLanguage.text("Открыть сборку и артефакты", "Open build and artifacts", "Відкрити збірку та артефакти"), destination: url)
                            }
                        } header: {
                            Text(verbatim: CatalogLanguage.text("Запрос принят", "Build requested", "Запит прийнято"))
                        }
                    }
                } else {
                    Section {
                        Text("Codemagic не подключён к этому проекту.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .integrationSurface()
            .scrollIndicators(.hidden)
            .navigationTitle(Text("Сборка Codemagic"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) }
                }
            }
            .onAppear {
                selectedWorkflowID = connection?.selectedWorkflowID ?? connection?.workflows.first?.id ?? ""
            }
        }
        .integrationSheetBackdrop()
    }

    private func refresh() {
        isRefreshing = true
        errorText = nil

        Task { @MainActor in
            defer { isRefreshing = false }
            do {
                let refreshed = try await codemagic.refreshProject(project)
                if !refreshed.workflows.contains(where: { $0.id == selectedWorkflowID }) {
                    selectedWorkflowID = refreshed.workflows.first?.id ?? ""
                }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func start() {
        guard canStart, !isStarting, !isRefreshing else { return }
        isStarting = true
        errorText = nil
        buildResult = nil

        Task { @MainActor in
            defer { isStarting = false }
            do {
                let build = try await codemagic.startBuild(
                    project: project,
                    sessionID: sessionID,
                    workflowID: selectedWorkflowID
                )
                AppHaptics.medium()
                if let sessionID, !sessionID.isEmpty, let connection = codemagic.connection(for: project) {
                    dismiss()
                    let signal = AgentSignals.codemagicBuildStarted(
                        connection: connection,
                        build: build,
                        projectPath: project.canonical
                    )
                    Task { await store.notifyAgent(signal, sessionID: sessionID) }
                } else {
                    buildResult = build
                }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}
