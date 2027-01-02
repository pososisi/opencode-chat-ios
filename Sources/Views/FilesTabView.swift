import SwiftUI
import UniformTypeIdentifiers

struct FilesTabView: View {
    let embedsNavigation: Bool

    init(embedsNavigation: Bool = true) { self.embedsNavigation = embedsNavigation }
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var router = AppRouter.shared
    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey("openedchat.selected.project") ?? "openedchat.selected.project") private var selectedProjectID = ""

    private var project: Project? {
        store.visibleProjects.first(where: { $0.id == selectedProjectID }) ?? store.visibleProjects.first
    }

    // Broad browsing never attaches files to the agent. Crossing from the
    // project/projects directory to the wider server requires confirmation.
    private enum Scope: Equatable { case project, projects, server(String) }
    @State private var scope: Scope = .project
    @State private var projectsRoot: String?
    @State private var requestedServerRoot = "/"
    @State private var showServerConfirmation = false
    @State private var failure: String?
    @State private var askDirectory = false
    @State private var invalidDirectory = false
    @State private var directoryInput = ""

    private var serverBrowsing: Bool {
        if case .server = scope { return true }
        return false
    }

    private var root: String? {
        switch scope {
        case .project: return project?.canonical ?? projectsRoot
        case .projects: return projectsRoot
        case .server(let path): return path
        }
    }

    private var canGoUp: Bool {
        guard let root else { return false }
        return root != "/" && !(root as NSString).deletingLastPathComponent.isEmpty
    }

    private var rootBack: (() -> Void)? {
        guard canGoUp else { return nil }
        return goUp
    }

    private var rootTitle: String {
        switch scope {
        case .projects: return L10n.text("Папка проектов")
        case .server(let path): return path == "/" ? L10n.text("Корень сервера") : (path as NSString).lastPathComponent
        case .project: return project?.displayName ?? L10n.text("Папка проектов")
        }
    }

    var body: some View {
        if embedsNavigation { NavigationStack { fileBody } }
        else { fileBody }
    }

    private var folderMenu: some View {
        let server = store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        tree.item("files.projects", L10n.text("Папка проектов"), symbol: "folder", checked: scope == .projects) {
            scope = .projects
            Task { await loadRoot() }
        }
        tree.item("files.absolute", L10n.text("Абсолютный путь"), symbol: "folder.badge.questionmark") {
            directoryInput = root ?? "/"; askDirectory = true
        }
        tree.item("files.root", L10n.text("Корень сервера"), symbol: "server.rack", checked: scope == .server("/")) { openServerRoot() }
        return PersistentNativeMenu(scope: server + "|files", tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && store.menuReceiptScope == server
        }, accessibilityTitle: L10n.text("Выбрать папку")) {
            Image(systemName: "folder").accentActionForeground().frame(minWidth: 32, minHeight: 32)
        }
    }

    private var fileBody: some View {
            let importScope = store.workspaceImportScope
            let importFullAccess = serverBrowsing
            return Group {
                if let root {
                    if scope == .project, let project {
                        ProjectFilesView(project: project, onRootBack: rootBack) { attachment in
                            router.openChat(project: project, attachment: attachment)
                        }.id(project.id + ":" + project.canonical)
                    } else {
                        WorkspaceBrowser(root: root, title: rootTitle,
                            list: { relative in
                                try await store.listWorkspaceFiles(directory: root, path: relative, serverBrowsing: serverBrowsing).map {
                                    WorkspaceEntry(path: $0.path, isDirectory: $0.isDirectory, size: nil)
                                }
                            },
                            read: { relative in
                                WorkspaceSnapshot(data: try await store.readWorkspaceFile(directory: root, path: relative, serverBrowsing: serverBrowsing), modifiedAt: nil)
                            },
                            write: { relative, original, data in
                                try await store.saveWorkspaceFile(directory: root, path: relative, previous: original.data, data: data, serverBrowsing: serverBrowsing)
                                return WorkspaceSnapshot(data: data, modifiedAt: nil)
                            },
                            create: { relative, isDirectory in
                                try await store.createWorkspaceItem(directory: root, path: relative, isDirectory: isDirectory, serverBrowsing: serverBrowsing)
                            }, onRootBack: rootBack, trash: serverBrowsing ? nil : { entry in
                                try await store.trashWorkspaceItem(directory: root, path: entry.path, isDirectory: entry.isDirectory)
                            }, importScope: importScope, importFile: { relative, reader, size, progress in
                                try await store.importWorkspaceFile(directory: root, path: relative, serverBrowsing: importFullAccess,
                                                                    expectedScope: importScope, reader: reader, size: size, progress: progress)
                            }).id(root + String(describing: scope))
                    }
                } else if let failure {
                    VStack(spacing: 12) {
                        Text(failure).foregroundStyle(.secondary)
                        Button("Повторить") { Task { await loadRoot() } }
                    }
                } else {
                    ProgressView("Читаем папки…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppBackdrop())
            .navigationTitle(Text("Файлы"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    folderMenu
                }
            }
            .alert("Полный доступ к файлам сервера?", isPresented: $showServerConfirmation) {
                Button("Открыть") { scope = .server(requestedServerRoot) }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Вне проекта могут находиться конфиденциальные файлы. Режим полного доступа не передаёт файлы агенту.")
            }
            .alert("Рабочая папка", isPresented: $askDirectory) {
                TextField("Абсолютный путь", text: $directoryInput).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Открыть") {
                    guard let target = ServerWorkspaceAccess.absolutePath(directoryInput) else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { invalidDirectory = true }
                        return
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { requestServerAccess(target) }
                }
                Button("Отмена", role: .cancel) {}
            }
            .alert(CatalogLanguage.text("Укажите абсолютный путь", "Enter an absolute path", "Вкажіть абсолютний шлях"), isPresented: $invalidDirectory) {
                Button("OK", role: .cancel) {}
            }
            .task { await loadRoot() }
            .onChange(of: selectedProjectID) { _ in scope = .project }
            .onChange(of: store.connection) { _ in
                scope = .project
                projectsRoot = nil
                failure = nil
                Task { await loadRoot() }
            }
    }

    private func openServerRoot() {
        requestServerAccess("/")
    }

    private func requestServerAccess(_ path: String) {
        if case .server = scope { scope = .server(path); return }
        requestedServerRoot = path
        showServerConfirmation = true
    }

    private func goUp() {
        guard let root, canGoUp else { return }
        let parent = (root as NSString).deletingLastPathComponent
        // Most projects are direct children of the dedicated projects directory.
        // For legacy projects in other locations the same Back action can open
        // their actual parent, but only after the owner confirms broader access.
        if scope == .project, parent == projectsRoot {
            scope = .projects
        } else if case .server = scope {
            scope = .server(parent)
        } else {
            requestServerAccess(parent)
        }
    }

    private func loadRoot() async {
        guard projectsRoot == nil else { return }
        let connection = store.connection
        do {
            let discovered = try await store.openCodeProjectsRoot()
            guard !Task.isCancelled, store.connection == connection else { return }
            projectsRoot = discovered
            failure = nil
        } catch {
            guard !Task.isCancelled, store.connection == connection else { return }
            failure = L10n.error(error)
        }
    }
}

struct FileSharePayload: Identifiable {
    let id = UUID()
    let url: URL
}
