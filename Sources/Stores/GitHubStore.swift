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
    @Published private var credential: GitHubCredential?
    @Published private var reauthorizationRequired = false
    var credentialKind: String { credential?.kind ?? "pat" }
    var credentialExpired: Bool {
        reauthorizationRequired || (credential?.expired == true && credential?.canRefresh != true)
    }
    var credentialExpiry: Date? { credential?.expiresAt }
    var grantedScopes: [String] { credential?.scopes ?? [] }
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
    private var refreshTask: Task<GitHubCredential, Error>?
    private var authRevision = UUID()
    private var refreshRetryAfter = Date.distantPast

    private let tokenKey = "github.token"
    private let oauthKey = "github.oauth.credentials.session"
    private let labelKey = "github.token.label"
    private let loginKey = "github.login"
    private let mapKey = "github.project.repos"
    private let runsKey = "github.workflow.runs"
    private let notifiedKey = "github.notified.runs"

    private init() {
        notifiedRuns = Set(UserDefaults.standard.stringArray(forKey: notifiedKey) ?? [])
        if let raw = KeychainStore.read(oauthKey),
           let value = try? JSONDecoder().decode(GitHubCredential.self, from: Data(raw.utf8)),
           value.kind == "oauth", GitHubDeviceOAuth.validToken(value.token),
           value.accountID != nil, value.login != nil, value.clientID == GitHubDeviceOAuth.configuredClientID {
            credential = value
        } else if let old = KeychainStore.read(tokenKey), GitHubDeviceOAuth.validToken(old) {
            credential = GitHubCredential(token: old, kind: "pat", scopes: [], expiresAt: nil,
                                          login: UserDefaults.standard.string(forKey: loginKey), accountID: nil,
                                          clientID: nil, refreshToken: nil, refreshExpiresAt: nil)
        }
        tokenLabel = UserDefaults.standard.string(forKey: labelKey) ?? "GitHub token"
        login = credential?.login ?? UserDefaults.standard.string(forKey: loginKey)
        projectRepos = UserDefaults.standard.dictionary(forKey: mapKey) as? [String: String] ?? [:]
        if let data = UserDefaults.standard.data(forKey: runsKey),
           let decoded = try? JSONDecoder().decode([String: [GitHubWorkflowRunRecord]].self, from: data) {
            workflowRunsBySession = decoded
        }
    }

    var isConnected: Bool {
        credential != nil
    }

    var isConfigured: Bool {
        guard integrationEnabled, let credential, !credentialExpired else { return false }
        return GitHubDeviceOAuth.validToken(credential.token)
    }

    var permissionMessage: String {
        "Нет разрешения в «\(tokenLabel)»"
    }

    private func connectedClient() async throws -> GitHubClient {
        guard integrationEnabled, let value = credential, !reauthorizationRequired else { throw GitHubError.notConfigured }
        if !value.needsRefresh { return GitHubClient(token: value.token) }
        if !value.canRefresh {
            if value.expired { reauthorizationRequired = true; throw GitHubError.notConfigured }
            return GitHubClient(token: value.token)
        }
        if Date() < refreshRetryAfter {
            if !value.expired { return GitHubClient(token: value.token) }
            throw GitHubError.unreachable
        }
        let revision = authRevision
        let task: Task<GitHubCredential, Error>
        if let existing = refreshTask {
            task = existing
        } else {
            task = Task { @MainActor [weak self] in
                guard let self else { throw CancellationError() }
                defer { if self.authRevision == revision { self.refreshTask = nil } }
                guard let clientID = value.clientID, let refresh = value.refreshToken else { throw GitHubError.notConfigured }
                do {
                    let grant = try await GitHubDeviceOAuth(clientID: clientID).refresh(refresh)
                    guard self.authRevision == revision, !Task.isCancelled, self.credential == value else { throw CancellationError() }
                    let scopes = grant.scopeReported ? grant.scopes : value.scopes
                    guard Set(scopes) == Set(value.scopes) else {
                        self.reauthorizationRequired = true
                        throw GitHubError.notConfigured
                    }
                    let next = GitHubCredential(token: grant.accessToken, kind: "oauth", scopes: scopes,
                                                expiresAt: grant.expiresAt, login: value.login, accountID: value.accountID,
                                                clientID: clientID, refreshToken: grant.refreshToken, refreshExpiresAt: grant.refreshExpiresAt)
                    guard self.saveOAuth(next) else {
                        self.reauthorizationRequired = true
                        throw GitHubError.notConfigured
                    }
                    self.credential = next
                    self.refreshRetryAfter = .distantPast
                    return next
                } catch GitHubDeviceOAuth.Failure.refreshRejected {
                    if self.authRevision == revision { self.reauthorizationRequired = true }
                    throw GitHubError.notConfigured
                } catch {
                    if self.authRevision == revision {
                        self.refreshRetryAfter = Date().addingTimeInterval(60)
                    }
                    throw error
                }
            }
            refreshTask = task
        }
        do {
            let next = try await task.value
            guard revision == authRevision, integrationEnabled, credential == next, !reauthorizationRequired else { throw CancellationError() }
            return GitHubClient(token: next.token)
        } catch {
            guard revision == authRevision, integrationEnabled, credential == value, !reauthorizationRequired, !value.expired else { throw error }
            return GitHubClient(token: value.token)
        }
    }

    private func ensureCurrent(_ revision: UUID) throws {
        guard authRevision == revision, integrationEnabled, credential != nil, !Task.isCancelled else { throw CancellationError() }
    }

    private func saveOAuth(_ value: GitHubCredential) -> Bool {
        guard let data = try? JSONEncoder().encode(value), let encoded = String(data: data, encoding: .utf8) else { return false }
        return KeychainStore.save(encoded, for: oauthKey)
    }

    func connect(token rawToken: String, label: String) async -> Bool {
        await acceptCredential(rawToken, label: label, grant: nil, clientID: nil)
    }

    func acceptOAuth(_ grant: GitHubOAuthToken, clientID: String, isCurrent: @escaping @MainActor () -> Bool) async -> Bool {
        guard clientID == GitHubDeviceOAuth.configuredClientID, GitHubDeviceOAuth.hasRequiredScopes(grant.scopes) else {
            errorMessage = CatalogLanguage.text("GitHub не выдал необходимые права. Разрешите доступ к репозиториям, Actions и Projects.", "GitHub did not grant the required permissions. Allow repositories, Actions and Projects.", "GitHub не надав потрібні права. Дозвольте доступ до репозиторіїв, Actions і Projects.")
            return false
        }
        guard grant.expiresAt.map({ $0 > Date() }) == true,
              grant.refreshToken.map(GitHubDeviceOAuth.validToken) == true,
              grant.refreshExpiresAt.map({ $0 > Date() }) == true else {
            errorMessage = CatalogLanguage.text("GitHub не выдал обновляемый токен. Повторите вход.", "GitHub did not issue renewable credentials. Sign in again.", "GitHub не видав поновлюваний токен. Повторіть вхід.")
            return false
        }
        return await acceptCredential(grant.accessToken, label: "GitHub OAuth", grant: grant, clientID: clientID, isCurrent: isCurrent)
    }

    private func acceptCredential(_ raw: String, label: String, grant: GitHubOAuthToken?, clientID: String?, isCurrent: @escaping @MainActor () -> Bool = { true }) async -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isBusy, isCurrent(), GitHubDeviceOAuth.validToken(trimmed), grant?.expiresAt.map({ $0 > Date() }) ?? true else { return false }
        let revision = authRevision
        let resolvedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "GitHub token" : String(label.prefix(100))
        let candidate = GitHubClient(token: trimmed)
        isBusy = true
        errorMessage = nil
        defer { if authRevision == revision { isBusy = false } }
        do {
            let user = try await candidate.user()
            let loadedRepos = try await candidate.repos()
            if let refreshTask { _ = try? await refreshTask.value }
            guard isCurrent(), !Task.isCancelled, authRevision == revision else { return false }
            guard !user.login.isEmpty, user.id > 0 else { throw GitHubError.decoding }
            if let existing = credential {
                let matches = existing.accountID.map { $0 == user.id } ?? (existing.login ?? login).map { $0.caseInsensitiveCompare(user.login) == .orderedSame } ?? false
                guard matches else {
                    errorMessage = CatalogLanguage.text("Для смены аккаунта сначала отключите GitHub.", "Disconnect GitHub before switching accounts.", "Для зміни акаунта спочатку відключіть GitHub.")
                    return false
                }
            }
            let next = GitHubCredential(token: trimmed, kind: grant == nil ? "pat" : "oauth",
                                        scopes: grant?.scopes ?? [], expiresAt: grant?.expiresAt,
                                        login: user.login, accountID: user.id, clientID: clientID,
                                        refreshToken: grant?.refreshToken, refreshExpiresAt: grant?.refreshExpiresAt)
            guard !next.expired else { throw GitHubError.notConfigured }
            let saved = grant == nil ? KeychainStore.save(trimmed, for: tokenKey) : saveOAuth(next)
            guard saved else {
                errorMessage = CatalogLanguage.text("Не удалось сохранить вход в Keychain. Предыдущее подключение не изменено.", "Could not save sign-in to Keychain. Previous connection is unchanged.", "Не вдалося зберегти вхід у Keychain. Попереднє підключення не змінено.")
                return false
            }
            if grant == nil { KeychainStore.delete(oauthKey) } else { KeychainStore.delete(tokenKey) }
            if credential == nil {
                let sameRestoredAccount = login.map { $0.caseInsensitiveCompare(user.login) == .orderedSame } ?? false
                if !sameRestoredAccount { clearAccountMetadata() }
            }
            authRevision = UUID()
            refreshTask?.cancel(); refreshTask = nil
            refreshRetryAfter = .distantPast
            reauthorizationRequired = false
            isBusy = false
            credential = next
            integrationEnabled = true
            tokenLabel = resolvedLabel
            login = user.login
            repos = loadedRepos
            runRequests.removeAll()
            artifactRequests.removeAll()
            failedRunLoads.removeAll()
            failedArtifactLoads.removeAll()
            UserDefaults.standard.set(resolvedLabel, forKey: labelKey)
            UserDefaults.standard.set(user.login, forKey: loginKey)
            return true
        } catch {
            guard isCurrent(), !Task.isCancelled, authRevision == revision else { return false }
            errorMessage = CatalogLanguage.text("GitHub не подтвердил аккаунт и репозитории. Предыдущее подключение не изменено.", "GitHub did not verify the account and repositories. Previous connection is unchanged.", "GitHub не підтвердив акаунт і репозиторії. Попереднє підключення не змінено.")
            return false
        }
    }

    func disconnect() {
        authRevision = UUID()
        refreshTask?.cancel(); refreshTask = nil
        refreshRetryAfter = .distantPast
        reauthorizationRequired = false
        isBusy = false
        credential = nil
        login = nil
        KeychainStore.delete(tokenKey)
        KeychainStore.delete(oauthKey)
        clearAccountMetadata()
        UserDefaults.standard.removeObject(forKey: labelKey)
        UserDefaults.standard.removeObject(forKey: loginKey)
    }

    private func clearAccountMetadata() {
        repos = []
        projectRepos = [:]
        workflowRunsBySession = [:]
        runCache = [:]
        artifactCacheByRecord = [:]
        errorMessage = nil
        notifiedRuns = []
        runRequests.removeAll()
        artifactRequests.removeAll()
        failedRunLoads.removeAll()
        failedArtifactLoads.removeAll()
        UserDefaults.standard.removeObject(forKey: mapKey)
        UserDefaults.standard.removeObject(forKey: runsKey)
        UserDefaults.standard.removeObject(forKey: notifiedKey)
    }

    func refreshRepos() async {
        guard !isBusy, integrationEnabled, credential != nil else { return }
        let revision = authRevision
        isBusy = true
        errorMessage = nil
        defer { if authRevision == revision { isBusy = false } }
        do {
            let client = try await connectedClient()
            let rows = try await client.repos()
            guard authRevision == revision, !Task.isCancelled else { return }
            repos = rows
        } catch GitHubError.authenticationRequired {
            guard authRevision == revision, !Task.isCancelled else { return }
            reauthorizationRequired = true
            errorMessage = CatalogLanguage.text("GitHub отклонил авторизацию. Войдите снова.", "GitHub rejected authorization. Sign in again.", "GitHub відхилив авторизацію. Увійдіть знову.")
        } catch {
            guard authRevision == revision, !Task.isCancelled else { return }
            errorMessage = CatalogLanguage.text("Не удалось обновить репозитории. Проверьте доступ GitHub.", "Could not refresh repositories. Check GitHub access.", "Не вдалося оновити репозиторії. Перевірте доступ GitHub.")
        }
    }

    func dispatchWorkflow(repo: String, workflowID: Int, ref: String) async throws {
        let revision = authRevision
        let client = try await connectedClient()
        try ensureCurrent(revision)
        try await client.dispatchWorkflow(fullName: repo, workflowID: workflowID, ref: ref)
        try ensureCurrent(revision)
    }

    func repo(for project: Project?) -> String? {
        guard let project else { return nil }
        return projectRepos[project.scopedCanonical] ?? projectRepos[project.scopedID]
    }

    /// Verify the exact repository against the currently configured key, without mutating associations.
    func verifiedRepo(_ requested: String) async throws -> GitHubRepo {
        let revision = authRevision
        let client = try await connectedClient()
        guard let slug = OpenedMenuRequest.repoSlug(requested), slug == requested else {
            throw URLError(.badURL)
        }
        let result = try await client.repo(fullName: slug)
        try ensureCurrent(revision)
        guard result.fullName.caseInsensitiveCompare(requested) == .orderedSame else {
            throw URLError(.badServerResponse)
        }
        return result
    }

    func defaultBranch(for repo: String) async -> String {
        if let cached = repos.first(where: { $0.fullName == repo }) {
            return cached.defaultBranch
        }
        let revision = authRevision
        guard let client = try? await connectedClient(),
              let result = try? await client.repo(fullName: repo),
              (try? ensureCurrent(revision)) != nil else { return "main" }
        return result.defaultBranch
    }

    func fileContent(repo: String, path: String, branch: String) async throws -> String? {
        let revision = authRevision
        let client = try await connectedClient()
        let result = try await client.fileContent(fullName: repo, path: path, branch: branch)
        try ensureCurrent(revision)
        return result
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
            "tokenLabel": tokenLabel,
            "login": login ?? "",
            "accountID": credential?.accountID ?? 0,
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
        let sourceLogin = (payload["login"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sourceID = payload["accountID"] as? Int ?? 0
        if let existing = credential {
            if let currentID = existing.accountID, sourceID > 0 {
                guard currentID == sourceID else { return }
            } else {
                guard let currentLogin = existing.login ?? login, !sourceLogin.isEmpty,
                      currentLogin.caseInsensitiveCompare(sourceLogin) == .orderedSame else { return }
            }
        } else if sourceLogin.isEmpty { return }
        let label = (payload["tokenLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if credential == nil, !label.isEmpty {
            tokenLabel = label
            UserDefaults.standard.set(label, forKey: labelKey)
        }
        let restoredLogin = (payload["login"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if credential == nil, !restoredLogin.isEmpty {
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
        let revision = authRevision
        let client = try await connectedClient()
        let result = try await client.summary(fullName: fullName)
        try ensureCurrent(revision)
        return result
    }

    func tree(for fullName: String, branch: String) async throws -> [GitHubTreeEntry] {
        let revision = authRevision
        let client = try await connectedClient()
        let result = try await client.tree(fullName: fullName, branch: branch)
        try ensureCurrent(revision)
        return result
    }

    func commits(for fullName: String, branch: String) async throws -> [GitHubCommit] {
        let revision = authRevision
        let client = try await connectedClient()
        let result = try await client.commits(fullName: fullName, branch: branch)
        try ensureCurrent(revision)
        return result
    }

    func workflowRuns(for sessionID: String) -> [GitHubWorkflowRunRecord] {
        workflowRunsBySession[EngineRegistry.shared.activeProfile?.storageKey(sessionID) ?? sessionID] ?? []
    }

    func workflows(repo: String) async throws -> [GitHubWorkflow] {
        let revision = authRevision
        let client = try await connectedClient()
        let result = try await client.workflows(fullName: repo)
        try ensureCurrent(revision)
        return result
    }

    func runWorkflow(
        project: Project,
        sessionID: String,
        messageID: String? = nil,
        requestedFile: String?
    ) async throws -> GitHubWorkflowRunRecord {
        let revision = authRevision
        guard let repo = repo(for: project), !repo.isEmpty else {
            throw GitHubError.notConfigured
        }

        let branch = await defaultBranch(for: repo)
        try ensureCurrent(revision)
        let client = try await connectedClient()
        let workflows = try await client.workflows(fullName: repo)
        try ensureCurrent(revision)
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

        let dispatchClient = try await connectedClient()
        try ensureCurrent(revision)
        guard self.repo(for: project) == repo else { throw CancellationError() }
        let startedAt = Date()
        try await dispatchClient.dispatchWorkflow(fullName: repo, workflowID: workflow.id, ref: branch)
        try ensureCurrent(revision)

        var runID: Int?
        for attempt in 0..<6 {
            let delay: UInt64 = attempt == 0 ? 800_000_000 : 2_000_000_000
            try await Task.sleep(nanoseconds: delay)
            try ensureCurrent(revision)
            if let runs = try? await dispatchClient.workflowRuns(fullName: repo, workflowID: workflow.id),
               let run = runs.first(where: { ($0.date ?? .distantPast) >= startedAt.addingTimeInterval(-20) }) {
                runID = run.id
                break
            }
        }

        try ensureCurrent(revision)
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
        let revision = authRevision
        let client = try await connectedClient()

        if let runID = record.runID {
            let result = try await client.run(fullName: record.repo, runID: runID)
            try ensureCurrent(revision)
            return result
        }

        let runs = try await client.workflowRuns(fullName: record.repo, workflowID: record.workflowID)
        try ensureCurrent(revision)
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
        let revision = authRevision
        guard isConfigured else { return }
        if let run = runCache[record.id] {
            if run.isTerminal {
                await loadArtifactsIfNeeded(for: record, runID: run.id)
            }
            return
        }
        guard !runRequests.contains(record.id), !failedRunLoads.contains(record.id) else { return }
        runRequests.insert(record.id)
        defer { if authRevision == revision { runRequests.remove(record.id) } }

        do {
            guard let run = try await resolvedRun(for: record) else { return }
            try ensureCurrent(revision)
            failedRunLoads.remove(record.id)
            apply(run, for: record)
            if run.isTerminal {
                await loadArtifactsIfNeeded(for: record, runID: run.id)
            }
        } catch {
            if authRevision == revision, !Task.isCancelled {
                failedRunLoads.insert(record.id)
            }
        }
    }

    /// Explicit "Обновить" tap.
    @discardableResult
    func reloadRun(for record: GitHubWorkflowRunRecord) async throws -> GitHubWorkflowRun? {
        let revision = authRevision
        guard let run = try await resolvedRun(for: record) else { return nil }
        try ensureCurrent(revision)
        failedRunLoads.remove(record.id)
        apply(run, for: record)
        if run.isTerminal {
            failedArtifactLoads.remove(record.id)
            let items = try await artifacts(repo: record.repo, runID: run.id)
            try ensureCurrent(revision)
            rememberArtifacts(items, forRecordID: record.id)
        }
        return run
    }

    private func loadArtifactsIfNeeded(for record: GitHubWorkflowRunRecord, runID: Int) async {
        let revision = authRevision
        guard artifactCacheByRecord[record.id] == nil else { return }
        guard !artifactRequests.contains(record.id),
              !failedArtifactLoads.contains(record.id) else { return }
        artifactRequests.insert(record.id)
        defer { if authRevision == revision { artifactRequests.remove(record.id) } }

        guard let client = try? await connectedClient() else { return }
        do {
            let items = try await client.artifacts(fullName: record.repo, runID: runID)
            try ensureCurrent(revision)
            rememberArtifacts(items, forRecordID: record.id)
        } catch {
            if authRevision == revision, !Task.isCancelled {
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
        let revision = authRevision
        let client = try await connectedClient()
        guard let runID = record.runID else { return [] }
        let items = try await client.artifacts(fullName: record.repo, runID: runID)
        try ensureCurrent(revision)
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
        let revision = authRevision
        guard isConfigured else { return }
        let active = workflowRunsBySession.values
            .flatMap { $0 }
            .filter { !notifiedRuns.contains($0.id) && runCache[$0.id]?.isTerminal != true }
            .sorted { $0.createdAt > $1.createdAt }

        for record in active.prefix(4) {
            guard (try? ensureCurrent(revision)) != nil else { return }
            guard let run = try? await resolvedRun(for: record) else { continue }
            guard (try? ensureCurrent(revision)) != nil else { return }
            apply(run, for: record)
        }
    }

    func artifacts(repo: String, runID: Int) async throws -> [GitHubArtifact] {
        let revision = authRevision
        let client = try await connectedClient()
        let result = try await client.artifacts(fullName: repo, runID: runID)
        try ensureCurrent(revision)
        return result
    }

    func downloadArtifact(
        _ artifact: GitHubArtifact,
        repo: String,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Data {
        let revision = authRevision
        let client = try await connectedClient()
        let result = try await client.downloadArtifact(
            fullName: repo,
            artifactID: artifact.id,
            progress: progress
        )
        try ensureCurrent(revision)
        return result
    }

    func artifactImportURL(_ artifact: GitHubArtifact, repo: String) async throws -> URL {
        let revision = authRevision
        let client = try await connectedClient()
        let result = try await client.artifactImportURL(
            fullName: repo,
            artifactID: artifact.id
        )
        try ensureCurrent(revision)
        return result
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
