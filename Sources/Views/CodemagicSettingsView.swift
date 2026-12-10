import SwiftUI

struct CodemagicSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var codemagic = CodemagicStore.shared

    @State private var tokenField = ""
    @State private var showToken = false

    private let docsURL = URL(string: "https://codemagic.io/api/v3/schema")!
    private let createAppURL = URL(string: "https://codemagic.io/apps")!

    var body: some View {
        List {
            tokenSection

            if codemagic.isConnected {
                accountSection
                projectsSection
            }

            Section {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Куда уходят данные", systemImage: "lock.shield")
                        .font(.footnote.weight(.semibold))
                    Text("Codemagic API token хранится в Keychain на устройстве и используется только для api.codemagic.io. Настройки проектов и ссылки на сборки можно включить в зашифрованный архив MEGA.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Connect Codemagic")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if codemagic.isConnected && codemagic.apps.isEmpty {
                Task { await codemagic.refreshApps() }
            }
        }
    }

    private var tokenSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "key")
                    .foregroundStyle(.secondary)
                if showToken {
                    TextField(codemagic.isConnected ? "Вставьте новый токен, чтобы заменить" : "Codemagic API token", text: $tokenField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField(codemagic.isConnected ? "Токен сохранён" : "Codemagic API token", text: $tokenField)
                }
                Button {
                    showToken.toggle()
                } label: {
                    Image(systemName: showToken ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showToken ? "Скрыть токен" : "Показать токен")
            }

            Button {
                Task { @MainActor in
                    if await codemagic.connect(token: tokenField) {
                        tokenField = ""
                    }
                }
            } label: {
                HStack {
                    if codemagic.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(codemagic.isBusy ? "Проверяем…" : (codemagic.isConnected ? "Обновить токен" : "Подключить Codemagic"))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
            .disabled(codemagic.isBusy || tokenField.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if let error = codemagic.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
            }
        } header: {
            Text("API token")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Токен создаётся в Codemagic → Account settings → API token. App ID подтягивается автоматически из API; workflow выбирается после привязки проекта.")
                Link("Документация Codemagic API v3", destination: docsURL)
            }
            .font(.caption2)
        }
    }

    private var accountSection: some View {
        Section {
            LabeledContent("Аккаунт") {
                Text(codemagic.isConnected ? "Codemagic подключён" : "Не подключён")
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Приложений в API") {
                Text("\(codemagic.apps.count)")
                    .foregroundStyle(.secondary)
            }

            Button {
                Task { await codemagic.refreshApps() }
            } label: {
                HStack {
                    Label("Обновить список приложений", systemImage: "arrow.clockwise")
                    Spacer()
                    if codemagic.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(codemagic.isBusy)

            Button(role: .destructive) {
                codemagic.disconnect()
            } label: {
                Label("Отключить Codemagic", systemImage: "xmark.circle")
            }
        } header: {
            Text("Подключение")
        }
    }

    private var projectsSection: some View {
        Section {
            if store.projects.isEmpty {
                Text("Проекты OpenCode ещё не загружены.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.projects) { project in
                    CodemagicProjectRow(project: project, codemagic: codemagic)
                }
            }

            Link(destination: createAppURL) {
                Label("Создать новый проект в Codemagic", systemImage: "plus.rectangle.on.folder")
            }
        } header: {
            Text("Проекты")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Сначала выберите приложение Codemagic для проекта OpenCode — App ID берётся из API. После этого появится выбор workflow: список загружается из Codemagic, либо можно ввести ID вручную.")
                Text("API v3 не создаёт приложения: новый проект добавляется в Codemagic через веб-интерфейс и авторизацию GitHub. После создания нажмите «Обновить список приложений» — он сразу появится здесь.")
            }
            .font(.caption2)
        }
    }
}

private struct CodemagicProjectRow: View {
    let project: Project
    @ObservedObject var codemagic: CodemagicStore

    @State private var workflowText = ""
    @State private var branchText = "main"
    @State private var workflows: [CodemagicWorkflow] = []
    @State private var isLoadingWorkflows = false

    private var config: CodemagicProjectConfig? {
        codemagic.configs[project.canonical]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.displayName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(project.canonical)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                if config?.isComplete == true {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.success)
                }
            }

            Menu {
                Button {
                    codemagic.bind(project: project, app: nil)
                } label: {
                    Label("Не выбран", systemImage: "minus.circle")
                }

                if codemagic.apps.isEmpty {
                    Text("Приложения не загружены")
                } else {
                    Divider()
                    ForEach(codemagic.apps) { app in
                        Button {
                            codemagic.bind(project: project, app: app)
                        } label: {
                            if config?.appID == app.id {
                                Label(app.name, systemImage: "checkmark")
                            } else {
                                Text(app.name)
                            }
                        }
                    }
                }

                Divider()
                Link(destination: URL(string: "https://codemagic.io/apps")!) {
                    Label("Создать новый…", systemImage: "plus")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "shippingbox")
                    Text(appLabel)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(config == nil ? Color.secondary : AppTheme.accent)
            }

            if let config, !config.appID.isEmpty {
                Divider()

                HStack(spacing: 6) {
                    Image(systemName: "gearshape.2")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("Workflow ID", text: $workflowText)
                        .font(.system(.caption, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { saveWorkflow() }
                    if isLoadingWorkflows {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Menu {
                            if workflows.isEmpty {
                                Text("Workflow не найдены")
                            } else {
                                ForEach(workflows) { workflow in
                                    Button {
                                        workflowText = workflow.id
                                        saveWorkflow()
                                    } label: {
                                        if workflow.id == config.workflowID {
                                            Label(workflow.displayName, systemImage: "checkmark")
                                        } else {
                                            Text(workflow.displayName)
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button("Ввести вручную") {
                                saveWorkflow()
                            }
                        } label: {
                            Image(systemName: "list.bullet")
                                .font(.caption)
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("Ветка", text: $branchText)
                        .font(.system(.caption, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { saveBranch() }
                }
            }
        }
        .padding(.vertical, 3)
        .onAppear {
            workflowText = config?.workflowID ?? codemagic.rememberedWorkflows[project.canonical] ?? ""
            branchText = config?.branch ?? "main"
            if config?.appID.isEmpty == false {
                loadWorkflows(config?.appID ?? "")
            }
        }
        .onChange(of: config?.appID) { appID in
            guard let appID, !appID.isEmpty else {
                workflows = []
                return
            }
            workflowText = config?.workflowID ?? codemagic.rememberedWorkflows[project.canonical] ?? ""
            branchText = config?.branch ?? "main"
            loadWorkflows(appID)
        }
        .onChange(of: config?.workflowID) { value in
            if let value, !value.isEmpty, workflowText != value {
                workflowText = value
            }
        }
    }

    private var appLabel: String {
        guard let config else { return "Выбрать приложение" }
        let name = config.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? config.appID : name
    }

    private func saveWorkflow() {
        let trimmed = workflowText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        codemagic.setWorkflow(trimmed, for: project)
    }

    private func saveBranch() {
        let trimmed = branchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        codemagic.setBranch(trimmed, for: project)
    }

    private func loadWorkflows(_ appID: String) {
        guard !appID.isEmpty else { return }
        isLoadingWorkflows = true
        Task { @MainActor in
            workflows = await codemagic.workflows(appID: appID)
            isLoadingWorkflows = false
            if workflowText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let first = workflows.first {
                workflowText = first.id
                codemagic.setWorkflow(first.id, for: project)
            }
        }
    }
}
