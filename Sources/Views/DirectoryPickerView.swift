import SwiftUI

struct DirectoryPickerView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let title: String
    let confirmTitle: String
    let onPick: (String) -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var history: [String]
    @State private var entries: [RemoteFileEntry] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var showNewFolder = false
    @State private var folderName = ""
    @State private var isCreating = false

    init(title: String, initialDirectory: String, confirmTitle: String, onPick: @escaping (String) -> Void) {
        self.title = title
        self.confirmTitle = confirmTitle
        self.onPick = onPick
        let relative = initialDirectory.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        _history = State(initialValue: [relative])
    }

    private var current: String {
        history.last ?? ""
    }

    private var absolute: String {
        current.isEmpty ? "/" : "/" + current
    }

    private var folderTitle: String {
        guard !current.isEmpty else { return "/" }
        let trimmed = current.hasSuffix("/") ? String(current.dropLast()) : current
        let name = URL(fileURLWithPath: trimmed).lastPathComponent
        return name.isEmpty ? "/" : name
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Button {
                            if history.count > 1 { history.removeLast() }
                            else if !current.isEmpty { history = [(current as NSString).deletingLastPathComponent] }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppTheme.accent)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(AppTheme.accent.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                        .disabled(current.isEmpty)
                        .accessibilityLabel("Назад")

                        Image(systemName: "folder.fill")
                            .foregroundStyle(AppTheme.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folderTitle)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(absolute)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 6)
                        if isLoading || isCreating {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                }

                Section {
                    Button {
                        onPick(absolute)
                    } label: {
                        Label(confirmTitle, systemImage: "checkmark.circle.fill")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(isCreating)
                } footer: {
                    Text("Название проекта — это имя выбранной папки.")
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(AppTheme.danger)
                    }
                }

                Section {
                    if isLoading && entries.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Читаем папки…")
                                .foregroundStyle(.secondary)
                        }
                    } else if entries.isEmpty && !isLoading {
                        Text("Вложенных папок нет.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(entries) { entry in
                            Button {
                                history.append(entry.path)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(AppTheme.accent)
                                        .frame(width: 22)
                                    Text(entry.name)
                                        .font(.body)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 6)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("Папки")
                }
            }
            .settingsSurface()
            .scrollIndicators(.hidden)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: current) {
                await load()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        folderName = ""
                        showNewFolder = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .accessibilityLabel("Создать папку")
                }
            }
            .alert("Новая папка", isPresented: $showNewFolder) {
                TextField("Название папки", text: $folderName)
                Button("Отмена", role: .cancel) {}
                Button("Создать") {
                    createFolder()
                }
            } message: {
                Text("Папка появится внутри «\(folderTitle)».")
            }
        }
    }

    private func load() async {
        let requested = current
        isLoading = true
        errorText = nil
        entries = []
        do {
            let all = try await store.listServerFiles(directory: "/", path: requested)
            try Task.checkCancellation()
            guard current == requested else { return }
            entries = all.filter(\.isDirectory)
        } catch {
            guard !Task.isCancelled, current == requested else { return }
            entries = []
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func createFolder() {
        let name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        isCreating = true
        Task { @MainActor in
            defer { isCreating = false }
            do {
                let created = try await store.createDirectory(parent: absolute, name: name)
                let relative = created.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                history.append(relative)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

/// The same project form is used by every engine. Existing folders are
/// selected in the project picker, not in the creation sheet.
struct NewProjectView: View {
    let loadRoot: () async throws -> String
    let currentScope: () -> String
    let createFolder: (String, String, String) async throws -> ProjectCreationReceipt
    let onPick: (ProjectCreationReceipt, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var root: String?
    @State private var loadedScope: String?
    @State private var creationTask: Task<Void, Never>?
    @State private var creationID = UUID()
    @State private var name = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                if let root {
                    Section {
                        Label(root, systemImage: "folder.fill")
                        TextField("Название проекта", text: $name)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Создать проект") { create(in: root) }
                            .disabled(busy || ProjectLayout.slug(name) == nil)
                        if busy { ProgressView().frame(maxWidth: .infinity) }
                    } header: { Text("Папка проектов") } footer: {
                        Text(CatalogLanguage.text("На обновлённом сервере в новом проекте автоматически создаётся оглавление Obsidian.", "On an updated server, new projects automatically receive an Obsidian book index.", "На оновленому сервері в новому проєкті автоматично створюється зміст Obsidian."))
                    }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if let error {
                    Section { Text(error).foregroundStyle(AppTheme.danger) }
                }
            }
            .settingsSurface()
            .navigationTitle(Text("Новый проект"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }.disabled(busy) }
            }
            .task(id: currentScope()) {
                creationID = UUID()
                creationTask?.cancel()
                creationTask = nil
                busy = false
                root = nil; loadedScope = nil; error = nil
                do {
                    let scope = currentScope()
                    guard !scope.isEmpty else { throw CancellationError() }
                    let path = try await loadRoot()
                    guard !Task.isCancelled, currentScope() == scope else { throw CancellationError() }
                    guard !ProjectLayout.defaultPath(root: path).isEmpty else { throw WorkspaceError.invalidPath }
                    loadedScope = scope
                    root = path
                } catch is CancellationError {} catch { self.error = L10n.error(error) }
            }
            .onDisappear { creationTask?.cancel() }
        }
    }

    private func create(in root: String) {
        guard !busy, let slug = ProjectLayout.slug(name), let scope = loadedScope,
              currentScope() == scope else { return }
        busy = true
        error = nil
        let attempt = UUID()
        creationID = attempt
        creationTask = Task { @MainActor in
            defer { if creationID == attempt { busy = false; creationTask = nil } }
            do {
                let created = try await createFolder(root, slug, scope)
                guard !Task.isCancelled, creationID == attempt, currentScope() == scope else { throw CancellationError() }
                guard ProjectLayout.isDirectChild(created.path, root: root),
                      (created.path as NSString).lastPathComponent == slug else { throw WorkspaceError.invalidPath }
                onPick(created, scope)
            } catch is CancellationError {} catch { if creationID == attempt, currentScope() == scope { self.error = L10n.error(error) } }
        }
    }
}
