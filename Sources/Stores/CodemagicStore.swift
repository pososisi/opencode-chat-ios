import Foundation

struct CodemagicBuildRecord: Codable, Identifiable, Hashable {
    let id: String
    let sessionID: String
    let appID: String
    let createdAt: Date

    var url: URL? {
        CodemagicClient.buildURL(appID: appID, buildID: id)
    }
}

struct CodemagicProjectConfig: Codable, Identifiable, Hashable {
    var projectKey: String
    var appID: String
    var appName: String
    var workflowID: String
    var branch: String

    var id: String { projectKey }

    var isComplete: Bool {
        !appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !workflowID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

@MainActor
final class CodemagicStore: ObservableObject {
    static let shared = CodemagicStore()

    @Published private(set) var token: String?
    @Published private(set) var apps: [CodemagicApp] = []
    @Published private(set) var configs: [String: CodemagicProjectConfig] = [:]
    @Published private(set) var rememberedWorkflows: [String: String] = [:]
    @Published private(set) var buildsBySession: [String: [CodemagicBuildRecord]] = [:]
    @Published private(set) var workflowsByApp: [String: [CodemagicWorkflow]] = [:]
    @Published var isBusy = false
    @Published var errorMessage: String?

    private let tokenKey = "codemagic.token"
    private let configsKey = "codemagic.project.configs"
    private let rememberedKey = "codemagic.remembered.workflows"
    private let appsKey = "codemagic.apps.cache"
    private let buildsKey = "codemagic.builds"

    // Legacy single-app settings kept as a fallback for existing installs.
    private let legacyAppIDKey = "codemagic.app.id"
    private let legacyAppNameKey = "codemagic.app.name"
    private let legacyWorkflowKey = "codemagic.workflow.id"
    private let legacyBranchKey = "codemagic.branch"

    private init() {
        token = KeychainStore.read(tokenKey)

        if let data = UserDefaults.standard.data(forKey: configsKey),
           let decoded = try? JSONDecoder().decode([String: CodemagicProjectConfig].self, from: data) {
            configs = decoded
        }
        if let data = UserDefaults.standard.data(forKey: rememberedKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            rememberedWorkflows = decoded
        }
        if let data = UserDefaults.standard.data(forKey: appsKey),
           let decoded = try? JSONDecoder().decode([CodemagicApp].self, from: data) {
            apps = decoded
        } else if let cached = UserDefaults.standard.array(forKey: appsKey) as? [[String: String]] {
            apps = cached.compactMap { item in
                guard let id = item["id"], let name = item["name"] else { return nil }
                return CodemagicApp(id: id, name: name)
            }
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

    var legacyConfig: CodemagicProjectConfig? {
        let appID = UserDefaults.standard.string(forKey: legacyAppIDKey) ?? ""
        let workflow = UserDefaults.standard.string(forKey: legacyWorkflowKey) ?? ""
        guard !appID.isEmpty, !workflow.isEmpty else { return nil }
        return CodemagicProjectConfig(
            projectKey: "legacy",
            appID: appID,
            appName: UserDefaults.standard.string(forKey: legacyAppNameKey) ?? appID,
            workflowID: workflow,
            branch: UserDefaults.standard.string(forKey: legacyBranchKey) ?? "main"
        )
    }

    var hasAnyConfiguration: Bool {
        !configs.isEmpty || legacyConfig != nil
    }

    private var client: CodemagicClient? {
        guard let token else { return nil }
        return CodemagicClient(token: token)
    }

    func projectKey(for project: Project?) -> String? {
        guard let project else { return nil }
        return project.canonical
    }

    func config(for project: Project?) -> CodemagicProjectConfig? {
        guard let key = projectKey(for: project) else { return legacyConfig }
        return configs[key] ?? legacyConfig
    }

    func isConfigured(for project: Project?) -> Bool {
        isConnected && (config(for: project)?.isComplete ?? false)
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
            let loadedApps = try await candidate.apps()
            token = trimmed
            apps = loadedApps
            KeychainStore.save(trimmed, for: tokenKey)
            persistApps()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func refreshApps() async {
        guard let client else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            apps = try await client.apps()
            persistApps()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func workflows(appID: String) async -> [CodemagicWorkflow] {
        guard !appID.isEmpty, let client else { return [] }
        if let cached = workflowsByApp[appID] {
            return cached
        }
        do {
            let loaded = try await client.workflows(appID: appID)
            workflowsByApp[appID] = loaded
            return loaded
        } catch {
            errorMessage = error.localizedDescription
            return []
        }
    }

    func bind(project: Project?, app: CodemagicApp?) {
        guard let project else { return }
        let key = project.canonical
        guard let app else {
            configs.removeValue(forKey: key)
            persistConfigs()
            return
        }

        let previous = configs[key]
        let sameApp = previous?.appID == app.id
        let workflow = (sameApp && previous?.workflowID.isEmpty == false)
            ? previous?.workflowID
            : rememberedWorkflows[key]
        configs[key] = CodemagicProjectConfig(
            projectKey: key,
            appID: app.id,
            appName: app.name,
            workflowID: workflow ?? "",
            branch: previous?.branch.isEmpty == false ? previous!.branch : "main"
        )
        persistConfigs()
    }

    func setWorkflow(_ workflowID: String, for project: Project) {
        let key = project.canonical
        let trimmed = workflowID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        rememberWorkflow(trimmed, for: project)
        var config = configs[key] ?? CodemagicProjectConfig(
            projectKey: key,
            appID: "",
            appName: "",
            workflowID: "",
            branch: "main"
        )
        config.workflowID = trimmed
        configs[key] = config
        persistConfigs()
    }

    func setBranch(_ branch: String, for project: Project) {
        let key = project.canonical
        let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var config = configs[key] ?? CodemagicProjectConfig(
            projectKey: key,
            appID: "",
            appName: "",
            workflowID: rememberedWorkflows[key] ?? "",
            branch: "main"
        )
        config.branch = trimmed
        configs[key] = config
        persistConfigs()
    }

    func rememberWorkflow(_ workflowID: String, for project: Project?) {
        let trimmed = workflowID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let key = projectKey(for: project) else { return }
        rememberedWorkflows[key] = trimmed
        persistRemembered()
    }

    func remove(project: Project) {
        configs.removeValue(forKey: project.canonical)
        rememberedWorkflows.removeValue(forKey: project.canonical)
        persistConfigs()
        persistRemembered()
    }

    func builds(for sessionID: String) -> [CodemagicBuildRecord] {
        buildsBySession[sessionID] ?? []
    }

    func disconnect() {
        token = nil
        apps = []
        configs = [:]
        rememberedWorkflows = [:]
        buildsBySession = [:]
        workflowsByApp = [:]
        errorMessage = nil
        KeychainStore.delete(tokenKey)
        UserDefaults.standard.removeObject(forKey: configsKey)
        UserDefaults.standard.removeObject(forKey: rememberedKey)
        UserDefaults.standard.removeObject(forKey: appsKey)
        UserDefaults.standard.removeObject(forKey: buildsKey)
        UserDefaults.standard.removeObject(forKey: legacyAppIDKey)
        UserDefaults.standard.removeObject(forKey: legacyAppNameKey)
        UserDefaults.standard.removeObject(forKey: legacyWorkflowKey)
        UserDefaults.standard.removeObject(forKey: legacyBranchKey)
    }

    func startBuild(project: Project?, sessionID: String? = nil) async throws -> CodemagicBuildLink {
        guard isConnected, let client else {
            throw CodemagicError.notConfigured
        }
        guard let config = config(for: project), config.isComplete else {
            throw CodemagicError.notConfigured
        }

        let buildID = try await client.startBuild(
            appID: config.appID,
            workflowID: config.workflowID,
            branch: config.branch
        )
        if let sessionID, !sessionID.isEmpty {
            recordBuild(sessionID: sessionID, appID: config.appID, buildID: buildID)
        }
        return CodemagicBuildLink(
            id: buildID,
            url: CodemagicClient.buildURL(appID: config.appID, buildID: buildID)
        )
    }

    func backupJSON() -> [String: Any] {
        var payload: [String: Any] = [
            "token": token ?? "",
            "apps": apps.map { ["id": $0.id, "name": $0.name] },
            "configs": configs.values.map { config in
                [
                    "projectKey": config.projectKey,
                    "appID": config.appID,
                    "appName": config.appName,
                    "workflowID": config.workflowID,
                    "branch": config.branch
                ]
            },
            "rememberedWorkflows": rememberedWorkflows,
            "builds": buildsBySession.mapValues { records in
                records.map { record in
                    [
                        "id": record.id,
                        "sessionID": record.sessionID,
                        "appID": record.appID,
                        "createdAt": ISO8601DateFormatter().string(from: record.createdAt)
                    ]
                }
            }
        ]
        if let legacy = legacyConfig {
            payload["legacy"] = [
                "appID": legacy.appID,
                "appName": legacy.appName,
                "workflowID": legacy.workflowID,
                "branch": legacy.branch
            ]
        }
        return payload
    }

    func restore(from payload: [String: Any]) {
        let restoredToken = (payload["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !restoredToken.isEmpty {
            token = restoredToken
            KeychainStore.save(restoredToken, for: tokenKey)
        }

        if let rawApps = payload["apps"] as? [[String: Any]] {
            apps = rawApps.compactMap { item in
                guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
                return CodemagicApp(id: id, name: name)
            }
            persistApps()
        }

        if let rawConfigs = payload["configs"] as? [[String: Any]] {
            var restored: [String: CodemagicProjectConfig] = [:]
            for item in rawConfigs {
                guard let projectKey = item["projectKey"] as? String else { continue }
                restored[projectKey] = CodemagicProjectConfig(
                    projectKey: projectKey,
                    appID: item["appID"] as? String ?? "",
                    appName: item["appName"] as? String ?? "",
                    workflowID: item["workflowID"] as? String ?? "",
                    branch: item["branch"] as? String ?? "main"
                )
            }
            configs = restored
            persistConfigs()
        }

        if let remembered = payload["rememberedWorkflows"] as? [String: String] {
            rememberedWorkflows = remembered
            persistRemembered()
        }

        if let rawBuilds = payload["builds"] as? [String: [[String: Any]]] {
            var restored: [String: [CodemagicBuildRecord]] = [:]
            let formatter = ISO8601DateFormatter()
            for (sessionID, records) in rawBuilds {
                restored[sessionID] = records.compactMap { item in
                    guard let id = item["id"] as? String,
                          let appID = item["appID"] as? String else { return nil }
                    let createdAt = (item["createdAt"] as? String).flatMap { formatter.date(from: $0) } ?? Date()
                    return CodemagicBuildRecord(
                        id: id,
                        sessionID: item["sessionID"] as? String ?? sessionID,
                        appID: appID,
                        createdAt: createdAt
                    )
                }
            }
            buildsBySession = restored
            persistBuilds()
        }

        if let legacy = payload["legacy"] as? [String: Any] {
            UserDefaults.standard.set(legacy["appID"] as? String ?? "", forKey: legacyAppIDKey)
            UserDefaults.standard.set(legacy["appName"] as? String ?? "", forKey: legacyAppNameKey)
            UserDefaults.standard.set(legacy["workflowID"] as? String ?? "", forKey: legacyWorkflowKey)
            UserDefaults.standard.set(legacy["branch"] as? String ?? "main", forKey: legacyBranchKey)
        }
    }

    private func recordBuild(sessionID: String, appID: String, buildID: String) {
        let record = CodemagicBuildRecord(
            id: buildID,
            sessionID: sessionID,
            appID: appID,
            createdAt: Date()
        )
        buildsBySession[sessionID, default: []].append(record)
        persistBuilds()
    }

    private func persistConfigs() {
        guard let data = try? JSONEncoder().encode(configs) else { return }
        UserDefaults.standard.set(data, forKey: configsKey)
    }

    private func persistRemembered() {
        guard let data = try? JSONEncoder().encode(rememberedWorkflows) else { return }
        UserDefaults.standard.set(data, forKey: rememberedKey)
    }

    private func persistApps() {
        guard let data = try? JSONEncoder().encode(apps) else { return }
        UserDefaults.standard.set(data, forKey: appsKey)
    }

    private func persistBuilds() {
        guard let data = try? JSONEncoder().encode(buildsBySession) else { return }
        UserDefaults.standard.set(data, forKey: buildsKey)
    }
}
