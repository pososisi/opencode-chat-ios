import SwiftUI
import UIKit
import UniformTypeIdentifiers
import QuickLook

/// Both server modes use the same project-scoped browser and editor. Paths
/// passed to the backend are relative to the selected project, never to "/".
struct WorkspaceEntry: Identifiable, Hashable, Sendable {
    let path: String
    let isDirectory: Bool
    let size: Int?
    var modifiedAt: Double? = nil

    var id: String { path }
    let name: String
    init(path: String, isDirectory: Bool, size: Int?, modifiedAt: Double? = nil) {
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
        self.name = (path as NSString).lastPathComponent
    }
    var symbol: String {
        if isDirectory { return "folder.fill" }
        switch (name as NSString).pathExtension.lowercased() {
        case "swift": return "swift"
        case "js", "ts", "jsx", "tsx", "py", "rs", "go", "c", "cpp", "h", "sh": return "curlybraces"
        case "json", "yaml", "yml", "toml", "plist": return "gearshape"
        case "png", "jpg", "jpeg", "gif", "webp", "svg": return "photo"
        case "zip", "gz", "tar", "ipa": return "archivebox"
        default: return "doc.text"
        }
    }
}

struct WorkspaceSnapshot: Sendable {
    let data: Data
    let modifiedAt: Double?
    let writable: Bool
    init(data: Data, modifiedAt: Double?, writable: Bool = true) {
        self.data = data
        self.modifiedAt = modifiedAt
        self.writable = writable
    }
}

private struct WorkspaceFilesLoading: View {
    var body: some View {
        VStack(spacing: 8) {
            ProgressView()
                .tint(AppTheme.accent)
                .accessibilityHidden(true)
            Text("Читаем файлы…")
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

struct WorkspaceBrowser: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let root: String
    let title: String
    let list: (String) async throws -> [WorkspaceEntry]
    let read: (String) async throws -> WorkspaceSnapshot
    let write: (String, WorkspaceSnapshot, Data) async throws -> WorkspaceSnapshot
    let create: (String, Bool) async throws -> Void
    var ask: ((WorkspaceEntry, Data) -> Void)? = nil
    var creationAvailable = true
    // A parent may grant a broader browsing scope explicitly. Keeping this
    // callback here means the same Up control also works at the initial folder.
    var onRootBack: (() -> Void)? = nil
    var trash: ((WorkspaceEntry) async throws -> String)? = nil
    var importScope = ""
    var importFile: WorkspaceImportTransfer? = nil

    @State private var history: [String] = [""]
    @State private var entries: [WorkspaceEntry] = []
    @State private var filter = ""
    @State private var loading = false
    @State private var problem: String?
    @State private var opened: WorkspaceEntry?
    @State private var export: FileSharePayload?
    @State private var createKind = true
    @State private var showingCreate = false
    private struct LoadKey: Equatable {
        let root: String
        let scope: String
        let path: String
    }
    @State private var loadedLocation: LoadKey?
    @State private var loadGeneration = UUID()
    @State private var newName = ""
    @State private var busy = false
    @State private var pendingTrash: WorkspaceEntry?
    @State private var showTrashConfirmation = false
    @State private var trashReceipt: String?
    @State private var showingImport = false
    @State private var importDestination: String?
    @State private var importReceiptScope = ""
    @State private var importTask: Task<Void, Never>?
    @State private var importProgress: Double?
    @State private var importStatus: String?


    private func workspaceContextRow(_ entry: WorkspaceEntry) -> some View {
        let profile = EngineRegistry.shared.activeProfile?.id
        let folder = absolute
        let scope = importScope
        func current() -> WorkspaceEntry? {
            guard EngineRegistry.shared.activeProfile?.id == profile, absolute == folder,
                  importScope == scope, !busy, loadedLocation == loadKey else { return nil }
            return entries.first { $0.path == entry.path && $0.isDirectory == entry.isDirectory }
        }
        return StableMenuContent(snapshot: MenuContentSnapshot(profile, folder, scope, entry, busy, loading, trash != nil,
            ask != nil, AppLanguage.current.code, paletteRevision)) {
            Button {
                guard let fresh = current() else { return }
                if fresh.isDirectory { history.append(fresh.path); filter = "" }
                else { opened = fresh }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: entry.symbol)
                        .foregroundStyle(entry.isDirectory ? AppTheme.accent : Color.secondary)
                        .frame(width: 23)
                    workspaceName(entry).frame(maxWidth: .infinity, alignment: .leading)
                    if let size = entry.size, !entry.isDirectory {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
                .disabled(busy)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if trash != nil {
                        Button(role: .destructive) { if !loading, let fresh = current() { requestTrash(fresh) } } label: {
                            Label(CatalogLanguage.text("Удалить", "Delete", "Видалити"), systemImage: "trash")
                        }.disabled(busy || loading)
                    }
                }
                .contextMenu {
                    if trash != nil {
                        Button(role: .destructive) { if !loading, let fresh = current() { requestTrash(fresh) } } label: {
                            Label(CatalogLanguage.text("Удалить", "Delete", "Видалити"), systemImage: "trash")
                        }.disabled(busy || loading)
                    }
                    if !entry.isDirectory {
                        Button {
                            if let fresh = current() { Task { await share(fresh) } }
                        } label: { Label("Скачать файл", systemImage: "square.and.arrow.down") }
                        if ask != nil {
                            Button {
                                if let fresh = current() { Task { await attach(fresh) } }
                            } label: { Label("Спросить агента с этим файлом", systemImage: "bubble.left.and.bubble.right") }
                        }
                    }
                }
        }.equatable()
    }

    private var fileActionsMenu: some View {
        let profile = EngineRegistry.shared.activeProfile?.id
        let shownPath = absolute
        let scope = importScope
        var tree = NativeMenuTree()
        if creationAvailable {
            tree.item("files.create.folder", L10n.text("Новая папка"), symbol: "folder.badge.plus") {
                guard creationAvailable, !busy else { return }; newName = ""; createKind = true; showingCreate = true
            }
            tree.item("files.create.file", L10n.text("Новый файл"), symbol: "doc.badge.plus") {
                guard creationAvailable, !busy else { return }; newName = ""; createKind = false; showingCreate = true
            }
        }
        if importFile != nil {
            tree.item("files.import", CatalogLanguage.text("Импорт файлов", "Import files", "Імпорт файлів"), symbol: "square.and.arrow.up", enabled: !loading) {
                guard !loading, !busy, importFile != nil else { return }
                importDestination = current
                importReceiptScope = importScope
                showingImport = true
            }
        }
        return PersistentNativeMenu(scope: scope + "|" + shownPath, tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && importScope == scope && absolute == shownPath && !busy && !root.isEmpty
        }, accessibilityTitle: L10n.text("Файлы"), enabled: !busy && !root.isEmpty) {
            Image(systemName: "plus.circle").accentActionForeground().frame(minWidth: 32, minHeight: 32)
        }
    }

    private var current: String { history.last ?? "" }
    private var loadKey: LoadKey { LoadKey(root: root, scope: importScope, path: current) }
    private var absolute: String { current.isEmpty ? root : (root as NSString).appendingPathComponent(current) }
    private var filtered: [WorkspaceEntry] {
        guard loadedLocation == loadKey else { return [] }
        guard !filter.isEmpty else { return entries }
        return entries.filter { $0.name.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        let _ = paletteRevision
        let visibleEntries = filtered
        List {
            Section {
                HStack(spacing: 12) {
                    Button {
                        filter = ""
                        if history.count > 1 { history.removeLast() }
                        else { onRootBack?() }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(AppTheme.accent.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
                    .disabled(busy || (history.count <= 1 && onRootBack == nil))
                    .accessibilityLabel("Назад")
                    Image(systemName: "folder.fill").foregroundStyle(AppTheme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(current.isEmpty ? title : (current as NSString).lastPathComponent)
                            .font(.subheadline.weight(.semibold))
                        Text(absolute).font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                    }.lineLimit(1)
                    Spacer()
                    if loading || busy { ProgressView().controlSize(.mini) }
                }
            }
            if !creationAvailable {
                Section {
                    Label("Старая версия сервера: чтение и скачивание доступны. Обновите сервер для редактирования.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let importStatus {
                Section {
                    Text(verbatim: importStatus).font(.caption)
                    if let importProgress {
                        ProgressView(value: importProgress).tint(AppTheme.accent)
                    }
                    if importTask != nil {
                        Button("Отмена") { importTask?.cancel() }
                    }
                }
            }
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Повторить") { Task { await load() } }
                }
            }
            if loadedLocation != loadKey || (loading && entries.isEmpty) {
                WorkspaceFilesLoading()
            } else if entries.isEmpty && problem == nil {
                Text("Папка пустая").foregroundStyle(.secondary)
            } else if visibleEntries.isEmpty {
                Text("Ничего не найдено").foregroundStyle(.secondary)
            } else {
                let folderCount = entries.reduce(into: 0) { if $1.isDirectory { $0 += 1 } }
                Section {
                    ForEach(visibleEntries) { entry in
                        workspaceContextRow(entry)
                    }
                } header: {
                    Text(L10n.format("%lld папок · %lld файлов", Int64(folderCount),
                                     Int64(entries.count - folderCount)))
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .background(AppBackdrop())
        .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle(Text("Файлы"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                fileActionsMenu
            }
        }
        .alert(createKind ? L10n.text("Новая папка") : L10n.text("Новый файл"), isPresented: $showingCreate) {
            TextField("Название", text: $newName).textInputAutocapitalization(.never)
            Button("Создать") {
                let directory = createKind
                Task { await addItem(directory: directory) }
            }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog(CatalogLanguage.text("Удалить объект?", "Delete item?", "Видалити об’єкт?"),
                            isPresented: $showTrashConfirmation, titleVisibility: .visible, presenting: pendingTrash) { entry in
            Button(CatalogLanguage.text("В корзину", "Move to Trash", "До кошика"), role: .destructive) {
                pendingTrash = nil
                Task { await moveToTrash(entry) }
            }
            Button("Отмена", role: .cancel) { pendingTrash = nil }
        } message: { entry in
            Text(entry.name + "\n" + (entry.isDirectory
                ? CatalogLanguage.text("Папка со всем содержимым будет перемещена в корзину на сервере.", "The folder and all its contents will be moved to the server trash.", "Папку з усім вмістом буде переміщено до кошика на сервері.")
                : CatalogLanguage.text("Файл будет перемещён в корзину на сервере.", "The file will be moved to the server trash.", "Файл буде переміщено до кошика на сервері.")))
        }
        .alert(CatalogLanguage.text("Перемещено в корзину", "Moved to Trash", "Переміщено до кошика"),
               isPresented: Binding(get: { trashReceipt != nil }, set: { if !$0 { trashReceipt = nil } })) {
            Button(CatalogLanguage.text("Скопировать путь", "Copy path", "Копіювати шлях")) {
                if let trashReceipt { UIPasteboard.general.string = trashReceipt }
                trashReceipt = nil
            }
            Button("OK", role: .cancel) { trashReceipt = nil }
        } message: {
            Text(verbatim: trashReceipt ?? "")
        }
        .sheet(item: $opened) { entry in
            WorkspaceFileEditor(entry: entry, read: { try await read(entry.path) },
                                write: { original, data in try await write(entry.path, original, data) },
                                ask: ask.map { callback in { data in callback(entry, data) } })
        }
        .sheet(item: $export) { item in ActivityView(items: [item.url]) }
        .fileImporter(isPresented: $showingImport, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard importReceiptScope == importScope, importDestination == current else { return }
            switch result {
            case .success(let urls): beginImport(urls)
            case .failure(let error): problem = L10n.error(error)
            }
        }
        .onChange(of: importScope) { _ in importTask?.cancel(); importDestination = nil }
        .onChange(of: current) { _ in importTask?.cancel(); importDestination = nil; importStatus = nil }
        .onDisappear { if importTask != nil { importTask?.cancel(); importDestination = nil } }
        .task(id: loadKey) { await load() }
        .refreshable { if !busy { await load() } }
    }

    /// Draw suffix separately, so even very long names or large text sizes
    /// never truncate away the extension. Dotfiles remain intact.
    @ViewBuilder
    private func workspaceName(_ entry: WorkspaceEntry) -> some View {
        if !entry.isDirectory, !(entry.name as NSString).pathExtension.isEmpty {
            HStack(spacing: 0) {
                Text(verbatim: (entry.name as NSString).deletingPathExtension)
                    .lineLimit(1).truncationMode(.middle)
                // Cap pathological 255-character extensions so a remote
                // filename cannot push the row's controls offscreen.
                Text(verbatim: "." + (entry.name as NSString).pathExtension)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: (entry.name as NSString).pathExtension.count <= 10 ? nil : 104)
                    .layoutPriority(1)
            }
            .font(.system(.body, design: .monospaced))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: entry.name))
        } else {
            Text(verbatim: entry.name)
                .font(entry.isDirectory ? .body : .system(.body, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
        }
    }

    @MainActor private func load() async {
        let requested = loadKey
        let generation = UUID()
        loadGeneration = generation
        loading = true
        problem = nil
        do {
            let result = try await list(requested.path)
            try Task.checkCancellation()
            guard generation == loadGeneration, requested == loadKey else { return }
            // Large repositories may have thousands of siblings. Collation
            // (including natural numeric sorting) need not block scrolling.
            let sorted = await Task.detached(priority: .userInitiated) {
                result.sorted { a, b in
                    if a.isDirectory != b.isDirectory { return a.isDirectory }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
            }.value
            try Task.checkCancellation()
            guard generation == loadGeneration, requested == loadKey else { return }
            entries = sorted
            loadedLocation = requested
            loading = false
        } catch {
            guard !Task.isCancelled, generation == loadGeneration, requested == loadKey else { return }
            problem = L10n.error(error)
            entries = []
            loadedLocation = requested
            loading = false
        }
    }

    @MainActor private func beginImport(_ urls: [URL]) {
        guard let importFile, !busy, !urls.isEmpty, let destination = importDestination,
              importReceiptScope == importScope, destination == current else { return }
        busy = true
        problem = nil
        importStatus = nil
        importProgress = nil
        let expectedScope = importReceiptScope
        importTask = Task { @MainActor in
            var completed = 0
            var failed: [String] = []
            defer { busy = false; importTask = nil; importProgress = nil; importDestination = nil }
            for (index, url) in urls.enumerated() {
                guard !Task.isCancelled, expectedScope == importScope, destination == current else { break }
                let name = url.lastPathComponent
                let reader = WorkspaceImportReader(url)
                importStatus = "\(index + 1)/\(urls.count) · " + name
                importProgress = nil
                do {
                    let size = try await reader.prepare()
                    try Task.checkCancellation()
                    guard expectedScope == importScope, destination == current,
                          WorkspaceImportLimits.validName(name) else { throw WorkspaceImportError.invalidName }
                    let path = destination.isEmpty ? name : (destination as NSString).appendingPathComponent(name)
                    importProgress = size == 0 ? 1 : 0
                    try await importFile(path, reader, size) { bytes in
                        if expectedScope == importScope, destination == current {
                            importProgress = size == 0 ? 1 : min(1, Double(bytes) / Double(size))
                        }
                    }
                    completed += 1
                } catch is CancellationError {
                    await reader.close()
                    break
                } catch {
                    failed.append(name + ": " + L10n.error(error))
                }
                await reader.close()
            }
            guard expectedScope == importScope, destination == current else { return }
            let cancelled = Task.isCancelled
            importStatus = (cancelled
                ? CatalogLanguage.text("Импорт остановлен", "Import stopped", "Імпорт зупинено")
                : CatalogLanguage.text("Импортировано", "Imported", "Імпортовано"))
                + " · \(completed)/\(urls.count)"
            // Keep the already loaded list visible; refresh only this folder.
            if !cancelled { await load() }
            else if completed > 0, importDestination == destination {
                // Cancelled tasks cannot refresh the network themselves.
                // Only refresh when the user cancelled within this view.
                Task { @MainActor in await load() }
            }
            if !failed.isEmpty { problem = failed.joined(separator: "\n") }
        }
    }

    @MainActor private func addItem(directory: Bool) async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            problem = L10n.text("Введите имя без разделителей")
            return
        }
        busy = true
        defer { busy = false }
        do {
            let path = current.isEmpty ? name : (current as NSString).appendingPathComponent(name)
            try await create(path, directory)
            await load()
        } catch { problem = L10n.error(error) }
    }

    private func requestTrash(_ entry: WorkspaceEntry) {
        guard trash != nil, !busy, !loading, loadedLocation == loadKey, entries.contains(entry) else { return }
        pendingTrash = entry
        showTrashConfirmation = true
    }

    @MainActor private func moveToTrash(_ entry: WorkspaceEntry) async {
        guard let trash, !busy, !loading, loadedLocation == loadKey, entries.contains(entry) else { return }
        busy = true
        defer { busy = false }
        do {
            let destination = try await trash(entry)
            entries.removeAll { $0.id == entry.id }
            await load()
            trashReceipt = destination
        } catch { problem = L10n.error(error) }
    }

    @MainActor private func share(_ entry: WorkspaceEntry) async {
        busy = true
        defer { busy = false }
        do {
            let snapshot = try await read(entry.path)
            export = try workspaceExport(name: entry.name, data: snapshot.data)
        } catch { problem = L10n.error(error) }
    }

    @MainActor private func attach(_ entry: WorkspaceEntry) async {
        guard let ask else { return }
        busy = true
        defer { busy = false }
        do {
            let snapshot = try await read(entry.path)
            guard snapshot.data.count <= 20 * 1024 * 1024 else { throw WorkspaceError.attachmentLimit }
            ask(entry, snapshot.data)
        } catch { problem = L10n.error(error) }
    }
}

enum WorkspaceError: LocalizedError {
    case invalidPath, conflict, tooLarge, attachmentLimit, unavailable, upgradeRequired
    var errorDescription: String? {
        switch self {
        case .invalidPath: return L10n.text("Выберите путь внутри рабочей папки")
        case .conflict: return L10n.text("Файл изменён на сервере. Откройте его заново.")
        case .tooLarge: return L10n.text("Файл превышает лимит редактирования 180 КБ")
        case .attachmentLimit: return L10n.text("Файл больше 20 МБ — его нельзя прикрепить к сообщению.")
        case .unavailable: return L10n.text("Сервер не вернул файл")
        case .upgradeRequired: return L10n.text("Обновите сервер Opened Chat для редактирования файлов.")
        }
    }
}

func workspaceExport(name: String, data: Data) throws -> FileSharePayload {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent((name as NSString).lastPathComponent)
    try data.write(to: url, options: .atomic)
    return FileSharePayload(url: url)
}

struct WorkspaceFileEditor: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let entry: WorkspaceEntry
    let read: () async throws -> WorkspaceSnapshot
    let write: (WorkspaceSnapshot, Data) async throws -> WorkspaceSnapshot
    var ask: ((Data) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: WorkspaceSnapshot?
    @State private var original = ""
    @State private var text = ""
    @State private var textMetrics = WorkspaceTextMetrics("")
    @State private var previewImage: UIImage?
    @State private var previewThumbnail: UIImage?
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var query = ""
    @State private var problem: String?
    @State private var loading = true
    @State private var saving = false
    @State private var confirming = false
    @State private var export: FileSharePayload?
    @State private var nativePreview: WorkspacePreviewPayload?
    @State private var previewFolder: URL?
    @State private var editable = false
    @State private var textReadable = false
    @State private var showingSearch = false

    private var dirty: Bool { editable && original != text }
    private var textBinding: Binding<String> {
        Binding(get: { text }, set: { value in
            guard text != value else { return }
            textMetrics = WorkspaceTextMetrics(value)
            text = value
        })
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            VStack(spacing: 0) {
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(.red).padding()
                }
                if loading {
                    WorkspaceFilesLoading().frame(maxHeight: .infinity)
                } else if textReadable {
                    if !editable { Text("Только чтение").font(.caption).foregroundStyle(.secondary).padding(6) }
                    if showingSearch { searchBar }
                    CodeDocumentTextView(text: textBinding, selection: $selection, editable: editable)
                        .background(Color(uiColor: .systemBackground))
                    let position = textMetrics.position(atUTF16Offset: selection.location)
                    HStack {
                        Text(L10n.format("Стр. %lld/%lld · Столб. %lld", Int64(position.line), Int64(textMetrics.lines), Int64(position.column)))
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(textMetrics.byteCount), countStyle: .file))
                        if dirty { Image(systemName: "circle.fill").foregroundStyle(AppTheme.accent).font(.caption2) }
                    }.font(.caption.monospacedDigit()).foregroundStyle(.secondary).padding(10)
                        .background(.thinMaterial)
                } else if let snapshot {
                    VStack(spacing: 16) {
                        if let image = previewImage {
                            InteractiveImagePreview(image: image, maxHeight: 250, thumbnailImage: previewThumbnail)
                        } else {
                            Image(systemName: entry.symbol).font(.system(size: 45)).foregroundStyle(AppTheme.accent)
                        }
                        Text(entry.name).font(.headline)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(snapshot.data.count), countStyle: .file))
                            .foregroundStyle(.secondary)
                        Text("Файл доступен для скачивания, но не для текстового редактирования.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        if NativeWorkspacePreview.supportedName(entry.name) {
                            Button { openNativePreview() } label: {
                                Label(CatalogLanguage.text("Открыть файл", "Preview file", "Відкрити файл"), systemImage: "eye")
                            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(AppTheme.accent)
                        }
                        Button { share() } label: { Label("Скачать файл", systemImage: "square.and.arrow.down") }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                    }.padding().frame(maxHeight: .infinity)
                } else {
                    Button("Повторить") { Task { await load() } }.frame(maxHeight: .infinity)
                }
            }
            .navigationTitle(entry.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if dirty { confirming = true } else { dismiss() } } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) }.disabled(saving)
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if textReadable {
                        Button { showingSearch.toggle() } label: { Image(systemName: "magnifyingglass") }
                            .accessibilityLabel("Найти")
                    }
                    if editable {
                        Button("Сохранить") { Task { await save() } }.tint(AppTheme.accent)
                            .disabled(!dirty || loading || saving)
                    }
                    editorActionsMenu
                }
            }
            .alert("Закрыть без сохранения?", isPresented: $confirming) {
                Button("Не сохранять", role: .destructive) { dismiss() }
                Button("Отмена", role: .cancel) {}
            }
            .sheet(item: $export) { value in ActivityView(items: [value.url]) }
            .sheet(item: $nativePreview, onDismiss: {
                if let previewFolder { try? FileManager.default.removeItem(at: previewFolder) }
                previewFolder = nil
            }) { value in NativeWorkspacePreview(payload: value) }
            .interactiveDismissDisabled(dirty || loading || saving)
            .task { await load() }
        }
    }

    private var editorActionsMenu: some View {
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        tree.item("file.download", L10n.text("Скачать файл"), symbol: "square.and.arrow.up") { share() }
        if ask != nil, snapshot != nil {
            tree.item("file.ask", L10n.text("Спросить агента с этим файлом"), symbol: "bubble.left.and.bubble.right", enabled: !dirty) {
                guard !dirty, let ask, let snapshot else { return }
                if snapshot.data.count <= 20 * 1024 * 1024 { ask(snapshot.data); dismiss() }
                else { problem = WorkspaceError.attachmentLimit.localizedDescription }
            }
        }
        return PersistentNativeMenu(scope: (profile?.uuidString ?? "") + "|" + entry.path, tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && snapshot != nil && !loading && !saving
        }, accessibilityTitle: L10n.text("Ещё"), enabled: snapshot != nil && !loading && !saving) {
            Image(systemName: "ellipsis.circle").accentActionForeground().frame(minWidth: 32, minHeight: 32)
        }
    }

    private var searchBar: some View {
        HStack {
            TextField("Найти", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
                .onSubmit { findNext(backwards: false) }
            Button { findNext(backwards: true) } label: { Image(systemName: "chevron.up") }
                .disabled(query.isEmpty)
            Button { findNext(backwards: false) } label: { Image(systemName: "chevron.down") }
                .disabled(query.isEmpty)
        }.padding(10)
    }

    private func findNext(backwards: Bool) {
        let ns = text as NSString
        guard !query.isEmpty, ns.length > 0 else { return }
        let location = min(selection.location, ns.length)
        let end = min(NSMaxRange(selection), ns.length)
        let range = backwards ? NSRange(location: 0, length: location) : NSRange(location: end, length: ns.length - end)
        let options: String.CompareOptions = backwards ? [.backwards, .caseInsensitive] : [.caseInsensitive]
        var match = ns.range(of: query, options: options, range: range)
        if match.location == NSNotFound {
            match = ns.range(of: query, options: options, range: NSRange(location: 0, length: ns.length))
        }
        if match.location != NSNotFound { selection = match }
    }

    @MainActor private func load() async {
        loading = true
        defer { loading = false }
        do {
            let value = try await read()
            let decoded = await Task.detached(priority: .userInitiated) { () -> String? in
                guard value.data.count <= 180_000, let text = String(data: value.data, encoding: .utf8),
                      !text.contains("\0"), Data(text.utf8) == value.data else { return nil }
                return text
            }.value
            let images: (original: UIImage, thumbnail: UIImage?)?
            if decoded == nil {
                // Decode the image container once per snapshot, never inside
                // the view body while menus/selection trigger invalidation.
                images = await ComposerMediaRendition.worker.imagePair(data: value.data, maxPixels: 1600)
            } else { images = nil }
            try Task.checkCancellation()
            snapshot = value
            previewImage = images?.original
            previewThumbnail = images?.thumbnail
            if let decoded {
                textMetrics = WorkspaceTextMetrics(decoded)
                text = decoded
                original = decoded
                textReadable = true
                editable = value.writable
            } else { editable = false; textReadable = false }
            problem = nil
        } catch { problem = L10n.error(error) }
    }

    @MainActor private func save() async {
        guard let snapshot, editable, !loading, !saving else { return }
        let new = text
        let data = Data(new.utf8)
        guard data.count <= 180_000 else { problem = WorkspaceError.tooLarge.localizedDescription; return }
        saving = true
        defer { saving = false }
        do {
            self.snapshot = try await write(snapshot, data)
            original = new
            problem = nil
        } catch { problem = L10n.error(error) }
    }

    private func openNativePreview() {
        guard let snapshot, !dirty, NativeWorkspacePreview.supportedName(entry.name) else { return }
        let isVideo = (entry.name as NSString).pathExtension.lowercased() == "mp4"
        if isVideo && !ProjectVideoRequest.validMP4(snapshot.data) {
            problem = CatalogLanguage.text("Не удалось открыть MP4 до 16 МБ.", "Could not open MP4 up to 16 MB.", "Не вдалося відкрити MP4 до 16 МБ.")
            return
        }
        do {
            let payload = try workspaceExport(name: entry.name, data: snapshot.data)
            guard isVideo || QLPreviewController.canPreview(payload.url as NSURL) else {
                try? FileManager.default.removeItem(at: payload.url.deletingLastPathComponent())
                problem = CatalogLanguage.text("Этот формат не поддерживает предпросмотр.", "This format cannot be previewed.", "Цей формат не підтримує передперегляд.")
                return
            }
            previewFolder = payload.url.deletingLastPathComponent()
            nativePreview = WorkspacePreviewPayload(url: payload.url, isVideo: isVideo)
        } catch { problem = L10n.error(error) }
    }

    private func share() {
        guard let snapshot else { return }
        do { export = try workspaceExport(name: entry.name, data: snapshot.data) }
        catch { problem = L10n.error(error) }
    }
}

/// UITextView gives accurate selection offsets and scroll-to-match, unlike a
/// SwiftUI TextEditor. Keep the text plain so typing/paste/undo stay lossless.
private struct CodeDocumentTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    let editable: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.isEditable = editable
        view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.keyboardDismissMode = .interactive
        view.showsVerticalScrollIndicator = false
        view.showsHorizontalScrollIndicator = false
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        view.text = text
        return view
    }
    func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.owner = self
        uiView.isEditable = editable
        if uiView.text != text { uiView.text = text }
        if uiView.selectedRange != selection, NSMaxRange(selection) <= (text as NSString).length {
            uiView.selectedRange = selection
            uiView.scrollRangeToVisible(selection)
        }
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var owner: CodeDocumentTextView
        init(_ owner: CodeDocumentTextView) { self.owner = owner }
        func textViewDidChange(_ textView: UITextView) { owner.text = textView.text; owner.selection = textView.selectedRange }
        func textViewDidChangeSelection(_ textView: UITextView) {
            if owner.selection != textView.selectedRange { owner.selection = textView.selectedRange }
        }
    }
}
