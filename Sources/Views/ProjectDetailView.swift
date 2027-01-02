import SwiftUI

struct ProjectDetailView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let project: Project
    @Binding var path: [ProjectRoute]

    @EnvironmentObject private var store: AppStore

    @State private var isRenaming = false
    @State private var newName = ""

    private var currentProject: Project {
        store.projects.first { $0.id == project.id } ?? project
    }

    private var sessions: [SessionInfo] {
        store.sessionsByProject[project.id] ?? []
    }

    var body: some View {
        List {
            Section {
                if sessions.isEmpty {
                    Text("В этом проекте пока нет чатов.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sessions) { session in
                        chatContextRow(session)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            delete(sessions[index])
                        }
                    }
                }
            } header: {
                Text("Чаты")
            } footer: {
                Text(currentProject.canonical)
                    .font(.caption2)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(currentProject.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                projectMenu
            }
        }
        .alert("Название проекта", isPresented: $isRenaming) {
            TextField("Название", text: $newName)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") {
                renameProject()
            }
        }
        .task {
            await store.loadSessions(projectID: project.id)
        }
        .refreshable {
            await store.loadSessions(projectID: project.id)
        }
    }

    private func chatContextRow(_ session: SessionInfo) -> some View {
        let server = store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        let target = currentProject.scopedID
        func current() -> SessionInfo? {
            guard store.menuReceiptScope == server, EngineRegistry.shared.activeProfile?.id == profile,
                  currentProject.scopedID == target else { return nil }
            return sessions.first { $0.id == session.id }
        }
        return StableMenuContent(snapshot: MenuContentSnapshot(server, profile, target, session.id, session.displayTitle, session.updatedAt, AppLanguage.current.code, paletteRevision)) {
            Button {
                if let fresh = current() { path.append(.session(fresh)) }
            } label: { SessionRow(session: session) }
            .buttonStyle(.plain)
            .contextMenu {
                Button(role: .destructive) { if let fresh = current() { delete(fresh) } } label: {
                    Label("Удалить чат", systemImage: "trash")
                }
            }
        }.equatable()
    }

    private var projectMenu: some View {
        let server = store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        let target = currentProject.scopedID
        var tree = NativeMenuTree()
        tree.item("project.rename", L10n.text("Переименовать проект"), symbol: "pencil") {
            newName = currentProject.displayName; isRenaming = true
        }
        tree.item("project.newchat", L10n.text("Новый чат"), symbol: "plus.bubble") { createSession() }
        return PersistentNativeMenu(scope: server + "|" + target, tree: tree.guarding {
            store.menuReceiptScope == server && EngineRegistry.shared.activeProfile?.id == profile && currentProject.scopedID == target
        }, accessibilityTitle: L10n.text("Ещё")) {
            Image(systemName: "ellipsis.circle").accentActionForeground().frame(minWidth: 32, minHeight: 32)
        }
    }

    private func createSession() {
        path.append(.session(store.draftSession(project: currentProject)))
    }

    private func delete(_ session: SessionInfo) {
        Task { @MainActor in
            _ = await store.deleteSession(session)
        }
    }

    private func renameProject() {
        let name = newName
        Task { @MainActor in
            await store.renameProject(project, name: name)
        }
    }
}

private struct SessionRow: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let session: SessionInfo

    var body: some View {
        let _ = paletteRevision
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(AppTheme.accent.opacity(0.14))
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(session.displayTitle)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                if let updated = session.updatedAt {
                    Text(updated, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}
