import SwiftUI

enum ProjectRoute: Hashable {
    case project(Project)
    case session(SessionInfo)
}

struct ProjectsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var path: [ProjectRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if store.isLoading && store.projects.isEmpty {
                    loadingRow
                } else if store.projects.isEmpty {
                    emptyState
                } else {
                    Section {
                        ForEach(store.projects) { project in
                            Button {
                                path.append(.project(project))
                            } label: {
                                ProjectRow(project: project)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("Проекты")
                    } footer: {
                        Text("Проекты создаются в OpenCode. Здесь можно открывать чаты и управлять ими.")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("OpenCode Chat")
            .refreshable {
                await store.refreshAll()
            }
            .task {
                if store.serverInfo == nil {
                    await store.refreshAll()
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        createDefaultChat()
                    } label: {
                        Image(systemName: "plus.bubble")
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .navigationDestination(for: ProjectRoute.self) { route in
                switch route {
                case .project(let project):
                    ProjectDetailView(project: project, path: $path)
                case .session(let session):
                    ChatView(session: session)
                }
            }
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("Загружаем проекты…")
                .foregroundStyle(.secondary)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "folder.badge.questionmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Проектов пока нет")
                .font(.headline)
            Text("Создайте чат кнопкой + или добавьте проект в OpenCode.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .listRowBackground(Color.clear)
    }

    private func createDefaultChat() {
        Task { @MainActor in
            if let session = await store.createSession(in: nil) {
                path.append(.session(session))
            }
        }
    }
}

private struct ProjectRow: View {
    let project: Project

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.14))
                Image(systemName: "folder.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text(project.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Text(project.canonical)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if let updated = project.updatedAt {
                Text(updated, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}
