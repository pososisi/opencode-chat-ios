import SwiftUI

struct BuildShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

enum BuildArtifactError: LocalizedError {
    case noProject

    var errorDescription: String? {
        switch self {
        case .noProject:
            return "Не удалось определить проект для сохранения файла."
        }
    }
}

enum BuildArtifactFiles {
    static func temporaryURL(data: Data, name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenedChatBuilds", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let leaf = URL(fileURLWithPath: name).lastPathComponent
        let fileName = leaf.isEmpty ? "artifact" : leaf
        let url = folder.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func sizeText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    static func displayName(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.hasSuffix(".ipa.zip") {
            return String(name.dropLast(4))
        }
        return name
    }

    static func resolvedDisplayName(_ name: String, rules: ArtifactDisplayRules?) -> String {
        if let custom = rules?.customName(for: name), !custom.isEmpty {
            return custom
        }
        return displayName(name)
    }

    static func resolvedDownloadName(_ name: String, rules: ArtifactDisplayRules?) -> String {
        if let custom = rules?.customName(for: name), !custom.isEmpty {
            return custom
        }
        return downloadName(name)
    }

    static func downloadName(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.hasSuffix(".ipa.zip") {
            return String(name.dropLast(4))
        }
        if lower.hasSuffix(".zip") {
            return name
        }
        return name + ".zip"
    }
}

struct CodemagicBuildBubble: View {
    let record: CodemagicBuildRecord
    let project: Project?
    let sessionID: String
    var artifactRules: ArtifactDisplayRules? = nil

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var codemagic = CodemagicStore.shared

    @State private var info: CodemagicBuildInfo?
    @State private var errorText: String?
    @State private var busyArtifact: String?
    @State private var downloadProgress: Double?
    @State private var shareItem: BuildShareItem?
    @State private var savedNotice: String?

    var body: some View {
        HStack(alignment: .top) {
            bubbleContent
            Spacer(minLength: 20)
        }
        .task(id: record.id) {
            await poll()
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
    }

    private var bubbleContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Сборка Codemagic", systemImage: "hammer.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                Spacer(minLength: 0)
                Text(info?.statusText ?? "проверяем…")
                    .font(.caption2)
                    .foregroundStyle(info?.isTerminal == true ? .secondary : AppTheme.accent)
            }

            Text("build \(record.id)")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            if let errorText {
                Text(errorText)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let artifacts = info?.artifacts, !artifacts.isEmpty {
                let visible = artifactRules?.selection(in: artifacts.map(\.name))
                    ?? Array(artifacts.indices)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(visible, id: \.self) { index in
                        artifactRow(artifacts[index])
                    }
                }
            } else if info?.isTerminal == true {
                Text("Сборка завершилась без артефактов.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let savedNotice {
                Text(savedNotice)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }

            HStack(spacing: 12) {
                if let url = record.url {
                    Link(destination: url) {
                        Label("Открыть", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                    }
                }

                Button {
                    Task { await refresh() }
                } label: {
                    Label("Обновить", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: 320, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.accent.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AppTheme.accent.opacity(0.22), lineWidth: 1)
        )
    }

    private func artifactRow(_ artifact: CodemagicArtifact) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "doc.zipper")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(BuildArtifactFiles.resolvedDisplayName(artifact.name, rules: artifactRules))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(BuildArtifactFiles.sizeText(artifact.sizeInBytes))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                Button {
                    handle(artifact, saveToProject: false)
                } label: {
                    Label("Скачать", systemImage: "square.and.arrow.down")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
                .disabled(busyArtifact != nil)

                Button {
                    handle(artifact, saveToProject: true)
                } label: {
                    Label("В проект", systemImage: "folder.badge.plus")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
                .disabled(busyArtifact != nil)

                if busyArtifact == artifact.id {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            if busyArtifact == artifact.id {
                HStack(spacing: 8) {
                    ProgressView(value: downloadProgress ?? 0)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 180)
                    Text("\(Int(((downloadProgress ?? 0) * 100).rounded())) %")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func handle(_ artifact: CodemagicArtifact, saveToProject: Bool) {
        busyArtifact = artifact.id
        downloadProgress = 0
        errorText = nil
        savedNotice = nil

        Task { @MainActor in
            defer {
                busyArtifact = nil
                downloadProgress = nil
            }
            do {
                let data = try await codemagic.downloadArtifact(artifact) { value in
                    Task { @MainActor in
                        downloadProgress = value
                    }
                }
                let fileName = BuildArtifactFiles.resolvedDownloadName(
                    artifact.name,
                    rules: artifactRules
                )
                if saveToProject {
                    guard let project else { throw BuildArtifactError.noProject }
                    let path = try await store.saveBuildArtifact(
                        project: project,
                        fileName: fileName,
                        data: data
                    )
                    savedNotice = "Сохранено: \(path)"
                    let signal = AgentSignals.artifactSaved(
                        source: "Codemagic",
                        name: fileName,
                        path: path
                    )
                    Task { await store.notifyAgent(signal, sessionID: sessionID) }
                } else {
                    let url = try BuildArtifactFiles.temporaryURL(data: data, name: fileName)
                    shareItem = BuildShareItem(url: url)
                }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func poll() async {
        BuildNotifications.shared.requestAuthorization()
        await refresh()
        while !Task.isCancelled, info?.isTerminal != true {
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if Task.isCancelled { return }
            await refresh()
        }
    }

    private func refresh() async {
        do {
            let info = try await codemagic.buildInfo(buildID: record.id)
            self.info = info
            codemagic.apply(info, buildID: record.id)
        } catch {
            if info == nil {
                errorText = error.localizedDescription
            }
        }
    }
}

struct GitHubRunBubble: View {
    let record: GitHubWorkflowRunRecord
    let project: Project?
    var artifactRules: ArtifactDisplayRules? = nil

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared

    @State private var run: GitHubWorkflowRun?
    @State private var artifacts: [GitHubArtifact] = []
    @State private var errorText: String?
    @State private var busyArtifact: Int?
    @State private var downloadProgress: Double?
    @State private var shareItem: BuildShareItem?
    @State private var savedNotice: String?

    var body: some View {
        HStack(alignment: .top) {
            bubbleContent
            Spacer(minLength: 20)
        }
        .task(id: record.id) {
            await poll()
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
    }

    private var bubbleContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("GitHub Actions", systemImage: "play.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                Spacer(minLength: 0)
                Text(run?.statusText ?? (record.runID == nil ? "запускаем…" : "проверяем…"))
                    .font(.caption2)
                    .foregroundStyle(run?.isTerminal == true ? .secondary : AppTheme.accent)
            }

            Text(record.workflowFile)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            if let errorText {
                Text(errorText)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !artifacts.isEmpty {
                let visible = artifactRules?.selection(in: artifacts.map(\.fileName))
                    ?? Array(artifacts.indices)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(visible, id: \.self) { index in
                        artifactRow(artifacts[index])
                    }
                }
            } else if run?.isTerminal == true {
                Text("Workflow завершился без артефактов.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let savedNotice {
                Text(savedNotice)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }

            HStack(spacing: 12) {
                if let url = record.url {
                    Link(destination: url) {
                        Label("Открыть", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                    }
                }

                Button {
                    Task { await refresh() }
                } label: {
                    Label("Обновить", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: 320, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.accent.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AppTheme.accent.opacity(0.22), lineWidth: 1)
        )
    }

    private func artifactRow(_ artifact: GitHubArtifact) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "doc.zipper")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(BuildArtifactFiles.resolvedDisplayName(artifact.fileName, rules: artifactRules))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(BuildArtifactFiles.sizeText(artifact.sizeInBytes))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                Button {
                    handle(artifact, saveToProject: false)
                } label: {
                    Label("Скачать", systemImage: "square.and.arrow.down")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
                .disabled(busyArtifact != nil)

                Button {
                    handle(artifact, saveToProject: true)
                } label: {
                    Label("В проект", systemImage: "folder.badge.plus")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
                .disabled(busyArtifact != nil)

                if busyArtifact == artifact.id {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            if busyArtifact == artifact.id {
                HStack(spacing: 8) {
                    ProgressView(value: downloadProgress ?? 0)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 180)
                    Text("\(Int(((downloadProgress ?? 0) * 100).rounded())) %")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func handle(_ artifact: GitHubArtifact, saveToProject: Bool) {
        busyArtifact = artifact.id
        downloadProgress = 0
        errorText = nil
        savedNotice = nil

        Task { @MainActor in
            defer {
                busyArtifact = nil
                downloadProgress = nil
            }
            do {
                let data = try await github.downloadArtifact(artifact, repo: record.repo) { value in
                    Task { @MainActor in
                        downloadProgress = value
                    }
                }
                let fileName = BuildArtifactFiles.resolvedDownloadName(
                    artifact.fileName,
                    rules: artifactRules
                )
                if saveToProject {
                    guard let project else { throw BuildArtifactError.noProject }
                    let path = try await store.saveBuildArtifact(
                        project: project,
                        fileName: fileName,
                        data: data
                    )
                    savedNotice = "Сохранено: \(path)"
                    let signal = AgentSignals.artifactSaved(
                        source: "GitHub Actions",
                        name: fileName,
                        path: path
                    )
                    Task { await store.notifyAgent(signal, sessionID: record.sessionID) }
                } else {
                    let url = try BuildArtifactFiles.temporaryURL(data: data, name: fileName)
                    shareItem = BuildShareItem(url: url)
                }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func poll() async {
        BuildNotifications.shared.requestAuthorization()
        await refresh()
        while !Task.isCancelled, run?.isTerminal != true {
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if Task.isCancelled { return }
            await refresh()
        }
    }

    private func refresh() async {
        do {
            let resolved = try await github.resolvedRun(for: record)
            if let resolved {
                run = resolved
                github.apply(resolved, for: record)
                if resolved.isTerminal {
                    artifacts = try await github.artifacts(repo: record.repo, runID: resolved.id)
                }
            }
        } catch {
            if run == nil {
                errorText = error.localizedDescription
            }
        }
    }
}
