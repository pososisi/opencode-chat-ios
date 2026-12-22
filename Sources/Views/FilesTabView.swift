import SwiftUI
import UniformTypeIdentifiers

struct FilesTabView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var router = AppRouter.shared
    @AppStorage("openedchat.selected.project") private var selectedProjectID = ""

    private var project: Project? {
        store.visibleProjects.first(where: { $0.id == selectedProjectID }) ?? store.visibleProjects.first
    }

    private enum Scope: Equatable { case project, projects, parent, server }
    @State private var scope: Scope = .project
    @State private var projectsRoot: String?
    @State private var showServerConfirmation = false
    @State private var failure: String?

    private var root: String? {
        switch scope {
        case .project: return project?.canonical ?? projectsRoot
        case .projects: return projectsRoot
        case .parent: return project.map { ($0.canonical as NSString).deletingLastPathComponent }
        case .server: return "/"
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let root {
                    if scope == .project, let project {
                        ProjectFilesView(project: project) { attachment in
                            router.openChat(project: project, attachment: attachment)
                        }.id(project.id + ":" + project.canonical)
                    } else {
                        WorkspaceBrowser(root: root, title: scope == .server ? L10n.text("Корень сервера") : L10n.text("Папка проектов"),
                            list: { relative in
                                try await store.listWorkspaceFiles(directory: root, path: relative).map {
                                    WorkspaceEntry(path: $0.path, isDirectory: $0.isDirectory, size: nil)
                                }
                            },
                            read: { relative in
                                WorkspaceSnapshot(data: try await store.readWorkspaceFile(directory: root, path: relative), modifiedAt: nil)
                            },
                            write: { relative, original, data in
                                try await store.saveWorkspaceFile(directory: root, path: relative, previous: original.data, data: data)
                                return WorkspaceSnapshot(data: data, modifiedAt: nil)
                            },
                            create: { relative, isDirectory in
                                try await store.createWorkspaceItem(directory: root, path: relative, isDirectory: isDirectory)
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
                    Menu {
                        if let project {
                            Button { scope = .project } label: { Label(project.displayName, systemImage: "folder.fill") }
                            if (project.canonical as NSString).deletingLastPathComponent != "/" {
                                Button { scope = .parent } label: { Label("Родительская папка", systemImage: "folder.badge.gearshape") }
                            }
                        }
                        Button { scope = .projects; Task { await loadRoot() } } label: { Label("Папка проектов", systemImage: "folder.badge.gearshape") }
                        Button { showServerConfirmation = true } label: { Label("Корень сервера", systemImage: "server.rack") }
                    } label: { Image(systemName: "folder") }
                    .accessibilityLabel("Выбрать папку")
                }
            }
            .confirmationDialog("Полный доступ к файлам сервера?", isPresented: $showServerConfirmation, titleVisibility: .visible) {
                Button("Открыть") { scope = .server }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Вне проекта могут находиться конфиденциальные файлы. Режим полного доступа не передаёт файлы агенту.")
            }
            .task { await loadRoot() }
            .onChange(of: selectedProjectID) { _ in scope = .project }
            .onChange(of: store.connection) { _ in scope = .project; projectsRoot = nil; Task { await loadRoot() } }
            .onDisappear { scope = .project }
        }
    }

    private func loadRoot() async {
        guard projectsRoot == nil else { return }
        do { projectsRoot = try await store.openCodeProjectsRoot(); failure = nil }
        catch { failure = L10n.error(error) }
    }

}

struct FileSharePayload: Identifiable {
    let id = UUID()
    let url: URL
}
