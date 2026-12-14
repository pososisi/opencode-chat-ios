import SwiftUI

struct GitStatusBar: View {
    let repo: String
    let directory: String?
    let onTap: () -> Void

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @State private var summary: GitHubRepoSummary?
    @State private var workingChanges: Int?
    @State private var errorText: String?
    @State private var isLoading = true

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(repo)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)

                    if let summary {
                        Text(summaryLine(summary))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let errorText {
                        Text(errorText)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.warning)
                            .lineLimit(1)
                    } else {
                        Text(isLoading ? "Загружаем git…" : "git")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 6)

                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                GlassPillBackground()
            }
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .task(id: "\(repo)|\(directory ?? "")") {
            await load()
        }
    }

    private func summaryLine(_ summary: GitHubRepoSummary) -> String {
        return "\(changesLabel(summary)) · \(summary.fileCount) файлов · \(summary.repo.defaultBranch)"
    }

    private func changesLabel(_ summary: GitHubRepoSummary) -> String {
        if let workingChanges {
            return workingChanges == 0 ? "нет изменений" : "\(workingChanges) изменений"
        }
        guard let openChanges = summary.openChanges else { return "изменения недоступны" }
        return openChanges == 0 ? "нет изменений" : "\(openChanges) изменений"
    }

    private func load() async {
        isLoading = true
        errorText = nil
        workingChanges = nil
        do {
            summary = try await github.summary(for: repo)
        } catch {
            summary = nil
            if let gitError = error as? GitHubError, case .unauthorized = gitError {
                errorText = github.permissionMessage
            } else {
                errorText = error.localizedDescription
            }
        }
        isLoading = false
        if let directory {
            workingChanges = await store.gitWorkingChanges(directory: directory)
        }
    }
}

struct GitHubRepoView: View {
    let repo: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var github = GitHubStore.shared

    @State private var summary: GitHubRepoSummary?
    @State private var commits: [GitHubCommit] = []
    @State private var selectedTab = 0
    @State private var isLoading = true
    @State private var errorText: String?

    private var files: [GitHubTreeEntry] {
        (summary?.treeEntries ?? [])
            .filter { !$0.isDirectory }
            .sorted { $0.path.localizedCaseInsensitiveCompare($1.path) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header

                Picker("Раздел", selection: $selectedTab) {
                    Text("Файлы").tag(0)
                    Text("История").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                if isLoading {
                    Spacer()
                    ProgressView("Загружаем GitHub…")
                    Spacer()
                } else if let errorText {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "lock.trianglebadge.exclamationmark")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(AppTheme.warning)
                        Text(errorText)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                        Text("Проверьте права токена и выбранные репозитории.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 30)
                    Spacer()
                } else if selectedTab == 0 {
                    filesList
                } else {
                    historyList
                }
            }
            .navigationTitle(repo)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .task {
            await load()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(AppTheme.accent)
                Text(repo)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                if let summary {
                    Text(summary.openChanges.map { "\($0) изменений" } ?? "изменения недоступны")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(AppTheme.accent.opacity(0.12)))
                }
            }

            if let summary {
                Text("Ветка \(summary.repo.defaultBranch) · \(summary.fileCount) файлов")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var filesList: some View {
        List {
            if files.isEmpty {
                Text("В репозитории нет файлов или нет доступа к дереву.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(files.prefix(600)) { entry in
                    HStack(spacing: 7) {
                        Image(systemName: icon(for: entry))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text(entry.path)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.leading, CGFloat(min(entry.depth, 7)) * 8)
                }
            }
        }
        .listStyle(.plain)
    }

    private var historyList: some View {
        List {
            if commits.isEmpty {
                Text("История пуста или нет доступа к коммитам.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(commits) { commit in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(commit.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            Text(commit.shortSHA)
                                .font(.system(.caption2, design: .monospaced))
                            Text("·")
                            Text(commit.authorName)
                                .lineLimit(1)
                            if let date = commit.date {
                                Text("·")
                                Text(date, style: .relative)
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .listStyle(.plain)
    }

    private func icon(for entry: GitHubTreeEntry) -> String {
        let ext = URL(fileURLWithPath: entry.path).pathExtension.lowercased()
        switch ext {
        case "swift", "m", "mm", "h":
            return "swift"
        case "js", "ts", "tsx", "jsx":
            return "curlybraces"
        case "json", "yml", "yaml", "toml", "plist":
            return "gearshape"
        case "md", "txt":
            return "doc.text"
        case "png", "jpg", "jpeg", "gif", "svg", "webp":
            return "photo"
        default:
            return "doc"
        }
    }

    private func summaryLine(_ summary: GitHubRepoSummary) -> String {
        let changes = summary.openChanges.map { "\($0) изменений" } ?? "изменения недоступны"
        return "\(changes) · \(summary.fileCount) файлов · \(summary.repo.defaultBranch)"
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            let loaded = try await github.summary(for: repo)
            summary = loaded
            commits = try await github.commits(for: repo, branch: loaded.repo.defaultBranch)
        } catch {
            summary = nil
            commits = []
            if let gitError = error as? GitHubError, case .unauthorized = gitError {
                errorText = github.permissionMessage
            } else {
                errorText = error.localizedDescription
            }
        }
        isLoading = false
    }
}
