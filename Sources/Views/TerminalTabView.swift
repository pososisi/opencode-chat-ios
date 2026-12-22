import SwiftUI
import Foundation

/// A small command runner for the OpenCode server. The server executes one
/// non-interactive command at a time and captures stdout/stderr to a paged
/// output file, so the screen polls the page cursor while the command runs.
struct TerminalTabView: View {
    @EnvironmentObject private var store: AppStore

    @AppStorage("openedchat.terminal.directory") private var storedDirectory = ""

    @State private var entries: [TerminalEntry] = []
    @State private var input = ""
    @State private var history: [String] = []
    @State private var activeEntryID: UUID?
    @State private var activeShellID: String?
    @State private var activeDirectory = ""
    @State private var runTask: Task<Void, Never>?
    @State private var isChangingDirectory = false
    @State private var stopRequested = false
    @FocusState private var inputFocused: Bool

    private var directory: String {
        let value = storedDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { return value }
        return store.terminalDirectories().first ?? "/"
    }

    private var directoryTitle: String {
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
        NavigationStack {
            VStack(spacing: 0) {
                directoryBar
                log
                inputBar
            }
            .background(AppTheme.chatBackground.ignoresSafeArea())
            .navigationTitle(Text("Терминал"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if !history.isEmpty {
                        Menu {
                            Section("Недавние команды") {
                                ForEach(history.prefix(20), id: \.self) { command in
                                    Button(command) {
                                        input = command
                                        inputFocused = true
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .accessibilityLabel("История команд")
                    }

                    if !entries.isEmpty {
                        Button {
                            entries.removeAll()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Очистить терминал")
                    }
                }
            }
            .onDisappear {
                inputFocused = false
            }
        }
    }

    private var directoryBar: some View {
        HStack(spacing: 10) {
            Menu {
                Button {
                    select("/")
                } label: {
                    menuLabel("Корень сервера", systemImage: "externaldrive")
                }

                if !store.projects.isEmpty {
                    Divider()
                }

                ForEach(store.projects) { project in
                    Button {
                        select(project.canonical)
                    } label: {
                        menuLabel(project.displayName, systemImage: project.canonical == directory ? "checkmark" : "folder")
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(directoryTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(directory)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            if isChangingDirectory || isRunning {
                ProgressView()
                    .controlSize(.mini)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func menuLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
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
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: logRevision) { _ in
                withAnimation(.easeOut(duration: 0.16)) {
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
                    Text("Выполняется…")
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

            TextField("Команда", text: $input, axis: .vertical)
                .font(.system(size: 14, design: .monospaced))
                .lineLimit(1...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($inputFocused)
                .onSubmit(submit)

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
            .disabled(!canRun)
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
        storedDirectory = path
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
        guard !command.isEmpty, !isRunning else { return }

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
            await execute(command: command, directory: target, entryID: entry.id)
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
        guard command == "cd" || command.hasPrefix("cd ") else { return false }

        let argument = String(command.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        let target = resolveDirectory(argument)
        isChangingDirectory = true

        Task { @MainActor in
            defer { isChangingDirectory = false }
            do {
                _ = try await store.listServerFiles(directory: target, path: "")
                storedDirectory = target
                entries.append(
                    TerminalEntry(
                        command: command,
                        directory: target,
                        output: "→ \(target)",
                        status: .done,
                        isNote: true,
                        startedAt: Date(),
                        finishedAt: Date()
                    )
                )
            } catch {
                entries.append(
                    TerminalEntry(
                        command: command,
                        directory: directory,
                        output: error.localizedDescription,
                        status: .failed,
                        isNote: true,
                        startedAt: Date(),
                        finishedAt: Date()
                    )
                )
            }
        }
        return true
    }

    private func resolveDirectory(_ argument: String) -> String {
        let raw = argument.isEmpty ? "/" : argument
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
            let message = wasStopped ? "Прервано" : error.localizedDescription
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

    private func append(_ chunk: String, to text: String) -> String {
        let combined = text + chunk
        let limit = 400_000
        if combined.count <= limit { return combined }
        return String(combined.suffix(limit))
    }

    private func stop() {
        guard let id = activeShellID else { return }
        stopRequested = true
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
            return "Выполняется…"
        case .done:
            return "Готово"
        case .failed:
            return "Ошибка"
        }
    }

    var durationText: String? {
        guard let finishedAt else { return nil }
        let interval = max(finishedAt.timeIntervalSince(startedAt), 0)
        if interval < 1 {
            return String(format: "%.0f мс", interval * 1000)
        }
        return String(format: "%.1f с", interval)
    }
}
