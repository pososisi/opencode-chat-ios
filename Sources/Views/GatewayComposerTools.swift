import SwiftUI

enum GatewayComposerTool: String, Identifiable {
    case file, commands, terminal, workflows
    var id: String { rawValue }
}

/// Select a real file inside the currently selected project. Only its relative
/// path is inserted; no file is read or sent before the user sends the draft.
struct GatewayComposerFilePicker: View {
    let api: CodexGateway
    let project: String
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var components: [String] = []
    @State private var entries: [FileSearchEntry] = []
    @State private var loading = false
    @State private var failed = false
    @State private var query = ""

    private var relativeDirectory: String { components.joined(separator: "/") }
    private var visibleEntries: [FileSearchEntry] {
        query.isEmpty ? entries : entries.filter { $0.path.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        NavigationStack {
            List {
                if !components.isEmpty {
                    Button { components.removeLast(); query = "" } label: {
                        Label(relativeDirectory, systemImage: "chevron.left")
                    }
                }
                if loading { ProgressView() }
                if failed { Text(verbatim: CatalogLanguage.text("Не удалось загрузить папку", "Could not load folder", "Не вдалося завантажити папку")).foregroundStyle(AppTheme.danger) }
                ForEach(visibleEntries) { entry in
                    Button {
                        if entry.isDirectory { components.append(entry.path); query = "" }
                        else {
                            onPick((components + [entry.path]).joined(separator: "/"))
                            dismiss()
                        }
                    } label: { Label(entry.path, systemImage: entry.isDirectory ? "folder" : "doc") }
                    .disabled(loading)
                }
            }
            .searchable(text: $query)
            .navigationTitle(CatalogLanguage.text("Файлы проекта", "Project files", "Файли проєкту"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) } } }
            .task(id: relativeDirectory) { await load() }
        }
    }

    @MainActor private func load() async {
        let directory = relativeDirectory
        let scope = api.profileScope
        let path = directory.isEmpty ? project : (project as NSString).appendingPathComponent(directory)
        entries = []; loading = true; failed = false
        defer { if relativeDirectory == directory && api.profileScope == scope { loading = false } }
        do {
            let raw = try await api.workspaceDirectory(path: path)
            guard !Task.isCancelled, directory == relativeDirectory, api.profileScope == scope else { return }
            entries = raw.compactMap { item in
                guard let name = item["fileName"] as? String, !name.isEmpty, name != ".", name != "..",
                      !name.contains("/"), !name.contains("\\"),
                      name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
                      (item["isDirectory"] as? Bool == true || item["isFile"] as? Bool == true) else { return nil }
                return FileSearchEntry(path: name, type: item["isDirectory"] as? Bool == true ? "directory" : "file")
            }
        } catch {
            if !Task.isCancelled, directory == relativeDirectory, api.profileScope == scope { failed = true }
        }
    }
}

/// Gateway engines do not implement OpenCode's native /command endpoint.
/// Show their actual saved commands and insert an explicit agent request
/// rather than falsely invoking an OpenCode slash command.
struct GatewayComposerCommandPicker: View {
    let api: CodexGateway
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var commands: [CommandInfo] = []
    @State private var loading = true
    @State private var failed = false
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView() }
                else if failed { Text(verbatim: CatalogLanguage.text("Не удалось загрузить команды", "Could not load commands", "Не вдалося завантажити команди")).foregroundStyle(AppTheme.danger) }
                else if commands.isEmpty { Text(verbatim: CatalogLanguage.text("Нет сохранённых команд", "No saved commands", "Немає збережених команд")).foregroundStyle(.secondary) }
                ForEach(commands.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.displayDescription.localizedCaseInsensitiveContains(query) }) { command in
                    Button {
                        onPick(command.name)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: "/" + command.name).font(.body.monospaced())
                            if !command.displayDescription.isEmpty {
                                Text(verbatim: command.displayDescription).font(.caption).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .searchable(text: $query)
            .navigationTitle(CatalogLanguage.text("Команды агента", "Agent commands", "Команди агента"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) } } }
            .task {
                let scope = api.profileScope
                defer { loading = false }
                do {
                    let result = try await api.call("custom/list")
                    guard !Task.isCancelled, scope == api.profileScope else { return }
                    commands = (result["commands"] as? [CodexJSON] ?? []).compactMap { item in
                        guard let name = item["name"] as? String, AgentMemoryRequest.validID(name) else { return nil }
                        return CommandInfo(name: name, description: item["description"] as? String)
                    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                } catch {
                    if !Task.isCancelled, scope == api.profileScope { failed = true }
                }
            }
        }
    }
}
