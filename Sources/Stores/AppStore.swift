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
    @Published var progressBySession: [String: SessionProgress] = [:]
    @Published private(set) var credentials: [CredentialInfo] = []
    @Published private(set) var credentialsAvailable = false
    @Published private(set) var localAPIs: [StoredAPIProfile] = []
    @Published private(set) var disabledProviderIDs: Set<String> = []
    @Published private(set) var disabledModelKeys: Set<String> = []
    @Published private(set) var apiTimeouts: [String: Date] = [:]
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let serverURLKey = "opencode.server.url"
    private let tokenKey = "opencode.server.token"
    private let disabledProvidersKey = "opencode.disabled.providers"
    private let disabledModelsKey = "opencode.disabled.models"
    private let localAPIsKey = "opencode.local.api.profiles"
    private let localActiveAPIsKey = "opencode.local.api.active"
    private let apiTimeoutsKey = "opencode.api.timeouts"
    private var apiErrorHistory: [String: (count: Int, at: Date)] = [:]

    init() {
        if let url = UserDefaults.standard.string(forKey: serverURLKey),
           let token = KeychainStore.read(tokenKey) {
            connection = OpenCodeConnection(baseURL: url, password: token)
        }

        disabledProviderIDs = Set(UserDefaults.standard.stringArray(forKey: disabledProvidersKey) ?? [])
        disabledModelKeys = Set(UserDefaults.standard.stringArray(forKey: disabledModelsKey) ?? [])

        if let data = KeychainStore.read(localAPIsKey)?.data(using: .utf8),
           let stored = try? JSONDecoder().decode([StoredAPIProfile].self, from: data) {
            localAPIs = stored
        }

        if let raw = UserDefaults.standard.dictionary(forKey: apiTimeoutsKey) as? [String: Double] {
            let now = Date().timeIntervalSince1970
            apiTimeouts = raw.reduce(into: [String: Date]()) { result, entry in
                guard entry.value > now else { return }
                result[entry.key] = Date(timeIntervalSince1970: entry.value)
            }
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
            if let url = OpenCodeClient.normalizeBaseURL(link), url.path.isEmpty || url.path == "/" {
                errorMessage = "Это адрес сервера, а не ссылка opencode pair. Выберите «Адрес и пароль» и введите пароль OPENCODE_PASSWORD."
            } else {
                errorMessage = OpenCodeError.invalidLink.localizedDescription
            }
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

    func connect(baseURL: String, password: String) async -> Bool {
        errorMessage = nil

        if OpenCodeClient.parsePairingLink(baseURL) != nil {
            errorMessage = "Это одноразовая ссылка opencode pair. Выберите вкладку «Ссылка opencode pair»."
            return false
        }

        guard let url = OpenCodeClient.normalizeBaseURL(baseURL) else {
            errorMessage = "Не удалось разобрать адрес сервера. Укажите ссылку вида https://4096-….docker.com или http://192.168.1.5:4096."
            return false
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let candidate = OpenCodeClient(baseURL: url, password: password)
            let info = try await candidate.fetchInfo()
            connection = OpenCodeConnection(baseURL: url.absoluteString, password: password)
            serverInfo = info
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
        progressBySession = [:]
        credentials = []
        credentialsAvailable = false
        apiTimeouts = [:]
        apiErrorHistory = [:]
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

        await refreshCredentials()
    }

    func refreshProjects() async {
        guard let client else { return }
        do {
            projects = try await client.fetchProjects()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshCatalog() async {
        guard let client else { return }
        do {
            providers = try await client.fetchProviders()
            models = try await client.fetchModels()
            defaultModel = try? await client.fetchDefaultModel()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reloadAPIProfiles() async {
        await refreshCredentials()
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
            messagesBySession[sessionID] = try await client.fetchMessages(sessionID: sessionID)
        } catch {
            if messagesBySession[sessionID] == nil {
                messagesBySession[sessionID] = []
            }
            errorMessage = error.localizedDescription
        }

        await refreshPermissions(sessionID: sessionID)
    }

    func sendPrompt(_ text: String, attachments: [PromptAttachment] = [], in sessionID: String) async {
        guard let client else { return }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let outgoing = trimmed.isEmpty && !attachments.isEmpty
            ? "Посмотри приложенные файлы."
            : trimmed
        guard !outgoing.isEmpty else { return }
        guard !busySessions.contains(sessionID) else { return }

        guard await ensureModel(for: sessionID) else { return }

        errorMessage = nil
        let baseline = Set((messagesBySession[sessionID] ?? []).map(\.id))
        let startedAt = Date()
        let providerID = session(id: sessionID)?.model?.providerID
        let integrationID = integrationID(forProviderID: providerID)

        busySessions.insert(sessionID)
        progressBySession[sessionID] = SessionProgress(
            sessionID: sessionID,
            baselineIDs: baseline,
            startedAt: startedAt
        )

        defer {
            busySessions.remove(sessionID)
            if var progress = progressBySession[sessionID], progress.state == .running {
                progress.finish(state: .finished)
                progressBySession[sessionID] = progress
            }
        }

        do {
            let receipt = try await client.sendPrompt(
                sessionID: sessionID,
                text: outgoing,
                attachments: attachments
            )

            var fetched: [OpenCodeMessage] = []
            do {
                fetched = try await client.fetchMessages(sessionID: sessionID)
                messagesBySession[sessionID] = fetched
            } catch {
                fetched = messagesBySession[sessionID] ?? []
            }

            await refreshPermissions(sessionID: sessionID)
            updateProgress(sessionID: sessionID, messages: fetched)
            scrollSafeMessages(sessionID: sessionID, messages: fetched)

            let hadError = try await waitForReply(
                sessionID: sessionID,
                client: client,
                baseline: baseline,
                startedAt: startedAt,
                receipt: receipt,
                providerID: providerID
            )

            if var progress = progressBySession[sessionID] {
                if progress.state == .running || progress.state == .finished {
                    progress.finish(state: hadError ? .failed : .finished)
                    progressBySession[sessionID] = progress
                }
            }

            if hadError {
                if let message = progressBySession[sessionID]?.errorText, !message.isEmpty {
                    recordAPIError(providerID: providerID, message: message)
                }
            } else {
                recordAPISuccess(integrationID: integrationID)
            }
        } catch {
            recordAPIError(providerID: providerID, message: error.localizedDescription)
            if var progress = progressBySession[sessionID] {
                progress.finish(state: .failed, errorText: error.localizedDescription)
                progressBySession[sessionID] = progress
            }
            errorMessage = error.localizedDescription
        }
    }

    func interrupt(sessionID: String) async {
        guard let client else { return }

        do {
            try await client.interruptSession(sessionID: sessionID)
            busySessions.remove(sessionID)
            pendingPermissions[sessionID] = []
            if var progress = progressBySession[sessionID], progress.state == .running {
                progress.finish(state: .interrupted)
                progressBySession[sessionID] = progress
            }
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

    func addProvider(integrationID: String, key: String, label: String? = nil) async -> Bool {
        guard let client else { return false }
        errorMessage = nil

        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            errorMessage = "API-ключ не может быть пустым."
            return false
        }

        let trimmedLabel = (label ?? integrationID).trimmingCharacters(in: .whitespacesAndNewlines)
        let profileLabel = trimmedLabel.isEmpty ? integrationID : trimmedLabel
        if credentialsAvailable {
            do {
                _ = try await client.createCredential(
                    integrationID: integrationID,
                    label: profileLabel,
                    key: trimmedKey,
                    activate: true
                )
                await finishCredentialChange()
                return true
            } catch {
            }
        }

        do {
            try await client.connectKey(integrationID: integrationID, key: trimmedKey, label: profileLabel)
            saveLocalAPI(integrationID: integrationID, label: profileLabel, key: trimmedKey)
            await finishCredentialChange()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func activateAPI(_ profile: APIProfile) async -> Bool {
        guard let client else { return false }
        errorMessage = nil

        do {
            switch profile.source {
            case .server:
                try await client.activateCredential(id: profile.id)
            case .local:
                guard let stored = localAPIs.first(where: { $0.id == profile.id }) else {
                    errorMessage = "API-ключ не найден на устройстве."
                    return false
                }
                try await client.connectKey(
                    integrationID: profile.integrationID,
                    key: stored.key,
                    label: stored.label
                )
                setLocalActiveAPI(stored.id, for: profile.integrationID)
            }

            clearAPITimeout(integrationID: profile.integrationID)
            await finishCredentialChange()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func deleteAPI(_ profile: APIProfile) async -> Bool {
        guard let client else { return false }
        errorMessage = nil

        do {
            switch profile.source {
            case .server:
                try await client.deleteCredential(id: profile.id)
            case .local:
                let wasActive = localActiveID(for: profile.integrationID) == profile.id
                    || (localActiveID(for: profile.integrationID) == nil
                        && localAPIs.first(where: { $0.integrationID == profile.integrationID })?.id == profile.id)
                let remaining = localAPIs.filter { $0.id != profile.id }
                localAPIs = remaining
                persistLocalAPIs(remaining)
                if wasActive {
                    setLocalActiveAPI(nil, for: profile.integrationID)
                }
            }

            clearAPITimeout(integrationID: profile.integrationID)
            await finishCredentialChange()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func renameAPI(_ profile: APIProfile, label: String) async -> Bool {
        guard let client else { return false }
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Название API не может быть пустым."
            return false
        }

        errorMessage = nil
        do {
            switch profile.source {
            case .server:
                try await client.updateCredentialLabel(id: profile.id, label: trimmed)
                await refreshCredentials()
            case .local:
                guard let index = localAPIs.firstIndex(where: { $0.id == profile.id }) else { return false }
                localAPIs[index].label = trimmed
                persistLocalAPIs(localAPIs)
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func apiProfiles(for integrationID: String) -> [APIProfile] {
        let profiles: [APIProfile]
        if credentialsAvailable {
            let activeID = credentials.first(where: {
                $0.integrationID == integrationID && $0.active
            })?.id
            profiles = credentials
                .filter { $0.integrationID == integrationID }
                .map {
                    APIProfile(
                        id: $0.id,
                        integrationID: $0.integrationID,
                        label: $0.label,
                        kind: $0.kind,
                        isActive: $0.id == activeID,
                        source: .server
                    )
                }
        } else {
            let items = localAPIs.filter { $0.integrationID == integrationID }
            let activeID = localActiveID(for: integrationID)
            profiles = items.map {
                APIProfile(
                    id: $0.id,
                    integrationID: $0.integrationID,
                    label: $0.label,
                    kind: "key",
                    isActive: $0.id == activeID,
                    source: .local
                )
            }
        }

        return profiles.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.displayLabel.localizedCaseInsensitiveCompare(rhs.displayLabel) == .orderedAscending
        }
    }

    func apiProfiles(for provider: ProviderInfo) -> [APIProfile] {
        apiProfiles(for: provider.apiIntegrationID)
    }

    func activeAPI(for integrationID: String) -> APIProfile? {
        apiProfiles(for: integrationID).first(where: \.isActive)
    }

    func activeAPI(for provider: ProviderInfo) -> APIProfile? {
        activeAPI(for: provider.apiIntegrationID)
    }

    func activeAPILabel(for provider: ProviderInfo) -> String? {
        activeAPI(for: provider)?.displayLabel
    }

    func timeout(for integrationID: String) -> Date? {
        guard let date = apiTimeouts[integrationID], date > Date() else { return nil }
        return date
    }

    func timeout(for provider: ProviderInfo) -> Date? {
        timeout(for: provider.apiIntegrationID)
    }

    func isProviderEnabled(_ providerID: String) -> Bool {
        !disabledProviderIDs.contains(providerID)
    }

    func setProviderEnabled(_ providerID: String, enabled: Bool) {
        if enabled {
            disabledProviderIDs.remove(providerID)
        } else {
            disabledProviderIDs.insert(providerID)
        }
        objectWillChange.send()
        UserDefaults.standard.set(Array(disabledProviderIDs).sorted(), forKey: disabledProvidersKey)
    }

    func modelKey(providerID: String, modelID: String) -> String {
        "\(providerID)/\(modelID)"
    }

    func isModelEnabled(_ model: ModelInfo) -> Bool {
        isProviderEnabled(model.providerID)
            && !disabledModelKeys.contains(modelKey(providerID: model.providerID, modelID: model.modelID))
    }

    func setModelEnabled(_ model: ModelInfo, enabled: Bool) {
        let key = modelKey(providerID: model.providerID, modelID: model.modelID)
        if enabled {
            disabledModelKeys.remove(key)
        } else {
            disabledModelKeys.insert(key)
        }
        objectWillChange.send()
        UserDefaults.standard.set(Array(disabledModelKeys).sorted(), forKey: disabledModelsKey)
    }

    func hiddenProviderCount() -> Int {
        providers.filter { !isProviderEnabled($0.id) }.count
    }

    func hiddenModelCount() -> Int {
        models.filter { !isModelEnabled($0) }.count
    }

    func integrationID(forProviderID providerID: String?) -> String? {
        guard let providerID, !providerID.isEmpty else { return nil }
        if let provider = providers.first(where: { $0.id == providerID }) {
            return provider.apiIntegrationID
        }
        return providerID
    }

    func progress(for sessionID: String) -> SessionProgress? {
        progressBySession[sessionID]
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

    private func waitForReply(
        sessionID: String,
        client: OpenCodeClient,
        baseline: Set<String>,
        startedAt: Date,
        receipt: PromptReceipt,
        providerID: String?
    ) async throws -> Bool {
        var hadError = false
        var reportedErrorIDs: Set<String> = []
        var completionHits = 0
        var consecutiveFailures = 0
        var toolCallsWaitStart: Date?
        let deadline = startedAt.addingTimeInterval(15 * 60)

        while Date() < deadline {
            if Task.isCancelled || !busySessions.contains(sessionID) {
                return hadError
            }

            try? await Task.sleep(nanoseconds: 900_000_000)

            if Task.isCancelled || !busySessions.contains(sessionID) {
                return hadError
            }

            let messages: [OpenCodeMessage]
            do {
                messages = try await client.fetchMessages(sessionID: sessionID)
                consecutiveFailures = 0
            } catch {
                consecutiveFailures += 1
                if consecutiveFailures >= 10 {
                    throw error
                }
                continue
            }

            messagesBySession[sessionID] = messages
            await refreshPermissions(sessionID: sessionID)
            updateProgress(sessionID: sessionID, messages: messages)

            let newMessages = messages.filter { message in
                guard !baseline.contains(message.id) else { return false }
                guard let created = message.createdAt else { return true }
                return created >= startedAt.addingTimeInterval(-5)
            }

            let assistants = newMessages
                .filter(\.isAssistant)
                .sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }

            if let assistantError = assistants.last, let apiError = assistantError.effectiveError {
                hadError = assistantError.isTerminalError
                let message = apiError.message ?? "Модель вернула ошибку."
                recordAPIError(
                    providerID: providerID,
                    message: message,
                    retryAfterMs: apiError.retryAfterMs
                )
                if assistantError.isTerminalError, !reportedErrorIDs.contains(assistantError.id) {
                    reportedErrorIDs.insert(assistantError.id)
                    if var progress = progressBySession[sessionID], progress.errorText == nil {
                        progress.errorText = message
                        progressBySession[sessionID] = progress
                    }
                }
            }

            if let idle = newMessages.last(where: {
                $0.isIdle && ($0.createdAt ?? .distantPast) >= receipt.createdAt.addingTimeInterval(-2)
            }) {
                if idle.outcome == "failed" {
                    hadError = true
                    if let message = idle.errorText, !message.isEmpty {
                        recordAPIError(
                            providerID: providerID,
                            message: message,
                            retryAfterMs: idle.effectiveError?.retryAfterMs
                        )
                        if var progress = progressBySession[sessionID] {
                            progress.errorText = message
                            progressBySession[sessionID] = progress
                        }
                    }
                }
                return hadError
            }

            guard let last = assistants.last else { continue }

            let hasRunningTool = assistants.contains { $0.hasRunningTool }
            if hasRunningTool {
                completionHits = 0
                toolCallsWaitStart = nil
                continue
            }

            if last.finish == "tool-calls" {
                completionHits = 0
                if let toolCallsWaitStart {
                    if Date().timeIntervalSince(toolCallsWaitStart) > 8 {
                        return hadError
                    }
                } else {
                    toolCallsWaitStart = Date()
                }
                continue
            }

            toolCallsWaitStart = nil

            guard assistants.allSatisfy({ $0.isFinished }) else {
                completionHits = 0
                continue
            }

            completionHits += 1
            if completionHits >= 2 {
                return hadError
            }
        }

        throw OpenCodeError.server("OpenCode не завершил ответ за 15 минут. Можно остановить генерацию и попробовать снова.")
    }

    private func updateProgress(sessionID: String, messages: [OpenCodeMessage]) {
        guard var progress = progressBySession[sessionID] else { return }
        let waiting = !(pendingPermissions[sessionID]?.isEmpty ?? true)
        progress.update(messages: messages, waitingForPermission: waiting)
        progressBySession[sessionID] = progress
    }

    private func scrollSafeMessages(sessionID: String, messages: [OpenCodeMessage]) {
        guard !messages.isEmpty else { return }
        messagesBySession[sessionID] = messages
    }

    private func recordAPIError(providerID: String?, message: String, retryAfterMs: Double? = nil) {
        guard let integrationID = integrationID(forProviderID: providerID) else { return }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let now = Date()
        if let retryAfterMs, retryAfterMs > 0, retryAfterMs < 60 * 60 * 24 * 31 * 1000 {
            let until = now.addingTimeInterval(retryAfterMs / 1000)
            if keepEarliestTimeout(until, for: integrationID, now: now) {
                persistTimeouts()
            }
            return
        }

        let key = "\(integrationID)|\(String(trimmed.prefix(500)))"
        let previous = apiErrorHistory[key]
        let count = previous.map {
            now.timeIntervalSince($0.at) < 120 ? $0.count + 1 : 1
        } ?? 1
        apiErrorHistory[key] = (count, now)

        guard count >= 2 || APITimeoutMonitor.mentionsTimeout(trimmed) else { return }
        guard let until = APITimeoutMonitor.parseReset(from: trimmed, now: now) else { return }
        if keepEarliestTimeout(until, for: integrationID, now: now) {
            persistTimeouts()
        }
    }

    private func keepEarliestTimeout(_ until: Date, for integrationID: String, now: Date) -> Bool {
        if let existing = apiTimeouts[integrationID], existing > now {
            guard until < existing else { return false }
        }
        apiTimeouts[integrationID] = until
        return true
    }

    private func recordAPISuccess(integrationID: String?) {
        guard let integrationID else { return }
        apiTimeouts.removeValue(forKey: integrationID)
        apiErrorHistory = apiErrorHistory.filter { !$0.key.hasPrefix("\(integrationID)|") }
        persistTimeouts()
    }

    private func clearAPITimeout(integrationID: String) {
        apiTimeouts.removeValue(forKey: integrationID)
        apiErrorHistory = apiErrorHistory.filter { !$0.key.hasPrefix("\(integrationID)|") }
        persistTimeouts()
    }

    private func persistTimeouts() {
        let raw = apiTimeouts.reduce(into: [String: Double]()) { result, entry in
            result[entry.key] = entry.value.timeIntervalSince1970
        }
        UserDefaults.standard.set(raw, forKey: apiTimeoutsKey)
    }

    private func refreshCredentials() async {
        guard let client else { return }
        do {
            credentials = try await client.fetchCredentials()
            credentialsAvailable = true
            apiTimeouts = apiTimeouts.filter { $0.value > Date() }
            persistTimeouts()
        } catch {
            credentials = []
            credentialsAvailable = false
            localAPIs = loadLocalAPIs()
        }
    }

    private func finishCredentialChange() async {
        guard let client else { return }

        do {
            credentials = try await client.fetchCredentials()
            credentialsAvailable = true
        } catch {
            credentials = []
            credentialsAvailable = false
            localAPIs = loadLocalAPIs()
        }

        do {
            providers = try await client.fetchProviders()
            models = try await client.fetchModels()
            defaultModel = try? await client.fetchDefaultModel()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadLocalAPIs() -> [StoredAPIProfile] {
        guard let data = KeychainStore.read(localAPIsKey)?.data(using: .utf8),
              let items = try? JSONDecoder().decode([StoredAPIProfile].self, from: data)
        else { return [] }
        return items
    }

    private func saveLocalAPI(integrationID: String, label: String, key: String) {
        var items = loadLocalAPIs()
        items.removeAll {
            $0.integrationID == integrationID
                && $0.label.caseInsensitiveCompare(label) == .orderedSame
        }
        let profile = StoredAPIProfile(integrationID: integrationID, label: label, key: key)
        items.append(profile)
        localAPIs = items
        persistLocalAPIs(items)
        setLocalActiveAPI(profile.id, for: integrationID)
    }

    private func persistLocalAPIs(_ items: [StoredAPIProfile]) {
        guard let data = try? JSONEncoder().encode(items),
              let text = String(data: data, encoding: .utf8)
        else { return }
        KeychainStore.save(text, for: localAPIsKey)
    }

    private func localActiveMap() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: localActiveAPIsKey) as? [String: String] ?? [:]
    }

    private func localActiveID(for integrationID: String) -> String? {
        localActiveMap()[integrationID]
    }

    private func setLocalActiveAPI(_ id: String?, for integrationID: String) {
        var map = localActiveMap()
        map[integrationID] = id
        UserDefaults.standard.set(map, forKey: localActiveAPIsKey)
        objectWillChange.send()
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
        progressBySession.removeValue(forKey: sessionID)
    }
}
