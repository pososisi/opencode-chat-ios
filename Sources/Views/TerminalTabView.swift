import SwiftUI
import Foundation

/// A small command runner for the OpenCode server. The server executes one
/// non-interactive command at a time and captures stdout/stderr to a paged
/// output file, so the screen polls the page cursor while the command runs.
struct TerminalTabView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let codex: CodexGateway?
    let projectDirectory: String
    let embedsNavigation: Bool

    init(codex: CodexGateway? = nil, projectDirectory: String = "", embedsNavigation: Bool = true) {
        self.codex = codex
        self.projectDirectory = projectDirectory
        self.embedsNavigation = embedsNavigation
    }

    @State private var codexDirectory = ""
    @State private var lastProjectDirectory: String?
    @State private var direct = false
    @State private var confirmDirect = false
    @State private var showUpgrade = false
    @State private var pendingDirectory: String?
    @State private var pendingDirectoryCommand = ""
    @State private var askDirectory = false
    @State private var directoryInput = ""
    @State private var sendingInput = false

    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey("openedchat.selected.project") ?? "openedchat.selected.project") private var selectedProjectID = ""
    @State private var storedDirectory = ""
    private var openCodeProject: String {
        store.visibleProjects.first(where: { $0.id == selectedProjectID })?.canonical ?? store.visibleProjects.first?.canonical ?? store.terminalDirectories().first ?? "/"
    }
    private var desiredProject: String { codex == nil ? openCodeProject : projectDirectory }

    @State private var entries: [TerminalEntry] = []
    @State private var input = ""
    @State private var history: [String] = []
    @State private var activeEntryID: UUID?
    @State private var activeShellID: String?
    @State private var activeDirectory = ""
    @State private var runTask: Task<Void, Never>?
    @State private var isChangingDirectory = false
    @State private var directoryEpoch = UUID()
    @State private var stopRequested = false
    @FocusState private var inputFocused: Bool

    private var directory: String {
        if let codex { return codexDirectory.isEmpty ? (projectDirectory.isEmpty ? codex.cwd : projectDirectory) : codexDirectory }
        let value = storedDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { return value }
        return openCodeProject
    }

    private var directoryTitle: String {
        if codex != nil { return directory == "/" ? L10n.text("Корень сервера") : ProjectLayout.title(directory) }
        if directory == "/" { return "Корень сервера" }
        if let project = store.projects.first(where: { $0.canonical == directory }) {
            return project.displayName
        }
        return URL(fileURLWithPath: directory).lastPathComponent
    }

    private var isRunning: Bool {
        activeEntryID != nil
    }

    private var canRun: Bool {
        isRunning || !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let _ = paletteRevision
        if embedsNavigation {
            NavigationStack { terminalBody }
        } else {
            terminalBody
        }
    }

    private var terminalBody: some View {
            VStack(spacing: 0) {
                directoryBar
                if direct || codex != nil {
                    if direct {
                        Label("Прямая оболочка · полный доступ пользователя сервера", systemImage: "exclamationmark.shield")
                            .font(.caption2).foregroundStyle(AppTheme.warning)
                            .padding(.horizontal)
                    } else if codex?.terminalToolsSupported == false {
                        Label("Старая версия сервера: только короткие команды без интерактивного ввода.", systemImage: "info.circle")
                            .font(.caption2).foregroundStyle(.secondary)
                            .padding(.horizontal)
                    }
                }
                log
                inputBar
            }
            .background(AppBackdrop())
            .navigationTitle(Text("Терминал"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Match the Files header: one control on each side keeps the
                // shared Files / Terminal principal picker centered when
                // switching sections, including before the first command.
                ToolbarItem(placement: .navigationBarLeading) {
                    historyMenu
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        entries.removeAll()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(entries.isEmpty || isRunning)
                    .accessibilityLabel("Очистить терминал")
                }
            }
            .onDisappear { inputFocused = false }
            .task(id: desiredProject) { resetDirectoryIfNeeded() }
            .onChange(of: isRunning) { running in
                if !running { resetDirectoryIfNeeded() }
            }
            .alert(confirmDirect ? L10n.text("Включить прямую оболочку?") : L10n.text("Рабочая папка"),
                   isPresented: Binding(get: { confirmDirect || askDirectory }, set: { shown in
                       if !shown { confirmDirect = false; askDirectory = false }
                   }), presenting: confirmDirect ? true : (askDirectory ? false : nil)) { directRequest in
                if directRequest {
                    Button("Включить") {
                        direct = true
                        if let target = pendingDirectory {
                            let command = pendingDirectoryCommand
                            pendingDirectory = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                changeDirectory(to: target, command: command)
                            }
                        }
                    }
                } else {
                    TextField("Абсолютный путь", text: $directoryInput).textInputAutocapitalization(.never)
                    Button("Открыть") {
                        let path = directoryInput
                        let project = desiredProject
                        // Dismiss the text-entry alert before another confirmation.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            guard desiredProject == project else { return }
                            changeDirectory(to: path, command: "cd " + path)
                        }
                    }
                }
                Button("Отмена", role: .cancel) { pendingDirectory = nil; pendingDirectoryCommand = "" }
            } message: { directRequest in
                if directRequest {
                    Text("Команды выполняются вручную с правами пользователя VPS, могут менять файлы вне проекта и обращаться к сети. Используйте только на своём доверенном сервере.")
                }
            }
            .sheet(isPresented: $showUpgrade) {
                if let codex {
                    ServerWorkspaceUpgrade(engine: codex.engineID, requiresUpgrade: codex.serverBrowsingRequiresUpgrade) {
                        if let target = pendingDirectory {
                            let command = pendingDirectoryCommand
                            pendingDirectory = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                changeDirectory(to: target, command: command)
                            }
                        }
                    }
                }
            }
    }

    private func resetDirectoryIfNeeded() {
        guard !isRunning, lastProjectDirectory != desiredProject else { return }
        if codex == nil { storedDirectory = desiredProject }
        else { codexDirectory = desiredProject }
        direct = false; pendingDirectory = nil
        directoryEpoch = UUID()
        isChangingDirectory = false
        showUpgrade = false
        lastProjectDirectory = desiredProject
    }

    private var terminalMenuScope: String { codex?.nativeAuthScope ?? store.menuReceiptScope }

    private var historyMenu: some View {
        let server = terminalMenuScope
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        tree.section(L10n.text("Недавние команды")) { section in
            for command in history.prefix(20) {
                section.item("history." + command, command) {
                    guard history.contains(command) else { return }
                    input = command; inputFocused = true
                }
            }
        }
        return PersistentNativeMenu(scope: server + "|terminal-history", tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && terminalMenuScope == server
        }, accessibilityTitle: L10n.text("История команд"), enabled: !history.isEmpty) {
            Image(systemName: "clock.arrow.circlepath").accentActionForeground().frame(minWidth: 32, minHeight: 32)
        }
    }

    private var directoryMenuTree: NativeMenuTree {
        var tree = NativeMenuTree()
        if let codex {
            tree.item("terminal.project", L10n.text("Проект"), symbol: "folder") {
                changeDirectory(to: projectDirectory.isEmpty ? codex.cwd : projectDirectory, command: "cd")
            }
            if !codex.cwd.isEmpty, codex.cwd != projectDirectory {
                tree.item("terminal.workdir", L10n.text("Рабочая папка"), symbol: "externaldrive") {
                    changeDirectory(to: codex.cwd, command: "cd " + codex.cwd)
                }
            }
            tree.item("terminal.absolute", L10n.text("Абсолютный путь"), symbol: "folder.badge.questionmark") { directoryInput = directory; askDirectory = true }
            tree.item("terminal.root", L10n.text("Корень сервера"), symbol: "externaldrive") { changeDirectory(to: "/", command: "cd /") }
            if codex.terminalToolsSupported {
                tree.section { section in
                    if codex.engineID == "codex" {
                        section.item("terminal.sandbox", L10n.text("Изолированный проект"), symbol: "shield", checked: !direct) {
                            direct = false
                            if !isWithinWorkspace(directory, api: codex) {
                                codexDirectory = projectDirectory.isEmpty ? codex.cwd : projectDirectory
                            }
                        }
                    }
                    section.item("terminal.direct", L10n.text("Прямая оболочка сервера"), symbol: "terminal", checked: direct) {
                        pendingDirectory = nil; confirmDirect = true
                    }
                }
            }
        } else {
            tree.item("terminal.absolute", L10n.text("Абсолютный путь"), symbol: "folder.badge.questionmark") { directoryInput = directory; askDirectory = true }
            tree.item("terminal.root", L10n.text("Корень сервера"), symbol: "externaldrive") { select("/") }
            if direct {
                tree.item("terminal.project", L10n.text("Проект"), symbol: "shield") { direct = false; storedDirectory = desiredProject }
            }
            tree.section { section in
                for project in store.projects {
                    section.item("terminal.project." + project.id, project.displayName, symbol: "folder", checked: project.canonical == directory) {
                        guard store.projects.contains(where: { $0.id == project.id && $0.canonical == project.canonical }) else { return }
                        select(project.canonical)
                    }
                }
            }
        }
        return tree
    }

    private var directoryBar: some View {
        let server = terminalMenuScope
        let profile = EngineRegistry.shared.activeProfile?.id
        let project = desiredProject
        return HStack(spacing: 10) {
            PersistentNativeMenu(scope: server + "|terminal-directory|" + project, tree: directoryMenuTree.guarding {
                EngineRegistry.shared.activeProfile?.id == profile && terminalMenuScope == server && desiredProject == project && !isRunning && !isChangingDirectory
            }, accessibilityTitle: L10n.text("Рабочая папка"), enabled: !isRunning && !isChangingDirectory) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.actionInk)
                        .frame(width: 38, height: 38)
                        .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 11))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(directoryTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(directory)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 8)
                    if isChangingDirectory || isRunning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(JuiceCardBackground(cornerRadius: 18))
                .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var log: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if entries.isEmpty {
                        emptyState
                    }

                    ForEach(entries) { entry in
                        terminalCard(entry)
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("terminal-bottom")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: logRevision) { _ in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    proxy.scrollTo("terminal-bottom", anchor: .bottom)
                }
            }
        }
    }

    private var logRevision: String {
        let last = entries.last
        return "\(entries.count)|\(last?.output.count ?? 0)|\(last?.status.rawValue ?? "")"
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("Терминал")
                    .font(.headline)
            }

            Text("Команды выполняются на сервере в выбранной папке. Вывод и код завершения появятся здесь; кнопка «стоп» прерывает команду.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["pwd", "ls -la", "git status", "git log --oneline -5"], id: \.self) { command in
                        Button {
                            input = command
                            inputFocused = true
                        } label: {
                            Text(command)
                                .font(.system(size: 12, design: .monospaced))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(AppTheme.accent.opacity(0.12))
                                )
                                .foregroundStyle(AppTheme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                Text("cd меняет папку для следующих команд.")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func terminalCard(_ entry: TerminalEntry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 7) {
                Text("$")
                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(entry.isNote ? AppTheme.accentSecondary : terminalPrompt)

                Text(entry.command)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(terminalCommand)
                    .textSelection(.enabled)

                Spacer(minLength: 6)

                if entry.status == .running {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(terminalPrompt)
                }
            }

            if !entry.output.isEmpty {
                Text(entry.output)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(entry.isNote ? terminalNote : terminalOutput)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            HStack(spacing: 8) {
                if entry.status != .running {
                    Text(entry.footer)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(footerColor(entry))
                } else {
                    Text(entry.footerOverride ?? L10n.text("Выполняется…"))
                        .font(.caption2)
                        .foregroundStyle(terminalOutput.opacity(0.65))
                }

                Spacer(minLength: 4)

                if let duration = entry.durationText {
                    Text(duration)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(terminalOutput.opacity(0.55))
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(terminalBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.8)
                )
        )
    }

    private func footerColor(_ entry: TerminalEntry) -> Color {
        switch entry.status {
        case .running:
            return terminalOutput.opacity(0.65)
        case .done:
            return terminalSuccess
        case .failed:
            return AppTheme.warning
        }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            Text("$")
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(AppTheme.accent)

            TextField(isRunning && codex?.terminalToolsSupported == true ? L10n.text("Ввод в процесс") : L10n.text("Команда"), text: $input, axis: .vertical)
                .font(.system(size: 14, design: .monospaced))
                .lineLimit(1...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($inputFocused)
                .onSubmit {
                    if isRunning && codex?.terminalToolsSupported == true { sendInput() }
                    else { submit() }
                }
                .disabled(isRunning && codex?.terminalToolsSupported != true)

            if isRunning && codex?.terminalToolsSupported == true {
                Button(action: sendInput) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 29, height: 29)
                        .background(Circle().fill(AppTheme.accent))
                }
                .disabled(input.isEmpty || sendingInput || activeShellID == nil)
                .accessibilityLabel("Ввод в процесс")
            }
            Button(action: primaryAction) {
                Image(systemName: isRunning ? "stop.fill" : "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(canRun ? AppTheme.accent : Color.secondary.opacity(0.35))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canRun || isChangingDirectory || (isRunning && codex != nil && codex?.terminalToolsSupported != true))
            .accessibilityLabel(isRunning ? "Остановить" : "Выполнить")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(GlassRoundedBackground(cornerRadius: 20))
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var terminalBackground: Color {
        Color(red: 0.055, green: 0.065, blue: 0.095)
    }

    private var terminalCommand: Color {
        Color(red: 0.75, green: 0.80, blue: 1.0)
    }

    private var terminalPrompt: Color {
        Color(red: 0.45, green: 0.90, blue: 0.68)
    }

    private var terminalOutput: Color {
        Color(red: 0.86, green: 0.88, blue: 0.94)
    }

    private var terminalNote: Color {
        Color(red: 0.78, green: 0.85, blue: 1.0)
    }

    private var terminalSuccess: Color {
        Color(red: 0.42, green: 0.88, blue: 0.60)
    }

    private func select(_ path: String) {
        guard !isRunning else { return }
        changeDirectory(to: path, command: "cd " + path)
    }

    private func primaryAction() {
        if isRunning {
            stop()
        } else {
            submit()
        }
    }

    private func submit() {
        let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, !isRunning, !isChangingDirectory else { return }

        if let codex, codex.engineID != "codex", !direct,
           !command.hasPrefix("cd "), command != "cd" {
            confirmDirect = true
            return
        }
        input = ""
        remember(command)
        AppHaptics.light()

        if handleDirectoryChange(command) {
            return
        }

        let entry = TerminalEntry(command: command, directory: directory)
        entries.append(entry)
        activeEntryID = entry.id
        activeDirectory = directory
        stopRequested = false

        let target = directory
        runTask = Task { @MainActor in
            if let codex {
                await executeCodex(codex, command: command, directory: target, entryID: entry.id)
            } else {
                await execute(command: command, directory: target, entryID: entry.id)
            }
        }
    }

    private func remember(_ command: String) {
        history.removeAll { $0 == command }
        history.insert(command, at: 0)
        if history.count > 40 {
            history.removeLast(history.count - 40)
        }
    }

    private func handleDirectoryChange(_ command: String) -> Bool {
        guard command == "cd" || (command.hasPrefix("cd ") && !command.contains(";") &&
               !command.contains("&&") && !command.contains("|") && !command.contains("\n")) else { return false }

        let argument = String(command.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        let target = resolveDirectory(argument)
        changeDirectory(to: target, command: command)
        return true
    }

    private func isWithinWorkspace(_ path: String, api: CodexGateway) -> Bool {
        ServerWorkspaceAccess.contains(path, root: api.cwd)
    }

    private func changeDirectory(to raw: String, command: String) {
        guard !isRunning, !isChangingDirectory else { return }
        let target = resolveDirectory(raw)
        let outside = codex.map { !isWithinWorkspace(target, api: $0) }
            ?? (desiredProject == "/" || !ServerWorkspaceAccess.contains(target, root: desiredProject))
        if outside, !direct {
            pendingDirectory = target
            pendingDirectoryCommand = command
            confirmDirect = true
            return
        }
        isChangingDirectory = true
        let epoch = directoryEpoch
        let profile = EngineRegistry.shared.activeProfile?.id
        Task { @MainActor in
            defer { if epoch == directoryEpoch { isChangingDirectory = false } }
            @MainActor func isCurrent() -> Bool {
                epoch == directoryEpoch && profile == EngineRegistry.shared.activeProfile?.id
            }
            do {
                if let codex {
                    if outside {
                        let available = try await codex.refreshServerBrowsingCapability()
                        guard isCurrent() else { return }
                        if !available {
                        pendingDirectory = target
                        pendingDirectoryCommand = command
                        showUpgrade = true
                        return
                        }
                    }
                    if codex.terminalToolsSupported {
                        let result = try await codex.call("workspace/directory", ["path": target, "fullAccess": direct && codex.fullServerBrowsingSupported])
                        guard isCurrent() else { return }
                        guard let verified = result["path"] as? String else { throw WorkspaceError.invalidPath }
                        codexDirectory = verified
                    } else {
                        _ = try await codex.workspaceDirectory(path: target)
                        guard isCurrent() else { return }
                        codexDirectory = target
                    }
                } else {
                    _ = try await store.listWorkspaceFiles(directory: target, path: "")
                    guard isCurrent() else { return }
                    storedDirectory = target
                }
                entries.append(
                    TerminalEntry(
                        command: command,
                        directory: directory,
                        output: "→ \(directory)",
                        status: .done,
                        isNote: true,
                        startedAt: Date(),
                        finishedAt: Date()
                    )
                )
            } catch {
                guard isCurrent() else { return }
                entries.append(
                    TerminalEntry(
                        command: command,
                        directory: directory,
                        output: L10n.error(error),
                        status: .failed,
                        isNote: true,
                        startedAt: Date(),
                        finishedAt: Date()
                    )
                )
            }
        }
    }

    private func resolveDirectory(_ argument: String) -> String {
        let home = codex == nil ? "/" : (projectDirectory.isEmpty ? (codex?.cwd ?? "/") : projectDirectory)
        let raw = argument.isEmpty ? home : argument
        let base = raw.hasPrefix("/") ? "" : directory
        var parts: [String] = []

        for component in (base + "/" + raw).split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".":
                continue
            case "..":
                if !parts.isEmpty { parts.removeLast() }
            default:
                parts.append(String(component))
            }
        }

        return "/" + parts.joined(separator: "/")
    }

    private func execute(command: String, directory: String, entryID: UUID) async {
        var shellID: String?
        var status: ShellCommandInfo?

        do {
            let info = try await store.createShell(command: command, directory: directory)
            shellID = info.id
            activeShellID = info.id

            var cursor = 0
            var collected = ""
            var shellStatus = info
            let deadline = Date().addingTimeInterval(900)

            while !Task.isCancelled {
                let page = try await store.shellOutput(
                    id: info.id,
                    directory: directory,
                    cursor: cursor
                )

                if page.cursor > cursor {
                    collected = append(page.output, to: collected)
                    cursor = page.cursor
                    update(entryID) { $0.output = collected }
                }

                shellStatus = try await store.shellStatus(id: info.id, directory: directory)

                if !shellStatus.isRunning {
                    break
                }

                if Date() >= deadline {
                    stopRequested = true
                    try? await store.stopShell(id: info.id, directory: directory)
                    shellStatus = try await store.shellStatus(id: info.id, directory: directory)
                    break
                }

                try await Task.sleep(nanoseconds: 350_000_000)
            }

            if let finalPage = try? await store.shellOutput(
                id: info.id,
                directory: directory,
                cursor: cursor
            ), finalPage.cursor > cursor {
                collected = append(finalPage.output, to: collected)
                update(entryID) { $0.output = collected }
            }

            status = shellStatus

            if let shellID {
                try? await store.stopShell(id: shellID, directory: directory)
            }
        } catch {
            let wasStopped = stopRequested
            let message = wasStopped ? L10n.text("Прервано") : L10n.error(error)
            update(entryID) {
                $0.status = .failed
                $0.footerOverride = message
                $0.finishedAt = Date()
            }
            activeShellID = nil
            activeEntryID = nil
            runTask = nil
            stopRequested = false

            if let shellID, !wasStopped {
                try? await store.stopShell(id: shellID, directory: directory)
            }
            return
        }

        update(entryID) {
            $0.status = (status?.failed ?? false) ? .failed : .done
            $0.footerOverride = status?.finishedLabel
            $0.finishedAt = Date()
        }

        activeShellID = nil
        activeEntryID = nil
        runTask = nil
        stopRequested = false
    }

    private func executeCodex(_ api: CodexGateway, command: String, directory: String, entryID: UUID) async {
        defer {
            activeShellID = nil
            activeEntryID = nil
            runTask = nil
            stopRequested = false
        }
        do {
            guard api.terminalToolsSupported else {
                // Legacy gateways expose only this synchronous, sandboxed RPC.
                // Do not rerun a failed command through a more powerful shell.
                let result = try await api.call("command/exec", ["command": ["/bin/sh", "-c", command], "cwd": directory])
                finishCodexEntry(entryID, result: result, legacy: true)
                return
            }
            let result = try await api.call("terminal/start", ["command": command, "cwd": directory, "direct": direct, "fullAccess": direct && api.fullServerBrowsingSupported])
            guard let id = result["id"] as? String else { throw GatewayError(L10n.text("Сервер не запустил терминал")) }
            activeShellID = id
            if stopRequested { _ = try? await api.call("terminal/stop", ["id": id]) }
            var state = result
            var retries = 0
            while !Task.isCancelled {
                let output = state["output"] as? String ?? ""
                update(entryID) { $0.output = output }
                if state["state"] as? String != "running" {
                    finishCodexEntry(entryID, result: state, legacy: false)
                    return
                }
                try await Task.sleep(nanoseconds: 500_000_000)
                do {
                    state = try await api.call("terminal/status", ["id": id])
                    retries = 0
                } catch {
                    try Task.checkCancellation()
                    retries += 1
                    if retries >= 5 { throw error }
                    // Keep the current job ID and retry polling, never repeat
                    // the original command after a network interruption.
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        } catch {
            update(entryID) {
                $0.status = .failed
                $0.footerOverride = L10n.error(error)
                $0.finishedAt = Date()
            }
        }
    }

    private func finishCodexEntry(_ entryID: UUID, result: CodexJSON, legacy: Bool) {
        let output = legacy ? (result["stdout"] as? String ?? "") + (result["stderr"] as? String ?? "") : (result["output"] as? String ?? "")
        let code = result["exitCode"] as? Int ?? -1
        update(entryID) {
            $0.output = output
            $0.status = code == 0 ? .done : .failed
            $0.footerOverride = code == 0 ? L10n.text("Готово") : L10n.format("Код %lld", Int64(code))
            $0.finishedAt = Date()
        }
    }

    private func sendInput() {
        guard let codex, codex.terminalToolsSupported, let id = activeShellID, !sendingInput, !input.isEmpty else { return }
        let value = input
        sendingInput = true
        Task { @MainActor in
            defer { sendingInput = false }
            do {
                _ = try await codex.call("terminal/write", ["id": id, "input": value + "\n"])
                if input == value { input = "" }
            } catch {
                if let activeEntryID {
                    update(activeEntryID) { $0.footerOverride = L10n.error(error) }
                }
            }
        }
    }

    private func append(_ chunk: String, to text: String) -> String {
        let combined = text + chunk
        let limit = 400_000
        if combined.count <= limit { return combined }
        return String(combined.suffix(limit))
    }

    private func stop() {
        stopRequested = true
        guard let id = activeShellID else { return }
        if let codex {
            Task {
                do { _ = try await codex.call("terminal/stop", ["id": id]) }
                catch { if let activeEntryID { update(activeEntryID) { $0.footerOverride = L10n.error(error) } } }
            }
            return
        }
        let dir = activeDirectory.isEmpty ? directory : activeDirectory
        Task {
            try? await store.stopShell(id: id, directory: dir)
        }
    }

    private func update(_ id: UUID, _ change: (inout TerminalEntry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
    }
}

private struct TerminalEntry: Identifiable {
    enum Status: String {
        case running
        case done
        case failed
    }

    let id = UUID()
    let command: String
    let directory: String
    var output = ""
    var status: Status = .running
    var footerOverride: String?
    var isNote = false
    let startedAt: Date
    var finishedAt: Date?

    init(
        command: String,
        directory: String,
        output: String = "",
        status: Status = .running,
        isNote: Bool = false,
        startedAt: Date = Date(),
        finishedAt: Date? = nil
    ) {
        self.command = command
        self.directory = directory
        self.output = output
        self.status = status
        self.isNote = isNote
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    var footer: String {
        if let footerOverride, !footerOverride.isEmpty { return footerOverride }
        switch status {
        case .running:
            return L10n.text("Выполняется…")
        case .done:
            return L10n.text("Готово")
        case .failed:
            return L10n.text("Ошибка")
        }
    }

    var durationText: String? {
        guard let finishedAt else { return nil }
        let interval = max(finishedAt.timeIntervalSince(startedAt), 0)
        if interval < 1 {
            return L10n.format("%.0f мс", interval * 1000)
        }
        return L10n.format("%.1f с", interval)
    }
}
