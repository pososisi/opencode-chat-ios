import Foundation

struct GitHubWorkflowRunRecord: Codable, Identifiable, Hashable {
    let id: String
    let sessionID: String
    var messageID: String? = nil
    let repo: String
    let workflowID: Int
    let workflowFile: String
    let workflowName: String
    let branch: String
    let runID: Int?
    let createdAt: Date
    var completedAt: Date?

    var url: URL? {
        if let runID {
            return URL(string: "https://github.com/\(repo)/actions/runs/\(runID)")
        }
        return URL(string: "https://github.com/\(repo)/actions/workflows/\(workflowFile)")
    }

    func withRunID(_ value: Int) -> GitHubWorkflowRunRecord {
        GitHubWorkflowRunRecord(
            id: id,
            sessionID: sessionID,
            messageID: messageID,
            repo: repo,
            workflowID: workflowID,
            workflowFile: workflowFile,
            workflowName: workflowName,
            branch: branch,
            runID: value,
            createdAt: createdAt,
            completedAt: completedAt
        )
    }
}

@MainActor
final class GitHubStore: ObservableObject {
    static let shared = GitHubStore()

    @Published var integrationEnabled = UserDefaults.standard.object(forKey: "integration.github.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(integrationEnabled, forKey: "integration.github.enabled") }
    }
    @Published private(set) var token: String?
    @Published private(set) var tokenLabel: String
    @Published private(set) var login: String?
    @Published private(set) var repos: [GitHubRepo] = []
    @Published private(set) var projectRepos: [String: String] = [:]
    @Published private(set) var workflowRunsBySession: [String: [GitHubWorkflowRunRecord]] = [:]
    @Published private(set) var runCache: [String: GitHubWorkflowRun] = [:]
    /// Bumped when artifact lists arrive, so cards that read the cache learn
    /// about them without owning a loading task of their own.
    @Published private(set) var artifactsRevision = 0
    /// Artifact lists of finished workflows. They never change, so keeping them
    /// in memory avoids reloading and resizing the card when a row is recreated.
    private var artifactCacheByRecord: [String: [GitHubArtifact]] = [:]
    @Published var isBusy = false
    @Published var errorMessage: String?

    private var notifiedRuns: Set<String>
    private var monitorTask: Task<Void, Never>?

    private let tokenKey = "github.token"
    private let labelKey = "github.token.label"
    private let loginKey = "github.login"
    private let mapKey = "github.project.repos"
    private let runsKey = "github.workflow.runs"
    private let notifiedKey = "github.notified.runs"

    private init() {
        notifiedRuns = Set(UserDefaults.standard.stringArray(forKey: notifiedKey) ?? [])
        token = KeychainStore.read(tokenKey)
        tokenLabel = UserDefaults.standard.string(forKey: labelKey) ?? "GitHub token"
        login = UserDefaults.standard.string(forKey: loginKey)
        projectRepos = UserDefaults.standard.dictionary(forKey: mapKey) as? [String: String] ?? [:]
        if let data = UserDefaults.standard.data(forKey: runsKey),
           let decoded = try? JSONDecoder().decode([String: [GitHubWorkflowRunRecord]].self, from: data) {
            workflowRunsBySession = decoded
        }
    }

    var isConnected: Bool {
        token != nil
    }

    var isConfigured: Bool {
        guard integrationEnabled, let token else { return false }
        return !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var permissionMessage: String {
        "Нет разрешения в «\(tokenLabel)»"
    }

    private var client: GitHubClient? {
        guard integrationEnabled, let token else { return nil }
        return GitHubClient(token: token)
    }

    func connect(token rawToken: String, label: String) async -> Bool {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Вставьте GitHub token."
            return false
        }

        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = name.isEmpty ? "GitHub token" : name
        let candidate = GitHubClient(token: trimmed)

        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            let user = try await candidate.user()
            let loadedRepos = try await candidate.repos()
            token = trimmed
            integrationEnabled = true
            tokenLabel = resolvedLabel
            login = user.login
            repos = loadedRepos
            KeychainStore.save(trimmed, for: tokenKey)
            UserDefaults.standard.set(resolvedLabel, forKey: labelKey)
            UserDefaults.standard.set(user.login, forKey: loginKey)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func disconnect() {
        token = nil
        login = nil
        repos = []
        projectRepos = [:]
        workflowRunsBySession = [:]
        runCache = [:]
        artifactCacheByRecord = [:]
        errorMessage = nil
        notifiedRuns = []
        KeychainStore.delete(tokenKey)
        UserDefaults.standard.removeObject(forKey: labelKey)
        UserDefaults.standard.removeObject(forKey: loginKey)
        UserDefaults.standard.removeObject(forKey: mapKey)
        UserDefaults.standard.removeObject(forKey: runsKey)
        UserDefaults.standard.removeObject(forKey: notifiedKey)
    }

    func refreshRepos() async {
        guard let client else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            repos = try await client.repos()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func repo(for project: Project?) -> String? {
        guard let project else { return nil }
        return projectRepos[project.scopedCanonical] ?? projectRepos[project.scopedID]
    }

    /// Verify the exact repository against the currently configured key, without mutating associations.
    func verifiedRepo(_ requested: String) async throws -> GitHubRepo {
        guard let client else { throw GitHubError.notConfigured }
        guard let slug = OpenedMenuRequest.repoSlug(requested), slug == requested else {
            throw URLError(.badURL)
        }
        let result = try await client.repo(fullName: slug)
        guard result.fullName.caseInsensitiveCompare(requested) == .orderedSame else {
            throw URLError(.badServerResponse)
        }
        return result
    }

    func defaultBranch(for repo: String) async -> String {
        if let cached = repos.first(where: { $0.fullName == repo }) {
            return cached.defaultBranch
        }
        guard let client else { return "main" }
        return (try? await client.repo(fullName: repo))?.defaultBranch ?? "main"
    }

    func fileContent(repo: String, path: String, branch: String) async throws -> String? {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.fileContent(fullName: repo, path: path, branch: branch)
    }

    func bind(project: Project, repo: String?) {
        let previous = projectRepos[project.scopedCanonical] ?? projectRepos[project.scopedID]
        if let repo, !repo.isEmpty {
            projectRepos[project.scopedCanonical] = repo
        } else {
            projectRepos.removeValue(forKey: project.scopedCanonical)
            projectRepos.removeValue(forKey: project.scopedID)
        }
        UserDefaults.standard.set(projectRepos, forKey: mapKey)

        if previous != repo {
            CodemagicStore.shared.disconnect(project: project)
        }
    }

    func backupJSON() -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        return [
            "token": token ?? "",
            "tokenLabel": tokenLabel,
            "login": login ?? "",
            "projectRepos": projectRepos,
            "workflowRuns": workflowRunsBySession.mapValues { records in
                records.map { record in
                    [
                        "id": record.id,
                        "sessionID": record.sessionID,
                        "messageID": record.messageID ?? "",
                        "repo": record.repo,
                        "workflowID": record.workflowID,
                        "workflowFile": record.workflowFile,
                        "workflowName": record.workflowName,
                        "branch": record.branch,
                        "runID": record.runID ?? 0,
                        "createdAt": formatter.string(from: record.createdAt),
                        "completedAt": record.completedAt.map { formatter.string(from: $0) } ?? ""
                    ] as [String: Any]
                }
            }
        ]
    }

    func restore(from payload: [String: Any]) {
        let restoredToken = (payload["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !restoredToken.isEmpty {
            token = restoredToken
            KeychainStore.save(restoredToken, for: tokenKey)
        }
        let label = (payload["tokenLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !label.isEmpty {
            tokenLabel = label
            UserDefaults.standard.set(label, forKey: labelKey)
        }
        let restoredLogin = (payload["login"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !restoredLogin.isEmpty {
            login = restoredLogin
            UserDefaults.standard.set(restoredLogin, forKey: loginKey)
        }
        if let repos = payload["projectRepos"] as? [String: String] {
            projectRepos = repos
            UserDefaults.standard.set(repos, forKey: mapKey)
        }
        if let rawRuns = payload["workflowRuns"] as? [String: [[String: Any]]] {
            let formatter = ISO8601DateFormatter()
            var restored: [String: [GitHubWorkflowRunRecord]] = [:]
            for (sessionID, items) in rawRuns {
                restored[sessionID] = items.compactMap { item in
                    guard let id = item["id"] as? String,
                          let repo = item["repo"] as? String else { return nil }
                    let createdAt = (item["createdAt"] as? String).flatMap { formatter.date(from: $0) } ?? Date()
                    let completedAt = (item["completedAt"] as? String).flatMap { formatter.date(from: $0) }
                    let runID = item["runID"] as? Int
                    return GitHubWorkflowRunRecord(
                        id: id,
                        sessionID: item["sessionID"] as? String ?? sessionID,
                        messageID: (item["messageID"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                        repo: repo,
                        workflowID: item["workflowID"] as? Int ?? 0,
                        workflowFile: item["workflowFile"] as? String ?? "",
                        workflowName: item["workflowName"] as? String ?? "",
                        branch: item["branch"] as? String ?? "main",
                        runID: (runID ?? 0) > 0 ? runID : nil,
                        createdAt: createdAt,
                        completedAt: completedAt
                    )
                }
            }
            workflowRunsBySession = restored
            persistRuns()
        }
    }

    func unbind(project: Project) {
        bind(project: project, repo: nil)
    }

    func summary(for fullName: String) async throws -> GitHubRepoSummary {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.summary(fullName: fullName)
    }

    func tree(for fullName: String, branch: String) async throws -> [GitHubTreeEntry] {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.tree(fullName: fullName, branch: branch)
    }

    func commits(for fullName: String, branch: String) async throws -> [GitHubCommit] {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.commits(fullName: fullName, branch: branch)
    }

    func workflowRuns(for sessionID: String) -> [GitHubWorkflowRunRecord] {
        workflowRunsBySession[EngineRegistry.shared.activeProfile?.storageKey(sessionID) ?? sessionID] ?? []
    }

    func workflows(repo: String) async throws -> [GitHubWorkflow] {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.workflows(fullName: repo)
    }

    func runWorkflow(
        project: Project,
        sessionID: String,
        messageID: String? = nil,
        requestedFile: String?
    ) async throws -> GitHubWorkflowRunRecord {
        guard let client else { throw GitHubError.notConfigured }
        guard let repo = repo(for: project), !repo.isEmpty else {
            throw GitHubError.notConfigured
        }

        let branch = await defaultBranch(for: repo)
        let workflows = try await client.workflows(fullName: repo)
        let active = workflows.filter { ($0.state ?? "active") == "active" }
        let candidates = active.isEmpty ? workflows : active
        guard !candidates.isEmpty else {
            throw GitHubError.api(404, "В репозитории нет GitHub Actions workflows. Добавьте файл в .github/workflows.")
        }

        let workflow: GitHubWorkflow
        if let requestedFile,
           !requestedFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let wanted = requestedFile.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let match = candidates.first(where: {
                $0.fileName == wanted
                    || $0.path == wanted
                    || $0.name == wanted
                    || $0.fileName == URL(fileURLWithPath: wanted).lastPathComponent
            }) else {
                throw GitHubError.api(404, "Workflow «\(wanted)» не найден в .github/workflows.")
            }
            workflow = match
        } else {
            workflow = candidates[0]
        }

        let startedAt = Date()
        try await client.dispatchWorkflow(fullName: repo, workflowID: workflow.id, ref: branch)

        var runID: Int?
        for attempt in 0..<6 {
            let delay: UInt64 = attempt == 0 ? 800_000_000 : 2_000_000_000
            try? await Task.sleep(nanoseconds: delay)
            if let runs = try? await client.workflowRuns(fullName: repo, workflowID: workflow.id),
               let run = runs.first(where: { ($0.date ?? .distantPast) >= startedAt.addingTimeInterval(-20) }) {
                runID = run.id
                break
            }
        }

        let record = GitHubWorkflowRunRecord(
            id: UUID().uuidString,
            sessionID: sessionID,
            messageID: messageID,
            repo: repo,
            workflowID: workflow.id,
            workflowFile: workflow.fileName,
            workflowName: workflow.name,
            branch: branch,
            runID: runID,
            createdAt: Date()
        )
        workflowRunsBySession[project.storageKey(sessionID), default: []].append(record)
        persistRuns()
        return record
    }

    func resolvedRun(for record: GitHubWorkflowRunRecord) async throws -> GitHubWorkflowRun? {
        guard let client else { throw GitHubError.notConfigured }

        if let runID = record.runID {
            return try await client.run(fullName: record.repo, runID: runID)
        }

        let runs = try await client.workflowRuns(fullName: record.repo, workflowID: record.workflowID)
        guard let run = runs.first(where: {
            ($0.date ?? .distantPast) >= record.createdAt.addingTimeInterval(-30)
        }) else {
            return nil
        }

        if let key = workflowRunsBySession.first(where: { $0.value.contains(where: { $0.id == record.id }) })?.key,
           var records = workflowRunsBySession[key],
           let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record.withRunID(run.id)
            workflowRunsBySession[key] = records
            persistRuns()
        }
        return run
    }

    func cachedRun(for record: GitHubWorkflowRunRecord) -> GitHubWorkflowRun? {
        runCache[record.id]
    }

    private var runRequests: Set<String> = []
    private var artifactRequests: Set<String> = []
    private var failedRunLoads: Set<String> = []
    private var failedArtifactLoads: Set<String> = []

    /// Same contract as `CodemagicStore.ensureInfo`: the card asks once, the
    /// store remembers the answer, and recreating the row never starts another
    /// request. Once a run is terminal its artifacts are fetched exactly once.
    func ensureRun(for record: GitHubWorkflowRunRecord) async {
        if let run = runCache[record.id] {
            if run.isTerminal {
                await loadArtifactsIfNeeded(for: record, runID: run.id)
            }
            return
        }
        guard !runRequests.contains(record.id), !failedRunLoads.contains(record.id) else { return }
        runRequests.insert(record.id)
        defer { runRequests.remove(record.id) }

        do {
            guard let run = try await resolvedRun(for: record) else { return }
            failedRunLoads.remove(record.id)
            apply(run, for: record)
            if run.isTerminal {
                await loadArtifactsIfNeeded(for: record, runID: run.id)
            }
        } catch {
            if !Task.isCancelled {
                failedRunLoads.insert(record.id)
            }
        }
    }

    /// Explicit "Обновить" tap.
    @discardableResult
    func reloadRun(for record: GitHubWorkflowRunRecord) async throws -> GitHubWorkflowRun? {
        guard let run = try await resolvedRun(for: record) else { return nil }
        failedRunLoads.remove(record.id)
        apply(run, for: record)
        if run.isTerminal {
            failedArtifactLoads.remove(record.id)
            let items = try await artifacts(repo: record.repo, runID: run.id)
            rememberArtifacts(items, forRecordID: record.id)
        }
        return run
    }

    private func loadArtifactsIfNeeded(for record: GitHubWorkflowRunRecord, runID: Int) async {
        guard artifactCacheByRecord[record.id] == nil else { return }
        guard !artifactRequests.contains(record.id),
              !failedArtifactLoads.contains(record.id) else { return }
        artifactRequests.insert(record.id)
        defer { artifactRequests.remove(record.id) }

        guard let client else { return }
        do {
            let items = try await client.artifacts(fullName: record.repo, runID: runID)
            rememberArtifacts(items, forRecordID: record.id)
        } catch {
            if !Task.isCancelled {
                failedArtifactLoads.insert(record.id)
            }
        }
    }

    func isRunActive(_ record: GitHubWorkflowRunRecord) -> Bool {
        if record.completedAt != nil { return false }
        if let run = runCache[record.id] { return !run.isTerminal }
        return Date().timeIntervalSince(record.createdAt) < 7_200
    }

    func apply(_ run: GitHubWorkflowRun, for record: GitHubWorkflowRunRecord) {
        let previous = runCache[record.id]
        if previous != run {
            runCache[record.id] = run
        }
        if run.isTerminal {
            markRunCompleted(record.id)
        }
        guard run.isTerminal, !notifiedRuns.contains(record.id) else { return }

        notifiedRuns.insert(record.id)
        UserDefaults.standard.set(Array(notifiedRuns), forKey: notifiedKey)

        guard previous.map({ !$0.isTerminal }) == true else { return }

        let succeeded = run.conclusion == "success"
        let details = [record.workflowFile, record.branch, run.statusText]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        BuildNotifications.shared.notify(
            title: succeeded ? "GitHub Actions: workflow готов" : "GitHub Actions: workflow завершён",
            body: details,
            identifier: "github-\(record.id)"
        )
    }

    func artifacts(for record: GitHubWorkflowRunRecord) async throws -> [GitHubArtifact] {
        guard let client else { throw GitHubError.notConfigured }
        guard let runID = record.runID else { return [] }
        let items = try await client.artifacts(fullName: record.repo, runID: runID)
        rememberArtifacts(items, forRecordID: record.id)
        return items
    }

    func cachedArtifacts(for record: GitHubWorkflowRunRecord) -> [GitHubArtifact]? {
        artifactCacheByRecord[record.id]
    }

    func rememberArtifacts(_ items: [GitHubArtifact], forRecordID id: String) {
        guard artifactCacheByRecord[id] != items else { return }
        artifactCacheByRecord[id] = items
        artifactsRevision &+= 1
    }

    func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshActiveRuns()
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    private func refreshActiveRuns() async {
        guard isConfigured else { return }
        let active = workflowRunsBySession.values
            .flatMap { $0 }
            .filter { !notifiedRuns.contains($0.id) && runCache[$0.id]?.isTerminal != true }
            .sorted { $0.createdAt > $1.createdAt }

        for record in active.prefix(4) {
            guard let run = try? await resolvedRun(for: record) else { continue }
            apply(run, for: record)
        }
    }

    func artifacts(repo: String, runID: Int) async throws -> [GitHubArtifact] {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.artifacts(fullName: repo, runID: runID)
    }

    func downloadArtifact(
        _ artifact: GitHubArtifact,
        repo: String,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Data {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.downloadArtifact(
            fullName: repo,
            artifactID: artifact.id,
            progress: progress
        )
    }

    func artifactImportURL(_ artifact: GitHubArtifact, repo: String) async throws -> URL {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.artifactImportURL(
            fullName: repo,
            artifactID: artifact.id
        )
    }

    private func markRunCompleted(_ id: String) {
        for (sessionID, records) in workflowRunsBySession {
            guard let index = records.firstIndex(where: { $0.id == id }) else { continue }
            guard records[index].completedAt == nil else { return }
            var updated = records
            updated[index].completedAt = Date()
            workflowRunsBySession[sessionID] = updated
            persistRuns()
            return
        }
    }

    private func persistRuns() {
        guard let data = try? JSONEncoder().encode(workflowRunsBySession) else { return }
        UserDefaults.standard.set(data, forKey: runsKey)
    }
}
