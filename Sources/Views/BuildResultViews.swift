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
        return name
    }

    static func isIPAPayload(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".ipa") || lower.hasSuffix(".ipa.zip")
    }
}

/// Keeps the last measured height of a build card in fast memory.
///
/// `LazyVStack` drops rows while scrolling; a recreated row starts in the
/// "loading" state, which is much shorter than the loaded one. When the data
/// arrives the card grows and everything below shifts — visually a jerk while
/// the finger is on the screen. Reserving the remembered height makes the card
/// keep its size from the very first frame.
enum BuildCardSizeMemory {
    private static let cache = NSCache<NSString, NSNumber>()

    static func height(for key: String) -> CGFloat? {
        guard let value = cache.object(forKey: key as NSString) else { return nil }
        return CGFloat(value.doubleValue)
    }

    static func remember(_ height: CGFloat, for key: String) {
        guard height.isFinite, height > 1 else { return }
        let rounded = height.rounded(.up)
        if let existing = cache.object(forKey: key as NSString),
           existing.doubleValue >= Double(rounded) {
            return
        }
        cache.setObject(NSNumber(value: Double(rounded)), forKey: key as NSString)
    }
}

private struct BuildCardHeightMemory: ViewModifier {
    let cardKey: String
    @State private var reservedHeight: CGFloat

    init(cardKey: String) {
        self.cardKey = cardKey
        _reservedHeight = State(initialValue: BuildCardSizeMemory.height(for: cardKey) ?? 0)
    }

    func body(content: Content) -> some View {
        content
            .frame(minHeight: reservedHeight, alignment: .top)
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { update(proxy.size.height) }
                        .onChange(of: proxy.size.height) { update($0) }
                }
            )
    }

    private func update(_ height: CGFloat) {
        BuildCardSizeMemory.remember(height, for: cardKey)
        // Only grow: while the card is loading it is shorter than the reserved
        // height, and shrinking the frame there would bring the jump back.
        if height > reservedHeight + 0.5 {
            reservedHeight = height
        }
    }
}

struct CodemagicBuildBubble: View {
    let record: CodemagicBuildRecord
    let project: Project?
    let sessionID: String
    var artifactRules: ArtifactDisplayRules? = nil

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var codemagic = CodemagicStore.shared
    @Environment(\.openURL) private var openURL

    @State private var errorText: String?
    @State private var busyArtifact: String?
    @State private var featherBusy: String?
    @State private var downloadProgress: Double?
    @State private var shareItem: BuildShareItem?
    @State private var savedNotice: String?

    var body: some View {
        HStack(alignment: .top) {
            bubbleContent
            Spacer(minLength: 20)
        }
        .modifier(BuildCardHeightMemory(cardKey: "codemagic-\(record.id)"))
        .task(id: record.id) {
            BuildNotifications.shared.requestAuthorization()
            // Ask once per build. The store coalesces the request, so a row
            // that is recreated while scrolling costs nothing.
            await codemagic.ensureInfo(buildID: record.id)
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
    }

    /// The store keeps the last fetched info for every build. The card only
    /// reads it, so a recreated row renders the full card immediately and
    /// never starts its own polling loop.
    private var displayedInfo: CodemagicBuildInfo? {
        codemagic.cachedInfo(for: record.id)
    }

    private var bubbleContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Сборка Codemagic", systemImage: "hammer.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                Spacer(minLength: 0)
                Text(displayedInfo?.statusText ?? "проверяем…")
                    .font(.caption2)
                    .foregroundStyle(displayedInfo?.isTerminal == true ? .secondary : AppTheme.accent)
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

            if let artifacts = displayedInfo?.artifacts, !artifacts.isEmpty {
                let visible = artifactRules?.selection(in: artifacts.map(\.name))
                    ?? Array(artifacts.indices)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(visible, id: \.self) { index in
                        artifactRow(artifacts[index])
                    }
                }
            } else if displayedInfo?.isTerminal == true {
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

                if BuildArtifactFiles.isIPAPayload(artifact.name) {
                    Button {
                        installInFeather(artifact)
                    } label: {
                        Label("В Feather", systemImage: "feather")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
                    .disabled(busyArtifact != nil || featherBusy != nil)
                }

                if busyArtifact == artifact.id || featherBusy == artifact.id {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            if busyArtifact == artifact.id, let downloadProgress {
                HStack(spacing: 8) {
                    ProgressView(value: downloadProgress)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 180)
                    Text("\(Int((downloadProgress * 100).rounded())) %")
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

    private func installInFeather(_ artifact: CodemagicArtifact) {
        errorText = nil
        guard let remote = artifact.downloadURL,
              let url = FeatherInstaller.importURL(for: remote) else {
            errorText = "Codemagic не отдал ссылку на артефакт."
            return
        }
        Task { @MainActor in
            openURL(url) { accepted in
                if !accepted {
                    errorText = "Feather не установлен на этом iPhone."
                }
            }
        }
    }

    /// The "Обновить" button. Everything else is handled by the shared store
    /// monitor, so the card has no polling loop to restart on every scroll.
    private func refresh() async {
        do {
            _ = try await codemagic.reloadInfo(buildID: record.id)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct GitHubRunBubble: View {
    let record: GitHubWorkflowRunRecord
    let project: Project?
    var artifactRules: ArtifactDisplayRules? = nil

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @Environment(\.openURL) private var openURL

    @State private var errorText: String?
    @State private var busyArtifact: Int?
    @State private var featherBusy: Int?
    @State private var downloadProgress: Double?
    @State private var shareItem: BuildShareItem?
    @State private var savedNotice: String?

    var body: some View {
        HStack(alignment: .top) {
            bubbleContent
            Spacer(minLength: 20)
        }
        .modifier(BuildCardHeightMemory(cardKey: "github-\(record.id)"))
        .task(id: record.id) {
            BuildNotifications.shared.requestAuthorization()
            // One shared fetch per workflow run, no matter how often the row
            // is rebuilt during scrolling.
            await github.ensureRun(for: record)
        }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
    }

    /// Same as the Codemagic card: the card only reads the store, so a
    /// recreated row is full-size from the first frame.
    private var displayedRun: GitHubWorkflowRun? {
        github.cachedRun(for: record)
    }

    private var displayedArtifacts: [GitHubArtifact] {
        github.cachedArtifacts(for: record) ?? []
    }

    private var bubbleContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("GitHub Actions", systemImage: "play.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                Spacer(minLength: 0)
                Text(displayedRun?.statusText ?? (record.runID == nil ? "запускаем…" : "проверяем…"))
                    .font(.caption2)
                    .foregroundStyle(displayedRun?.isTerminal == true ? .secondary : AppTheme.accent)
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

            if !displayedArtifacts.isEmpty {
                let visible = artifactRules?.selection(in: displayedArtifacts.map(\.fileName))
                    ?? Array(displayedArtifacts.indices)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(visible, id: \.self) { index in
                        artifactRow(displayedArtifacts[index])
                    }
                }
            } else if displayedRun?.isTerminal == true,
                      github.cachedArtifacts(for: record)?.isEmpty == true {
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

                if BuildArtifactFiles.isIPAPayload(artifact.fileName) {
                    Button {
                        installInFeather(artifact)
                    } label: {
                        Label("В Feather", systemImage: "feather")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
                    .disabled(busyArtifact != nil || featherBusy != nil)
                }

                if busyArtifact == artifact.id || featherBusy == artifact.id {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            if busyArtifact == artifact.id, let downloadProgress {
                HStack(spacing: 8) {
                    ProgressView(value: downloadProgress)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 180)
                    Text("\(Int((downloadProgress * 100).rounded())) %")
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

    private func installInFeather(_ artifact: GitHubArtifact) {
        errorText = nil
        featherBusy = artifact.id
        Task { @MainActor in
            defer { featherBusy = nil }
            do {
                let remote = try await github.artifactImportURL(artifact, repo: record.repo)
                guard let url = FeatherInstaller.importURL(for: remote) else {
                    errorText = "GitHub не отдал ссылку на артефакт."
                    return
                }
                openURL(url) { accepted in
                    if !accepted {
                        errorText = "Feather не установлен на этом iPhone."
                    }
                }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    /// The "Обновить" button; refreshing is otherwise owned by the store.
    private func refresh() async {
        do {
            _ = try await github.reloadRun(for: record)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}
