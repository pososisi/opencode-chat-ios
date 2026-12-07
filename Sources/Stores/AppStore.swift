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
    @Published var sessionsByProject: [String: [SessionInfo]] = [:]
    @Published var messagesBySession: [String: [OpenCodeMessage]] = [:]
    @Published var busySessions: Set<String> = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var cloudEnabled = false

    private let serverURLKey = "opencode.server.url"
    private let tokenKey = "opencode.server.token"

    init() {
        if let url = UserDefaults.standard.string(forKey: serverURLKey),
           let token = KeychainStore.read(tokenKey) {
            connection = OpenCodeConnection(baseURL: url, password: token)
        }
        cloudEnabled = UserDefaults.standard.bool(forKey: "opencode.cloud.enabled")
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
        sessionsByProject = [:]
        messagesBySession = [:]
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
            let session = try await client.createSession(
                directory: project?.canonical,
                title: "Новый чат"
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
    }

    func sendPrompt(_ text: String, in sessionID: String) async {
        guard let client else { return }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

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

    private func waitForReply(sessionID: String, baseline: Int) async {
        guard let client else { return }

        for _ in 0..<100 {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }

            do {
                let messages = try await client.fetchMessages(sessionID: sessionID)
                messagesBySession[sessionID] = messages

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

    private func removeSessionLocally(sessionID: String) {
        sessionsByProject = sessionsByProject.mapValues { sessions in
            sessions.filter { $0.id != sessionID }
        }
        messagesBySession.removeValue(forKey: sessionID)
    }
}
