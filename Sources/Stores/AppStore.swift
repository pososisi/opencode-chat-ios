import Combine
import Foundation

@MainActor
final class AppStore: ObservableObject {
    @Published private(set) var connection: OpenCodeConnection? {
        didSet { persistConnection() }
    }

    @Published var serverInfo: ServerInfo?
    @Published var projects: [Project] = []
    @Published var models: [ModelInfo] = []
    @Published var providers: [ProviderInfo] = []
    @Published var defaultModel: ModelInfo?
    @Published var sessionsByProject: [String: [SessionInfo]] = [:]
    @Published var messagesBySession: [String: [OpenCodeMessage]] = [:]
    @Published var pendingPermissions: [String: [PermissionRequest]] = [:]
    @Published var busySessions: Set<String> = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let serverURLKey = "opencode.server.url"
    private let tokenKey = "opencode.server.token"

    init() {
        if let url = UserDefaults.standard.string(forKey: serverURLKey),
           let token = KeychainStore.read(tokenKey) {
            connection = OpenCodeConnection(baseURL: url, password: token)
        }
    }

    private var client: OpenCodeClient? {
        guard let connection, let url = URL(string: connection.baseURL) else { return nil }
        return OpenCodeClient(baseURL: url, password: connection.password)
    }

    private func persistConnection() {
        if let connection {
            UserDefaults.standard.set(connection.baseURL, forKey: serverURLKey)
            KeychainStore.save(connection.password, for: tokenKey)
        } else {
            UserDefaults.standard.removeObject(forKey: serverURLKey)
            KeychainStore.delete(tokenKey)
        }
    }

    func connect(usingLink link: String) async -> Bool {
        errorMessage = nil

        guard let parsed = OpenCodeClient.parsePairingLink(link) else {
            errorMessage = OpenCodeError.invalidLink.localizedDescription
            return false
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let connection = try await OpenCodeClient.redeem(parsed)
            self.connection = connection
            await refreshAll()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func disconnect() {
        connection = nil
        serverInfo = nil
        projects = []
        models = []
        providers = []
        defaultModel = nil
        sessionsByProject = [:]
        messagesBySession = [:]
        pendingPermissions = [:]
        busySessions = []
        errorMessage = nil
    }

    func refreshAll() async {
        guard let client else { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            serverInfo = try await client.fetchInfo()
            projects = try await client.fetchProjects()
            providers = try await client.fetchProviders()
            models = try await client.fetchModels()
            defaultModel = try? await client.fetchDefaultModel()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshProjects() async {
        guard let client else { return }
        do {
            projects = try await client.fetchProjects()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadSessions(projectID: String) async {
        guard let client else { return }

        do {
            let sessions = try await client.fetchSessions(projectID: projectID)
            sessionsByProject[projectID] = sessions
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createSession(in project: Project?) async -> SessionInfo? {
        guard let client else { return nil }
        errorMessage = nil

        do {
            let model = try? await client.fetchDefaultModel(directory: project?.canonical)
            let session = try await client.createSession(
                directory: project?.canonical,
                title: "Новый чат",
                model: model.map(modelRef)
            )

            if let project {
                var sessions = sessionsByProject[project.id] ?? []
                sessions.insert(session, at: 0)
                sessionsByProject[project.id] = sessions
            } else {
                await refreshAll()
            }

            return session
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func loadMessages(sessionID: String) async {
        guard let client else { return }

        do {
            let messages = try await client.fetchMessages(sessionID: sessionID)
            messagesBySession[sessionID] = messages
        } catch {
            if messagesBySession[sessionID] == nil {
                messagesBySession[sessionID] = []
            }
            errorMessage = error.localizedDescription
        }

        await refreshPermissions(sessionID: sessionID)
    }

    func sendPrompt(_ text: String, in sessionID: String) async {
        guard let client else { return }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard await ensureModel(for: sessionID) else { return }

        errorMessage = nil
        busySessions.insert(sessionID)
        defer { busySessions.remove(sessionID) }

        do {
            try await client.sendPrompt(sessionID: sessionID, text: trimmed)
            await loadMessages(sessionID: sessionID)
            let baseline = messagesBySession[sessionID]?.count ?? 0
            await waitForReply(sessionID: sessionID, baseline: baseline)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func interrupt(sessionID: String) async {
        guard let client else { return }

        do {
            try await client.interruptSession(sessionID: sessionID)
            busySessions.remove(sessionID)
            pendingPermissions[sessionID] = []
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func replyPermission(sessionID: String, requestID: String, decision: String) async {
        guard let client else { return }

        do {
            try await client.replyPermission(sessionID: sessionID, requestID: requestID, decision: decision)
            pendingPermissions[sessionID]?.removeAll { $0.id == requestID }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshPermissions(sessionID: String) async {
        guard let client else { return }
        do {
            let requests = try await client.fetchPermissions(sessionID: sessionID)
            pendingPermissions[sessionID] = requests
        } catch {
            pendingPermissions[sessionID] = pendingPermissions[sessionID] ?? []
        }
    }

    func modelsForSession(_ session: SessionInfo) async -> [ModelInfo] {
        guard let client else { return [] }
        do {
            return try await client.fetchModels(directory: session.location?.directory)
        } catch {
            errorMessage = error.localizedDescription
            return []
        }
    }

    func switchModel(sessionID: String, to model: ModelInfo) async -> Bool {
        guard let client else { return false }
        errorMessage = nil

        do {
            try await client.switchModel(sessionID: sessionID, model: modelRef(model))
            if let projectID = projectID(containing: sessionID) {
                await loadSessions(projectID: projectID)
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func renameSession(_ session: SessionInfo, title: String) async {
        guard let client else { return }

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        do {
            try await client.renameSession(sessionID: session.id, title: trimmed)
            if let projectID = projectID(containing: session.id) {
                await loadSessions(projectID: projectID)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteSession(_ session: SessionInfo) async -> Bool {
        guard let client else { return false }
        errorMessage = nil

        do {
            try await client.deleteSession(sessionID: session.id)
            removeSessionLocally(sessionID: session.id)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func renameProject(_ project: Project, name: String) async {
        guard let client else { return }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        do {
            try await client.renameProject(projectID: project.id, name: trimmed)
            await refreshProjects()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadIntegrations() async -> [IntegrationInfo] {
        guard let client else { return [] }

        do {
            let integrations = try await client.fetchIntegrations()
            return integrations.filter { $0.supportsKey }
        } catch {
            errorMessage = error.localizedDescription
            return []
        }
    }

    func addProvider(integrationID: String, key: String) async -> Bool {
        guard let client else { return false }
        errorMessage = nil

        do {
            try await client.connectKey(integrationID: integrationID, key: key)
            providers = try await client.fetchProviders()
            models = try await client.fetchModels()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func makeMemoryBackup() async throws -> String {
        guard let client else { throw MemoryError.notConnected }

        let sessions = try await client.fetchAllSessions()
        var transfers: [[String: Any]] = []

        for session in sessions {
            if let transfer = try? await client.exportSession(sessionID: session.id) {
                transfers.append(transfer)
            }
        }

        if !sessions.isEmpty && transfers.isEmpty {
            throw MemoryError.emptyExport
        }

        let envelope: [String: Any] = [
            "app": "OpenCodeChat",
            "version": 1,
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "serverVersion": serverInfo?.version ?? "",
            "sessions": transfers
        ]

        let data = try JSONSerialization.data(withJSONObject: envelope, options: [.prettyPrinted, .sortedKeys])
        guard let text = String(data: data, encoding: .utf8) else {
            throw MemoryError.invalidFile
        }
        return text
    }

    func restoreMemory(from text: String) async throws -> MemoryImportResult {
        guard let client else { throw MemoryError.notConnected }

        guard let data = text.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["app"] as? String == "OpenCodeChat",
              let sessions = root["sessions"] as? [[String: Any]]
        else {
            throw MemoryError.invalidFile
        }

        var imported = 0
        var skipped = 0

        for transfer in sessions {
            var payload = transfer
            guard let info = payload["info"] as? [String: Any] else {
                skipped += 1
                continue
            }
            if payload["location"] == nil, let location = info["location"] {
                payload["location"] = location
            }

            do {
                try await client.importSession(payload)
                imported += 1
            } catch {
                skipped += 1
            }
        }

        await refreshAll()
        return MemoryImportResult(imported: imported, skipped: skipped, total: sessions.count)
    }

    func session(id: String) -> SessionInfo? {
        for sessions in sessionsByProject.values {
            if let session = sessions.first(where: { $0.id == id }) {
                return session
            }
        }
        return nil
    }

    func projectID(containing sessionID: String) -> String? {
        for (projectID, sessions) in sessionsByProject {
            if sessions.contains(where: { $0.id == sessionID }) {
                return projectID
            }
        }
        return nil
    }

    func clearError() {
        errorMessage = nil
    }

    private func ensureModel(for sessionID: String) async -> Bool {
        guard let client, let session = session(id: sessionID) else { return false }
        if session.model != nil { return true }

        do {
            if let model = try await client.fetchDefaultModel(directory: session.location?.directory) {
                try await client.switchModel(sessionID: sessionID, model: modelRef(model))
                if let projectID = projectID(containing: sessionID) {
                    await loadSessions(projectID: projectID)
                }
                return true
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }

        errorMessage = "Для чата не выбрана модель. Нажмите на иконку модели и выберите её."
        return false
    }

    private func waitForReply(sessionID: String, baseline: Int) async {
        guard let client else { return }

        for _ in 0..<100 {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled || !busySessions.contains(sessionID) { return }

            do {
                let messages = try await client.fetchMessages(sessionID: sessionID)
                messagesBySession[sessionID] = messages
                await refreshPermissions(sessionID: sessionID)

                if let last = messages.last,
                   last.isAssistant,
                   last.isFinished,
                   messages.count > baseline {
                    return
                }
            } catch {
                return
            }
        }
    }

    private func modelRef(_ model: ModelInfo) -> ModelRef {
        ModelRef(id: model.modelID, providerID: model.providerID)
    }

    private func removeSessionLocally(sessionID: String) {
        sessionsByProject = sessionsByProject.mapValues { sessions in
            sessions.filter { $0.id != sessionID }
        }
        messagesBySession.removeValue(forKey: sessionID)
        pendingPermissions.removeValue(forKey: sessionID)
        busySessions.remove(sessionID)
    }
}
