import Foundation

struct CodemagicBuildRecord: Codable, Identifiable, Hashable {
    let id: String
    let sessionID: String
    var messageID: String? = nil
    let appID: String
    let createdAt: Date
    var completedAt: Date?

    var url: URL? {
        CodemagicClient.buildURL(appID: appID, buildID: id)
    }
}

struct CodemagicProjectConnection: Codable, Identifiable, Hashable {
    var projectKey: String
    var repo: String
    var appID: String
    var appName: String
    var branch: String
    var workflows: [CodemagicWorkflow]
    var selectedWorkflowID: String
    var connectedAt: Date

    var id: String { projectKey }

    var isComplete: Bool {
        !appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !workflows.isEmpty
    }

    var selectedWorkflow: CodemagicWorkflow? {
        workflows.first { $0.id == selectedWorkflowID } ?? workflows.first
    }
}

enum CodemagicConnectMarker {
    static let token = "[[connect-codemagic]]"

    static func contains(in text: String) -> Bool {
        text.contains(token)
    }

    static func stripping(from text: String) -> String {
        var result = text.replacingOccurrences(of: token, with: "")
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class CodemagicStore: ObservableObject {
    static let shared = CodemagicStore()

    @Published var integrationEnabled = UserDefaults.standard.object(forKey: "integration.codemagic.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(integrationEnabled, forKey: "integration.codemagic.enabled") }
    }
    @Published private(set) var token: String?
    @Published private(set) var connections: [String: CodemagicProjectConnection] = [:]
    @Published private(set) var buildsBySession: [String: [CodemagicBuildRecord]] = [:]
    @Published private(set) var buildInfos: [String: CodemagicBuildInfo] = [:]
    @Published var isBusy = false
    @Published var errorMessage: String?

    private var notifiedBuilds: Set<String>
    private var monitorTask: Task<Void, Never>?

    private let tokenKey = "codemagic.token"
    private let connectionsKey = "codemagic.connections"
    private let buildsKey = "codemagic.builds"
    private let notifiedKey = "codemagic.notified.builds"

    private init() {
        notifiedBuilds = Set(UserDefaults.standard.stringArray(forKey: notifiedKey) ?? [])
        token = KeychainStore.read(tokenKey)

        if let data = UserDefaults.standard.data(forKey: connectionsKey),
           let decoded = try? JSONDecoder().decode([String: CodemagicProjectConnection].self, from: data) {
            connections = decoded
        }
        if let data = UserDefaults.standard.data(forKey: buildsKey),
           let decoded = try? JSONDecoder().decode([String: [CodemagicBuildRecord]].self, from: data) {
            buildsBySession = decoded
        }
    }

    var isConnected: Bool {
        guard let token else { return false }
        return !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isAvailable: Bool {
        integrationEnabled && isConnected && GitHubStore.shared.isConfigured
    }

    private var client: CodemagicClient? {
        guard integrationEnabled, let token else { return nil }
        return CodemagicClient(token: token)
    }

    func connection(for project: Project?) -> CodemagicProjectConnection? {
        guard let project else { return nil }
        return connections[project.scopedCanonical]
    }

    func isProjectConnected(_ project: Project?) -> Bool {
        connection(for: project)?.isComplete == true
    }

    func connect(token rawToken: String) async -> Bool {

        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Вставьте Codemagic API token."
            return false
        }

        let candidate = CodemagicClient(token: trimmed)
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            _ = try await candidate.apps()
            if trimmed != token {
                connections = [:]
                persistConnections()
            }
            token = trimmed
            integrationEnabled = true
            KeychainStore.save(trimmed, for: tokenKey)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func connectProject(_ project: Project) async throws -> CodemagicProjectConnection {
        guard isConnected, client != nil else { throw CodemagicError.notConfigured }
        guard GitHubStore.shared.isConfigured else { throw CodemagicError.githubRequired }
        guard let repo = GitHubStore.shared.repo(for: project) else {
            throw CodemagicError.repositoryRequired
        }

        let branch = await GitHubStore.shared.defaultBranch(for: repo)
        let workflows = try await githubWorkflows(repo: repo, branch: branch)
        guard !workflows.isEmpty else { throw CodemagicError.missingConfig }

        let app = try await resolveApp(repo: repo)
        let connection = CodemagicProjectConnection(
            projectKey: project.scopedCanonical,
            repo: repo,
            appID: app.id,
            appName: app.name,
            branch: branch,
            workflows: workflows,
            selectedWorkflowID: workflows.first?.id ?? "",
            connectedAt: Date()
        )
        connections[project.scopedCanonical] = connection
        persistConnections()
        return connection
    }

    func refreshProject(_ project: Project) async throws -> CodemagicProjectConnection {
        guard isConnected, client != nil else { throw CodemagicError.notConfigured }
        guard GitHubStore.shared.isConfigured else { throw CodemagicError.githubRequired }
        guard var connection = connection(for: project) else {
            throw CodemagicError.notConfigured
        }

        let branch = await GitHubStore.shared.defaultBranch(for: connection.repo)
        let workflows = try await githubWorkflows(repo: connection.repo, branch: branch)
        connection.branch = branch
        connection.workflows = workflows
        if !workflows.contains(where: { $0.id == connection.selectedWorkflowID }) {
            connection.selectedWorkflowID = workflows.first?.id ?? ""
        }
        connections[project.scopedCanonical] = connection
        persistConnections()
        return connection
    }

    func selectWorkflow(_ workflowID: String, for project: Project) {
        guard var connection = connection(for: project),
              connection.workflows.contains(where: { $0.id == workflowID }) else { return }
        connection.selectedWorkflowID = workflowID
        connections[project.scopedCanonical] = connection
        persistConnections()
    }

    func disconnect(project: Project) {
        connections.removeValue(forKey: project.scopedCanonical)
        persistConnections()
    }

    func builds(for sessionID: String) -> [CodemagicBuildRecord] {
        buildsBySession[EngineRegistry.shared.activeProfile?.storageKey(sessionID) ?? sessionID] ?? []
    }

    func disconnect() {
        token = nil
        connections = [:]
        buildsBySession = [:]
        buildInfos = [:]
        errorMessage = nil
        notifiedBuilds = []
        UserDefaults.standard.removeObject(forKey: notifiedKey)
        KeychainStore.delete(tokenKey)
        UserDefaults.standard.removeObject(forKey: connectionsKey)
        UserDefaults.standard.removeObject(forKey: buildsKey)
        UserDefaults.standard.removeObject(forKey: "codemagic.project.configs")
        UserDefaults.standard.removeObject(forKey: "codemagic.remembered.workflows")
        UserDefaults.standard.removeObject(forKey: "codemagic.apps.cache")
        UserDefaults.standard.removeObject(forKey: "codemagic.app.id")
        UserDefaults.standard.removeObject(forKey: "codemagic.app.name")
        UserDefaults.standard.removeObject(forKey: "codemagic.workflow.id")
        UserDefaults.standard.removeObject(forKey: "codemagic.branch")
    }

    func startBuild(
        project: Project?,
        sessionID: String? = nil,
        messageID: String? = nil,
        workflowID: String? = nil
    ) async throws -> CodemagicBuildLink {
        guard isAvailable, let client else {
            throw CodemagicError.notConfigured
        }
        guard let connection = connection(for: project) else {
            throw CodemagicError.notConfigured
        }

        let requested = workflowID ?? connection.selectedWorkflowID
        guard let workflow = connection.workflows.first(where: { $0.id == requested }) else {
            throw CodemagicError.missingConfig
        }

        let buildID = try await client.startBuild(
            appID: connection.appID,
            workflowID: workflow.id,
            branch: connection.branch
        )
        if let sessionID, !sessionID.isEmpty {
            recordBuild(
                sessionID: sessionID,
                appID: connection.appID,
                buildID: buildID,
                messageID: messageID,
                storageKey: project?.storageKey(sessionID) ?? sessionID
            )
        }
        return CodemagicBuildLink(
            id: buildID,
            url: CodemagicClient.buildURL(appID: connection.appID, buildID: buildID)
        )
    }

    func buildInfo(buildID: String) async throws -> CodemagicBuildInfo {
        guard let client else { throw CodemagicError.notConfigured }
        return try await client.build(id: buildID)
    }

    func cachedInfo(for buildID: String) -> CodemagicBuildInfo? {
        buildInfos[buildID]
    }

    private var infoRequests: Set<String> = []
    private var failedInfoLoads: Set<String> = []

    /// Fetches a build at most once, no matter how many times the card is
    /// recreated. `LazyVStack` builds and drops rows while the finger moves,
    /// and the card used to start its own polling task on every appearance:
    /// each recreation fired a request and republished the store, and every
    /// publish rebuilt the whole chat. One shared fetch per build keeps the
    /// list still while the reader scrolls over the cards.
    func ensureInfo(buildID: String) async {
        if buildInfos[buildID] != nil { return }
        guard !infoRequests.contains(buildID), !failedInfoLoads.contains(buildID) else { return }
        infoRequests.insert(buildID)
        defer { infoRequests.remove(buildID) }

        guard let client else { return }
        do {
            let info = try await client.build(id: buildID)
            failedInfoLoads.remove(buildID)
            apply(info, buildID: buildID)
        } catch {
            // A row scrolled out of view cancels its task; that is not a
            // failed load, and the next appearance must be allowed to retry.
            if !Task.isCancelled {
                failedInfoLoads.insert(buildID)
            }
        }
    }

    /// Explicit "Обновить" tap: always goes to the network, even if a previous
    /// attempt failed or a terminal result is already cached.
    @discardableResult
    func reloadInfo(buildID: String) async throws -> CodemagicBuildInfo {
        guard let client else { throw CodemagicError.notConfigured }
        let info = try await client.build(id: buildID)
        failedInfoLoads.remove(buildID)
        apply(info, buildID: buildID)
        return info
    }

    func isBuildActive(_ buildID: String) -> Bool {
        buildInfos[buildID]?.isTerminal != true
    }

    func isBuildActive(_ record: CodemagicBuildRecord) -> Bool {
        if record.completedAt != nil { return false }
        if let info = buildInfos[record.id] { return !info.isTerminal }
        return Date().timeIntervalSince(record.createdAt) < 7_200
    }

    func apply(_ info: CodemagicBuildInfo, buildID: String) {
        let previous = buildInfos[buildID]
        if previous != info {
            buildInfos[buildID] = info
        }
        if info.isTerminal {
            markBuildCompleted(buildID)
        }
        guard info.isTerminal, !notifiedBuilds.contains(buildID) else { return }

        notifiedBuilds.insert(buildID)
        UserDefaults.standard.set(Array(notifiedBuilds), forKey: notifiedKey)

        guard previous.map({ !$0.isTerminal }) == true else { return }

        let record = buildsBySession.values
            .flatMap { $0 }
            .first { $0.id == buildID }
        let connection = record.flatMap { value in
            connections.values.first { $0.appID == value.appID }
        }

        var parts = [info.statusText]
        if let connection {
            if !connection.selectedWorkflowID.isEmpty {
                parts.append(connection.selectedWorkflowID)
            }
            if !connection.branch.isEmpty {
                parts.append(connection.branch)
            }
        }

        let succeeded = info.status == "finished"
        BuildNotifications.shared.notify(
            title: succeeded ? "Codemagic: сборка готова" : "Codemagic: сборка завершилась",
            body: parts.joined(separator: " · "),
            identifier: "codemagic-\(buildID)"
        )
    }

    func downloadArtifact(
        _ artifact: CodemagicArtifact,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Data {
        guard let client else { throw CodemagicError.notConfigured }
        return try await client.downloadArtifact(artifact, progress: progress)
    }

    func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshActiveBuilds()
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    private func refreshActiveBuilds() async {
        guard let client, isConnected else { return }
        let active = buildsBySession.values
            .flatMap { $0 }
            .filter { !notifiedBuilds.contains($0.id) && buildInfos[$0.id]?.isTerminal != true }
            .sorted { $0.createdAt > $1.createdAt }

        for record in active.prefix(4) {
            guard let info = try? await client.build(id: record.id) else { continue }
            apply(info, buildID: record.id)
        }
    }

    func backupJSON() -> [String: Any] {
        [
            "token": token ?? "",
            "connections": connections.values.map { connection in
                [
                    "projectKey": connection.projectKey,
                    "repo": connection.repo,
                    "appID": connection.appID,
                    "appName": connection.appName,
                    "branch": connection.branch,
                    "selectedWorkflowID": connection.selectedWorkflowID,
                    "connectedAt": ISO8601DateFormatter().string(from: connection.connectedAt),
                    "workflows": connection.workflows.map { workflow in
                        [
                            "id": workflow.id,
                            "source": workflow.source ?? "",
                            "name": workflow.name ?? ""
                        ]
                    }
                ]
            },
            "builds": buildsBySession.mapValues { records in
                records.map { record in
                    [
                        "id": record.id,
                        "sessionID": record.sessionID,
                        "messageID": record.messageID ?? "",
                        "appID": record.appID,
                        "createdAt": ISO8601DateFormatter().string(from: record.createdAt),
                        "completedAt": record.completedAt.map { ISO8601DateFormatter().string(from: $0) } ?? ""
                    ]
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

        if let rawConnections = payload["connections"] as? [[String: Any]] {
            let formatter = ISO8601DateFormatter()
            var restored: [String: CodemagicProjectConnection] = [:]
            for item in rawConnections {
                guard let projectKey = item["projectKey"] as? String,
                      let repo = item["repo"] as? String else { continue }
                let workflows = (item["workflows"] as? [[String: Any]] ?? []).compactMap { raw -> CodemagicWorkflow? in
                    guard let id = raw["id"] as? String, !id.isEmpty else { return nil }
                    let source = (raw["source"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    let name = (raw["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    return CodemagicWorkflow(id: id, source: source, name: name)
                }
                let createdAt = (item["connectedAt"] as? String).flatMap { formatter.date(from: $0) } ?? Date()
                restored[projectKey] = CodemagicProjectConnection(
                    projectKey: projectKey,
                    repo: repo,
                    appID: item["appID"] as? String ?? "",
                    appName: item["appName"] as? String ?? "",
                    branch: item["branch"] as? String ?? "main",
                    workflows: workflows,
                    selectedWorkflowID: item["selectedWorkflowID"] as? String ?? "",
                    connectedAt: createdAt
                )
            }
            connections = restored
            persistConnections()
        }

        if let rawBuilds = payload["builds"] as? [String: [[String: Any]]] {
            var restored: [String: [CodemagicBuildRecord]] = [:]
            let formatter = ISO8601DateFormatter()
            for (sessionID, records) in rawBuilds {
                restored[sessionID] = records.compactMap { item in
                    guard let id = item["id"] as? String,
                          let appID = item["appID"] as? String else { return nil }
                    let createdAt = (item["createdAt"] as? String).flatMap { formatter.date(from: $0) } ?? Date()
                    let completedAt = (item["completedAt"] as? String).flatMap { formatter.date(from: $0) }
                    return CodemagicBuildRecord(
                        id: id,
                        sessionID: item["sessionID"] as? String ?? sessionID,
                        messageID: (item["messageID"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                        appID: appID,
                        createdAt: createdAt,
                        completedAt: completedAt
                    )
                }
            }
            buildsBySession = restored
            persistBuilds()
        }
    }

    func githubWorkflows(repo: String, branch: String) async throws -> [CodemagicWorkflow] {
        let candidates = ["codemagic.yaml", "codemagic.yml", ".codemagic.yaml", ".codemagic.yml"]
        for path in candidates {
            if let text = try await GitHubStore.shared.fileContent(repo: repo, path: path, branch: branch) {
                let workflows = CodemagicYAML.workflows(from: text)
                if !workflows.isEmpty { return workflows }
            }
        }
        return []
    }

    private func resolveApp(repo: String) async throws -> CodemagicApp {
        guard let client else { throw CodemagicError.notConfigured }
        let wanted = Self.normalizedRepository(repo)
        let apps = try await client.apps()

        for app in apps where app.repositoryURL != nil {
            if Self.normalizedRepository(app.repositoryURL ?? "") == wanted {
                return app
            }
        }

        for app in apps where app.repositoryURL == nil {
            guard let details = try? await client.app(id: app.id) else { continue }
            if Self.normalizedRepository(details.repositoryURL ?? "") == wanted {
                return details
            }
        }

        do {
            return try await client.createApp(repositoryURL: "https://github.com/\(repo).git")
        } catch let error as CodemagicError {
            if case .unauthorized = error { throw error }
            throw CodemagicError.appNotFound(repo)
        } catch {
            throw CodemagicError.appNotFound(repo)
        }
    }

    static func normalizedRepository(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if let range = value.range(of: "github.com:") {
            value = String(value[range.upperBound...])
        } else if let url = URL(string: value),
                  let host = url.host?.lowercased(),
                  host == "github.com" || host == "www.github.com" {
            value = url.path
        }

        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if value.hasSuffix(".git") {
            value.removeLast(4)
        }
        return value.isEmpty ? nil : value.lowercased()
    }

    private func recordBuild(
        sessionID: String,
        appID: String,
        buildID: String,
        messageID: String? = nil,
        storageKey: String
    ) {
        let record = CodemagicBuildRecord(
            id: buildID,
            sessionID: sessionID,
            messageID: messageID,
            appID: appID,
            createdAt: Date()
        )
        buildsBySession[storageKey, default: []].append(record)
        persistBuilds()
    }

    private func markBuildCompleted(_ buildID: String) {
        for (sessionID, records) in buildsBySession {
            guard let index = records.firstIndex(where: { $0.id == buildID }) else { continue }
            guard records[index].completedAt == nil else { return }
            var updated = records
            updated[index].completedAt = Date()
            buildsBySession[sessionID] = updated
            persistBuilds()
            return
        }
    }

    private func persistConnections() {
        guard let data = try? JSONEncoder().encode(connections) else { return }
        UserDefaults.standard.set(data, forKey: connectionsKey)
    }

    private func persistBuilds() {
        guard let data = try? JSONEncoder().encode(buildsBySession) else { return }
        UserDefaults.standard.set(data, forKey: buildsKey)
    }
}

enum CodemagicYAML {
    static func workflows(from text: String) -> [CodemagicWorkflow] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        guard let start = lines.firstIndex(where: { line in
            guard indent(of: line) == 0 else { return false }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "workflows:" { return true }
            return trimmed.hasPrefix("workflows: #")
                || trimmed.hasPrefix("workflows:\t#")
        }) else {
            return []
        }

        var result: [CodemagicWorkflow] = []
        var childIndent: Int?
        var currentID: String?
        var currentName: String?

        func flush() {
            if let currentID {
                result.append(CodemagicWorkflow(id: currentID, source: "file", name: currentName))
            }
            currentID = nil
            currentName = nil
        }

        for line in lines.dropFirst(start + 1) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let lineIndent = indent(of: line)
            if lineIndent == 0 { break }
            if childIndent == nil { childIndent = lineIndent }
            guard let childIndent else { continue }

            if lineIndent == childIndent {
                guard let pair = keyValue(trimmed) else { continue }
                flush()
                currentID = pair.key
            } else if lineIndent > childIndent,
                      let pair = keyValue(trimmed),
                      pair.key == "name",
                      currentName == nil {
                currentName = scalar(pair.value)
            }
        }

        flush()
        return result
    }

    private static func indent(of line: String) -> Int {
        var count = 0
        for character in line {
            if character == " " {
                count += 1
            } else if character == "\t" {
                count += 4
            } else {
                break
            }
        }
        return count
    }

    private static func keyValue(_ line: String) -> (key: String, value: String)? {
        guard let separator = line.firstIndex(of: ":") else { return nil }
        let key = scalar(String(line[..<separator]))
        guard !key.isEmpty, !key.hasPrefix("-") else { return nil }
        let value = String(line[line.index(after: separator)...])
            .trimmingCharacters(in: .whitespaces)
        return (key, value)
    }

    private static func scalar(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if let range = value.range(of: " #") {
            value = String(value[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if value.count >= 2,
           (value.hasPrefix("\"") && value.hasSuffix("\""))
            || (value.hasPrefix("'") && value.hasSuffix("'")) {
            value = String(value.dropFirst().dropLast())
        }
        return value
    }
}
