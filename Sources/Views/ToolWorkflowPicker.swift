import SwiftUI
import Foundation

/// Project-scoped Orchestrator. The user reviews and explicitly drafts a
/// recipe. The ordinary composer Send path owns all actual execution.
struct ToolWorkflowPicker: View {
    let api: CodexGateway?
    let project: String
    let current: () -> Bool
    let onDraft: (String) -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var files: [String] = []
    @State private var selected: ToolWorkflow?
    @State private var draft = ToolWorkflow(steps: [.init()])
    @State private var editing = false
    @State private var loading = false
    @State private var saving = false
    @State private var error = ""
    @State private var catalog: CodexJSON?
    @State private var projectCommands: [String]?
    @State private var profile: UUID?
    @State private var auth = ""
    @State private var importScope = ""

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    var body: some View {
        NavigationStack {
            List {
                if editing { editor }
                else if let selected { details(selected) }
                else { library }
                if loading || saving { ProgressView().frame(maxWidth: .infinity) }
                if !error.isEmpty { Text(verbatim: error).font(.caption).foregroundStyle(AppTheme.danger) }
            }
            .settingsSurface()
            .navigationTitle(t("Сценарии", "Workflows", "Сценарії"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if editing || selected != nil {
                            editing = false; selected = nil; error = ""
                        } else { dismiss() }
                    } label: {
                        Text(editing || selected != nil ? t("Назад", "Back", "Назад") : t("Закрыть", "Close", "Закрити"))
                            .accentActionForeground(minimumContrast: 4.5)
                    }.disabled(saving)
                }
            }
            .interactiveDismissDisabled(saving)
            .task {
                profile = EngineRegistry.shared.activeProfile?.id
                auth = api?.nativeAuthScope ?? store.menuReceiptScope
                importScope = api?.nativeAuthScope ?? store.workspaceImportScope
                await refresh()
            }
            .onChange(of: current()) { value in
                if !value { dismiss() }
            }
        }
    }

    private var library: some View {
        Group {
            Section {
                IntegrationDetailHeader(title: "Orchestrator", detail: t("Сценарии объединяют CLI, MCP, API и команды проекта. Они хранятся в самом проекте и запускаются только через отправку в чат.", "Workflows combine CLI, MCP, APIs and project commands. They live in the project and run only when sent in chat.", "Сценарії об’єднують CLI, MCP, API та команди проєкту. Вони зберігаються в проєкті й запускаються лише через надсилання в чат."), symbol: "arrow.triangle.branch", metadata: .init(hashtags: ["#cli", "#mcp", "#workflow"]), embeddedInSection: true)
                Button {
                    draft = ToolWorkflow(steps: [.init()]); editing = true; error = ""
                } label: {
                    Label(t("Создать сценарий", "Create workflow", "Створити сценарій"), systemImage: "plus")
                }.disabled(!scopeIsCurrent || loading)
                Button {
                    Task { await refresh() }
                } label: {
                    Label(t("Обновить", "Refresh", "Оновити"), systemImage: "arrow.clockwise")
                }.disabled(loading || !scopeIsCurrent)
            }
            Section {
                if files.isEmpty && !loading && error.isEmpty {
                    Text(t("Нет сохранённых сценариев", "No saved workflows", "Немає збережених сценаріїв")).foregroundStyle(.secondary)
                }
                ForEach(files, id: \.self) { file in
                    Button {
                        Task { await inspect(file) }
                    } label: {
                        Label(ToolWorkflow.id(from: file) ?? "", systemImage: "arrow.triangle.branch")
                    }.disabled(loading || !scopeIsCurrent)
                }
            } header: { Text(t("Проект", "Project", "Проєкт")) }
        }
    }

    private func details(_ recipe: ToolWorkflow) -> some View {
        let blocked = recipe.steps.compactMap { unavailableReason($0) }
        return Group {
            Section {
                Text(verbatim: recipe.title).font(.headline)
                Text(verbatim: recipe.fileName).font(.caption.monospaced()).foregroundStyle(.secondary)
                Text(t("Просмотрите каждый шаг. Подключение инструментов и разрешения проверяются при выполнении; отправка сценария не подтверждает внешние действия.", "Review every step. Tool availability and permissions are checked at execution; sending a workflow does not approve external actions.", "Перегляньте кожен крок. Доступність інструментів і дозволи перевіряються під час виконання; надсилання сценарію не підтверджує зовнішні дії.")).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(Array(recipe.steps.enumerated()), id: \.offset) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: "\(row.offset + 1). \(row.element.kind.label)").font(.caption).foregroundStyle(AppTheme.accent)
                        Text(verbatim: row.element.reference + (row.element.tool.map { " / " + $0 } ?? "")).font(.body.monospaced()).textSelection(.enabled)
                        Text(verbatim: row.element.task).font(.subheadline).textSelection(.enabled)
                        Label(unavailableReason(row.element) ?? t("Проверяется при запуске", "Checked at execution", "Перевіряється під час запуску"),
                              systemImage: unavailableReason(row.element) == nil ? "clock" : "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(unavailableReason(row.element) == nil ? Color.secondary : AppTheme.danger)
                    }
                }
            } header: { Text(t("Порядок выполнения", "Execution order", "Порядок виконання")) }
            Section {
                Button {
                    guard scopeIsCurrent, blocked.isEmpty, let prompt = recipe.launchMessage else { return }
                    // Do not auto-send; the existing access controls and chat
                    // send path handle the user's explicit subsequent action.
                    onDraft(prompt)
                    dismiss()
                } label: {
                    Label(t("Вставить сценарий в сообщение", "Draft workflow message", "Вставити сценарій у повідомлення"), systemImage: "arrow.up.circle.fill")
                }.disabled(!blocked.isEmpty || !scopeIsCurrent || loading)
                Button {
                    guard scopeIsCurrent else { return }
                    draft = recipe
                    draft.id = ""
                    editing = true
                } label: {
                    Label(t("Создать копию", "Create copy", "Створити копію"), systemImage: "plus.square.on.square")
                }
                Text(t("После отправки ход выполнения будет виден в обычном процессе чата. Сценарий не имеет автоматического запуска, повторов или собственного статуса «выполнено».", "After sending, actual tool calls appear in the normal chat process. Workflows do not auto-run, retry or claim a separate completed status.", "Після надсилання реальні виклики буде видно у звичайному процесі чату. Сценарій не має автозапуску, повторів або власного статусу «виконано».")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var editor: some View {
        Group {
            Section {
                TextField("ID (report-workflow)", text: $draft.id).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField(t("Название", "Title", "Назва"), text: $draft.title)
                Text(t("Файл будет записан в текущий проект без перезаписи существующего файла. Указывайте только имена инструментов и цели; без секретов, URL и исполняемого кода.", "The file is saved to this project without overwriting. Use only tool references and goals; no secrets, URLs or executable code.", "Файл буде записано до поточного проєкту без перезапису. Указуйте лише назви інструментів і цілі; без секретів, URL та виконуваного коду.")).foregroundStyle(.secondary).font(.caption)
            }
            ForEach(draft.steps.indices, id: \.self) { index in
                stepEditor(index)
            }
            Section {
                Button {
                    if draft.steps.count < ToolWorkflow.maximumSteps { draft.steps.append(.init()) }
                } label: { Label(t("Добавить шаг", "Add step", "Додати крок"), systemImage: "plus") }
                    .disabled(draft.steps.count >= ToolWorkflow.maximumSteps || saving)
                Button {
                    Task { await save() }
                } label: {
                    Label(t("Сохранить в проект", "Save to project", "Зберегти в проєкт"), systemImage: "folder.badge.plus")
                        .font(.headline)
                }.disabled(draft.encoded() == nil || !scopeIsCurrent || saving || loading)
            }
        }.disabled(saving)
    }

    private func stepEditor(_ index: Int) -> some View {
        Section {
            Picker(t("Тип", "Type", "Тип"), selection: Binding(get: { step(at: index).kind }, set: { new in
                guard draft.steps.indices.contains(index), draft.steps[index].kind != new else { return }
                draft.steps[index].kind = new; draft.steps[index].reference = ""
                draft.steps[index].tool = new == .mcp ? "" : nil
            })) {
                ForEach(ToolWorkflow.Kind.allCases) { kind in Text(kind.label).tag(kind) }
            }
            .pickerStyle(.segmented)
            TextField(referencePlaceholder(step(at: index).kind), text: stepBinding(index, \.reference, fallback: ""))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if step(at: index).kind == .mcp {
                TextField(t("Точное имя MCP-инструмента", "Exact MCP tool name", "Точна назва MCP-інструмента"), text: Binding(
                    get: { draft.steps.indices.contains(index) ? draft.steps[index].tool ?? "" : "" },
                    set: { if draft.steps.indices.contains(index) { draft.steps[index].tool = $0 } }
                )).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            TextField(t("Что сделать", "Task goal", "Що зробити"), text: stepBinding(index, \.task, fallback: ""))
            let suggestions = knownReferences(step(at: index).kind)
            if !suggestions.isEmpty {
                let match = step(at: index).reference.lowercased()
                let shown = Array(suggestions.filter { match.isEmpty || $0.contains(match) }.prefix(8))
                if !shown.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(shown, id: \.self) { value in
                                Button(value) { if draft.steps.indices.contains(index) { draft.steps[index].reference = value } }
                                    .buttonStyle(.bordered).font(.caption.monospaced())
                            }
                        }
                    }
                }
            }
            HStack {
                if index > 0 {
                    Button { if draft.steps.indices.contains(index), index > 0 { draft.steps.swapAt(index, index - 1) } } label: { Image(systemName: "arrow.up") }.buttonStyle(.borderless)
                }
                if index + 1 < draft.steps.count {
                    Button { if draft.steps.indices.contains(index), index + 1 < draft.steps.count { draft.steps.swapAt(index, index + 1) } } label: { Image(systemName: "arrow.down") }.buttonStyle(.borderless)
                }
                Spacer()
                if draft.steps.count > 1 {
                    Button(role: .destructive) { if draft.steps.indices.contains(index), draft.steps.count > 1 { draft.steps.remove(at: index) } } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
            }
        } header: { Text(verbatim: t("Шаг", "Step", "Крок") + " \(index+1)") }
    }

    private func step(at index: Int) -> ToolWorkflow.Step {
        draft.steps.indices.contains(index) ? draft.steps[index] : .init()
    }

    private func stepBinding<Value>(_ index: Int, _ field: WritableKeyPath<ToolWorkflow.Step, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { draft.steps.indices.contains(index) ? draft.steps[index][keyPath: field] : fallback },
                set: { value in if draft.steps.indices.contains(index) { draft.steps[index][keyPath: field] = value } })
    }

    private func referencePlaceholder(_ kind: ToolWorkflow.Kind) -> String {
        switch kind {
        case .cli: return "CLI Hub ID"
        case .mcp: return t("Имя зарегистрированного MCP", "Registered MCP alias", "Назва зареєстрованого MCP")
        case .api: return t("Имя сохранённой API-команды", "Saved API command alias", "Назва збереженої API-команди")
        case .command: return "OPENED-COMMANDS/<id>.md — ID"
        }
    }

    private func knownReferences(_ kind: ToolWorkflow.Kind) -> [String] {
        switch kind {
        case .cli: return CLIHubCatalog.tools.filter(\.canInstall).map(\.id).sorted()
        case .mcp: return (catalog?["mcp"] as? [CodexJSON] ?? []).compactMap { $0["name"] as? String }.filter(ToolWorkflow.validID).sorted()
        case .api: return (catalog?["commands"] as? [CodexJSON] ?? []).filter { $0["service"] is String }.compactMap { $0["name"] as? String }.filter(ToolWorkflow.validID).sorted()
        case .command: return projectCommands ?? []
        }
    }
    private func unavailableReason(_ step: ToolWorkflow.Step) -> String? {
        if step.kind == .cli, CLIHubCatalog.tool(step.reference)?.canInstall != true {
            return t("CLI нет в поддерживаемом каталоге", "CLI not in supported catalog", "CLI немає в підтримуваному каталозі")
        }
        if (step.kind == .mcp || step.kind == .api), catalog != nil, !knownReferences(step.kind).contains(step.reference) {
            return t("Нет зарегистрированной записи на этом движке", "No registered entry on this engine", "Немає зареєстрованого запису на цьому рушії")
        }
        if step.kind == .command, let projectCommands, !projectCommands.contains(step.reference) {
            return t("Команда не найдена в текущем проекте", "Command not found in this project", "Команду не знайдено в поточному проєкті")
        }
        return nil
    }

    private var scopeIsCurrent: Bool {
        current() && !auth.isEmpty && profile != nil
            && EngineRegistry.shared.activeProfile?.id == profile
            && (api?.isNetworkActive ?? store.isNetworkActive)
            && (api?.nativeAuthScope ?? store.menuReceiptScope) == auth
            && (api?.nativeAuthScope ?? store.workspaceImportScope) == importScope
    }

    @MainActor private func check() throws {
        try Task.checkCancellation()
        guard scopeIsCurrent else { throw CancellationError() }
    }

    @MainActor private func refresh() async {
        guard !loading, !saving else { return }
        loading = true; error = ""; files = []; catalog = nil; projectCommands = nil
        defer { loading = false }
        do {
            try check()
            let names: [String]
            if let api {
                let rows = try await api.workspaceDirectory(path: project)
                names = rows.compactMap { row in
                    guard row["isFile"] as? Bool == true else { return nil }
                    return row["fileName"] as? String
                }
            } else {
                let rows = try await store.listWorkspaceFiles(directory: project, path: "")
                names = rows.filter { !$0.isDirectory }.map(\.path)
            }
            try check()
            files = Array(Set(names.filter { ToolWorkflow.id(from: $0) != nil }).sorted().prefix(100))
            // Read catalog metadata only; no invocation, authentication material
            // or external MCP calls. Failure leaves availability unverified.
            let metadata: CodexJSON?
            if let api { metadata = try? await api.call("custom/list", allowWakeRetry: false) }
            else { metadata = try? await store.agentMemoryList() }
            try check()
            if let metadata, metadata["mcp"] is [CodexJSON], metadata["commands"] is [CodexJSON] {
                catalog = metadata
            }
            let commandNotes: [String]?
            if let api {
                commandNotes = try? await api.workspaceDirectory(path: (project as NSString).appendingPathComponent("OPENED-COMMANDS")).compactMap { row in
                    row["isFile"] as? Bool == true ? row["fileName"] as? String : nil
                }
            } else {
                commandNotes = try? await store.listWorkspaceFiles(directory: project, path: "OPENED-COMMANDS").compactMap { entry in
                    guard !entry.isDirectory, entry.path.hasPrefix("OPENED-COMMANDS/") else { return nil }
                    return String(entry.path.dropFirst("OPENED-COMMANDS/".count))
                }
            }
            try check()
            projectCommands = commandNotes.map { names in
                Array(Set(names.compactMap { name in
                    guard name.hasSuffix(".md") else { return nil as String? }
                    let id = String(name.dropLast(3))
                    return ToolWorkflow.validID(id) ? id : nil
                })).sorted()
            }
        } catch {
            if scopeIsCurrent { self.error = t("Не удалось открыть сценарии проекта. Проверьте сервер.", "Could not open project workflows. Check the server.", "Не вдалося відкрити сценарії проєкту. Перевірте сервер.") }
        }
    }

    @MainActor private func read(_ file: String) async throws -> ToolWorkflow {
        try check()
        guard ToolWorkflow.id(from: file) != nil else { throw WorkspaceError.invalidPath }
        let bytes: Data
        if let api {
            let info = try await api.call("workspace/attachmentInfo", ["project": project, "path": file], allowWakeRetry: false)
            try check()
            guard let size = info["size"] as? Int, (1...ToolWorkflow.maximumBytes).contains(size),
                  let version = info["version"] as? String, !version.isEmpty, version.utf8.count <= 256 else { throw WorkspaceError.unavailable }
            let result = try await api.call("workspace/attachmentChunk", ["project": project, "path": file, "version": version, "offset": 0, "count": size], allowWakeRetry: false)
            guard result["offset"] as? Int == size, let raw = result["dataBase64"] as? String, raw.utf8.count <= ((size+2)/3)*4,
                  let data = Data(base64Encoded: raw), data.count == size else { throw WorkspaceError.unavailable }
            bytes = data
        } else {
            let info = try await store.projectAttachmentInfo(directory: project, path: file)
            try check()
            guard info.size > 0, info.size <= Int64(ToolWorkflow.maximumBytes) else { throw WorkspaceError.unavailable }
            bytes = try await store.projectAttachmentChunk(directory: project, path: file, info: info, offset: 0, count: Int(info.size))
            guard Int64(bytes.count) == info.size else { throw WorkspaceError.unavailable }
        }
        try check()
        guard let recipe = ToolWorkflow.parse(bytes, file: file) else { throw WorkspaceError.unavailable }
        return recipe
    }

    @MainActor private func inspect(_ file: String) async {
        guard !loading, files.contains(file) else { return }
        loading = true; error = ""
        defer { loading = false }
        do { selected = try await read(file) }
        catch {
            if scopeIsCurrent { self.error = t("Сценарий повреждён, имеет другой формат или недоступен. Обновите сервер и проверьте файл.", "Workflow is invalid or unavailable. Update the server and check the file.", "Сценарій пошкоджений, має інший формат або недоступний. Оновіть сервер і перевірте файл.") }
        }
    }

    @MainActor private func save() async {
        guard !loading, !saving, let data = draft.encoded(), scopeIsCurrent else { return }
        let recipe = draft
        saving = true; error = ""
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("opened-workflow-"+UUID().uuidString)
        defer { saving = false; try? FileManager.default.removeItem(at: temporary) }
        let reader = WorkspaceImportReader(temporary)
        do {
            try check()
            guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600, .protectionKey: FileProtectionType.complete]) else { throw WorkspaceError.unavailable }
            let size = try await reader.prepare()
            try check()
            guard size == Int64(data.count) else { throw WorkspaceError.unavailable }
            if let api {
                try await api.importWorkspaceFile(path: (project as NSString).appendingPathComponent(recipe.fileName), fullAccess: false, expectedScope: importScope, reader: reader, size: size) { _ in }
            } else {
                try await store.importWorkspaceFile(directory: project, path: recipe.fileName, expectedScope: importScope, reader: reader, size: size) { _ in }
            }
            await reader.close()
            try check()
            // Confirm exact new owner-authenticated file and bytes before claiming save.
            let received = try await read(recipe.fileName)
            guard received == recipe else { throw WorkspaceError.unavailable }
            files = Array(Set(files + [recipe.fileName])).sorted()
            selected = received; editing = false
        } catch {
            await reader.close()
            if scopeIsCurrent { self.error = t("Сохранение не подтверждено. Возможно, файл с этим ID уже существует. Обновите список, прежде чем повторять.", "Save not confirmed. This ID may already exist. Refresh the list before retrying.", "Збереження не підтверджено. Можливо, файл із цим ID вже існує. Оновіть список перед повтором.") }
        }
    }
}
