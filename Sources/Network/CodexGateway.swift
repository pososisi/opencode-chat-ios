import Foundation
import DeviceCheck
import CryptoKit
import Security

typealias CodexJSON = [String: Any]

/// JSONSerialization's immutable Foundation result is exclusively created
/// on the decoding task and then handed to the actor. No mutable containers
/// or borrowed request state cross the isolation boundary.
private struct GatewayDecodedJSON: @unchecked Sendable {
    let value: CodexJSON?
    static func decode(_ data: Data) async -> Self {
        await Task.detached(priority: .userInitiated) {
            Self(value: (try? JSONSerialization.jsonObject(with: data)) as? CodexJSON)
        }.value
    }
}

struct GatewayError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct GatewayHTTPError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
    var transient: Bool { [502, 503, 504].contains(status) }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    private let pin: String?
    init(pin: String?) { self.pin = pin; super.init() }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let pin else { completionHandler(.performDefaultHandling, nil); return }
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first,
              SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map({ String(format: "%02x", $0) }).joined() == pin,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class CodexGateway: ObservableObject {
    @Published private(set) var windows: [CodexWindow] = []
    @Published private(set) var limitsLoading = false
    @Published private(set) var limitsError: String?
    @Published private(set) var limitsUpdated: Date?
    private(set) var supportsLimits = false
    private(set) var supportsPluginCatalog = false
    @Published private(set) var engineID = "codex"
    @Published private(set) var reachable = false
    @Published private(set) var nativeAccessRequired = false
    @Published private(set) var nativeToolsAvailable = false
    @Published private(set) var supportsAdvisoryPlan = false
    @Published private(set) var egmNativeSupported = false
    @Published private(set) var egmBundled = false
    @Published private(set) var egmPluginRevision = 0
    @Published private(set) var supportsImages = true
    @Published private(set) var supportsVideoAttachments = false
    @Published private(set) var supportsFileAttachments = false
    @Published private(set) var supportsVoiceConversationContext = false
    @Published private(set) var supportsAgentVoiceCapabilities = false
    @Published private(set) var supportsAutomaticMenuReceipts = false
    @Published private(set) var supportsThreadManagement = false
    @Published private(set) var supportsWorkspaceTrash = false
    @Published private(set) var supportsWorkspaceImport = false
    @Published private(set) var confirmedIntegrations = false
    @Published private(set) var hermesProvidersSupported = false
    @Published private(set) var hermesMultipleModelsSupported = false
    @Published private(set) var hermesProviders: [CodexJSON] = []
    var engineName: String {
        switch engineID {
        case "claude": return "Claude Code"
        case "hermes": return "Hermes Agent"
        case "ensemble": return "Ensemble"
        default: return "Codex"
        }
    }
    var providerName: String {
        if engineID == "hermes" {
            if !selected.isEmpty { return hermesProviderIdentity(selected).name }
            return engineName
        }
        if engineID != "codex" { return engineName }
        return providerID == "chatgpt" ? "ChatGPT" : (customProvider?["name"] as? String ?? providerID)
    }
    let profileScope: String
    let diagnosticsProfileID: UUID?
    init(profileScope: String = "", diagnosticsProfileID: UUID? = nil) {
        self.profileScope = profileScope
        self.diagnosticsProfileID = diagnosticsProfileID
    }
    private var expectedEngine = "codex"
    @Published private(set) var isNetworkActive = true
    private var certificatePin: String?
    private var warming: Task<Void, Error>?
    private var wakeGeneration = UUID()
    private var probeFlight = ConnectionProbeFlight()
    private var presenceSession = CodexGateway.makePresenceSession(pin: nil)
    private(set) var presenceUnavailable = false

    private static func makePresenceSession(pin: String?) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 4
        configuration.timeoutIntervalForResource = 6
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: NoRedirect(pin: pin), delegateQueue: nil)
    }

    private func resetPresenceProbe() {
        probeFlight.invalidate()
        presenceUnavailable = false
        presenceSession.invalidateAndCancel()
        presenceSession = Self.makePresenceSession(pin: certificatePin)
    }
    private static let autoEngineKey = "opened.gateway.lastEngine"
    private static func savedLinkKey(_ engine: String) -> String { "opened.gateway.link." + engine }
    private static func savedTokenKey(_ engine: String) -> String { "opened.gateway.token." + engine }
    static var lastEngine: String? { UserDefaults.standard.string(forKey: autoEngineKey) }
    static func savedLink(for engine: String) -> String? { KeychainStore.read(savedLinkKey(engine)) }
    static func savedToken(for engine: String) -> String { KeychainStore.read(savedTokenKey(engine)) ?? "" }
    private func remember(_ link: String, _ token: String, engine: String) {
        KeychainStore.save(link, for: Self.savedLinkKey(engine))
        if token.isEmpty { KeychainStore.delete(Self.savedTokenKey(engine)) }
        else { KeychainStore.save(token, for: Self.savedTokenKey(engine)) }
        UserDefaults.standard.set(engine, forKey: Self.autoEngineKey)
    }
    func disconnectLocally() {
        LiveWork.clear(prefix: "gateway.")
        UserDefaults.standard.removeObject(forKey: Self.autoEngineKey)
        warming?.cancel()
        warming = nil
        wakeGeneration = UUID()
        resetPresenceProbe()
        claudeAccountLoginPresented = false; suppressClaudeKeyRestore = false
        ready = false; reachable = false; code = ""; egmNativeSupported = false; egmBundled = false; integrationActivationSupported = false; integrationIsolationSupported = false; supportsVideoAttachments = false; supportsFileAttachments = false; supportsAgentVoiceCapabilities = false; supportsAutomaticMenuReceipts = false; supportsThreadManagement = false; supportsWorkspaceTrash = false; supportsWorkspaceImport = false
    }
    func setNetworkActive(_ active: Bool) {
        guard isNetworkActive != active else { return }
        isNetworkActive = active
        warming?.cancel()
        warming = nil
        wakeGeneration = UUID()
        resetPresenceProbe()
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        if active {
            session = URLSession(configuration: .ephemeral, delegate: NoRedirect(pin: certificatePin), delegateQueue: nil)
        } else {
            reachable = false
        }
    }

    private var connectionID = UUID()

    func loadLimits(force: Bool = false) async {
        guard ready, supportsLimits, !limitsLoading else { return }
        if !force, let date = limitsUpdated, Date().timeIntervalSince(date) < 60,
           !windows.contains(where: { $0.expired }) { return }
        let current = connectionID
        limitsLoading = true
        defer { if connectionID == current { limitsLoading = false } }
        do {
            let result = try await call("account/rateLimits/read")
            guard current == connectionID, ready else { return }
            let data = try JSONSerialization.data(withJSONObject: result)
            windows = try JSONDecoder().decode(CodexUsage.self, from: data).windows
            limitsUpdated = Date()
            limitsError = nil
        } catch {
            if current == connectionID && !Task.isCancelled {
                limitsError = "Не удалось обновить лимиты. Проверьте соединение и версию Codex."
            }
        }
    }

    @Published private(set) var claudeAPIKeySupported = false
    @Published private(set) var claudeAccountLoginSupported = false
    @Published var claudeAccountLoginPresented = false
    private var suppressClaudeKeyRestore = false

    var nativeAuthScope: String {
        let value = [engineID, serverAddress, secret, profileScope].joined(separator: "|")
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func presentClaudeAccountLogin() {
        guard engineID == "claude", claudeAccountLoginSupported else { return }
        suppressClaudeKeyRestore = true
        claudeAccountLoginPresented = true
    }

    @Published private(set) var claudeAPIKeyConfigured = false
    @Published var ready = false
    @Published var error: String?
    @Published var code = ""
    @Published var busy = false
    @Published var models: [CodexJSON] = []
    @Published var model = ""
    @Published var effort = ""
    @Published var fast = false
    @Published private(set) var hiddenModelIDs: Set<String> = []
    private var lastUsedChoice = CodexModelChoice()
    private var currentThreadID = ""
    private var loadedModelScope = ""

    private func modelScope(for id: String) -> String {
        let custom = customProviders.first { $0["id"] as? String == id }
        let profile = custom.map { [$0["baseURL"] as? String ?? "", $0["model"] as? String ?? ""].joined(separator: "|") } ?? email
        let fields = engineID == "codex" ? [serverAddress, secret, id, profile] : [serverAddress, secret, engineID, id, profile]
        let value = fields.joined(separator: "\u{1F}")
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private var modelScope: String { modelScope(for: providerID) }
    var menuReceiptScope: String { modelScope }
    func egmReviewerPreferenceKey(_ chat: String) -> String {
        "opened.egm.reviewer." + nativeAuthScope + "." + modelScope(for: engineID == "codex" ? "chatgpt" : engineID) + "." + chat
    }
    @Published private(set) var ensembleRoleVisibilityRevision = 0
    private func ensembleRoleVisibilityKey(role: String, program: String) -> String {
        "opened.ensemble.hidden." + nativeAuthScope + "." + role + "." + program
    }
    func ensembleRoleHiddenIDs(role: String, program: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: ensembleRoleVisibilityKey(role: role, program: program)) ?? [])
    }
    func ensembleRoleModelVisible(_ model: String, role: String, program: String) -> Bool {
        !ensembleRoleHiddenIDs(role: role, program: program).contains(model)
    }
    func setEnsembleRoleModelVisible(_ model: String, role: String, program: String, visible: Bool) {
        setEnsembleRoleModelsVisible([model], role: role, program: program, visible: visible)
    }
    func setEnsembleRoleModelsVisible(_ models: [String], role: String, program: String, visible: Bool) {
        guard engineID == "ensemble", ["main", "reviewer"].contains(role), ["codex", "claude", "opencode"].contains(program) else { return }
        let key = ensembleRoleVisibilityKey(role: role, program: program)
        var hidden = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let previous = hidden
        if visible { hidden.subtract(models) } else { hidden.formUnion(models) }
        guard hidden != previous else { return }
        UserDefaults.standard.set(hidden.sorted(), forKey: key)
        ensembleRoleVisibilityRevision += 1
    }
    // A server can downgrade/restart at the same address. Old gateways
    // ignore unknown turn fields, so never rely on a saved UI selection alone.
    // Probe the signed status immediately before an explicit role launch;
    // role-capable older gateways lacking the status bit can prove the exact
    // selected catalogue instead, without reauthentication or model inference.
    func confirmEnsembleRoleLaunch(team: String, selections: [String: String], expectedScope: String) async throws {
        guard !selections.isEmpty else { return }
        let issue = CatalogLanguage.text(
            "Сервер не подтвердил выбор моделей участников. Обновите сервер или сбросьте выбор моделей в «…».",
            "Server could not confirm the role-model selection. Update it or clear model choices in the chat menu.",
            "Сервер не підтвердив вибір моделей учасників. Оновіть сервер або скиньте вибір моделей у меню чату.")
        guard engineID == "ensemble", ready, isNetworkActive, nativeAuthScope == expectedScope else { throw CancellationError() }
        let status = try await call("status", allowWakeRetry: false)
        guard !Task.isCancelled, engineID == "ensemble", isNetworkActive, nativeAuthScope == expectedScope else { throw CancellationError() }
        guard status["engine"] as? String == "ensemble", status["loggedIn"] as? Bool == true else { throw GatewayError(issue) }
        if let supported = status["ensembleRoleModels"] as? Bool {
            guard supported else { throw GatewayError(issue) }
            return
        }
        // Build 88's earlier role-capable gateway had this catalogue but no
        // status flag. Unavailable/unknown RPCs must fail closed.
        let result: CodexJSON
        do { result = try await call("ensemble/roleModels", ["team": team], allowWakeRetry: false) }
        catch { throw GatewayError(issue) }
        guard !Task.isCancelled, nativeAuthScope == expectedScope, engineID == "ensemble", isNetworkActive else { throw CancellationError() }
        guard result["team"] as? String == team, result["available"] as? Bool == true,
              let roles = result["roles"] as? [CodexJSON],
              selections.allSatisfy({ role, model in
                  roles.contains { row in
                      row["role"] as? String == role &&
                      ((row["models"] as? [CodexJSON])?.contains { $0["id"] as? String == model } ?? false)
                  }
              }) else { throw GatewayError(issue) }
    }
    private func ensembleRolePreferenceKey(chat: String, team: String) -> String {
        "opened.ensemble.roles." + nativeAuthScope + "." + chat + "." + team
    }
    func ensembleRoleSelections(chat: String, team: String) -> [String: String] {
        guard engineID == "ensemble", !chat.isEmpty, !team.isEmpty else { return [:] }
        return (UserDefaults.standard.dictionary(forKey: ensembleRolePreferenceKey(chat: chat, team: team)) as? [String: String] ?? [:])
            .filter { ["main", "reviewer"].contains($0.key) && !$0.value.isEmpty }
    }
    func setEnsembleRoleSelection(chat: String, team: String, role: String, model: String?) {
        guard engineID == "ensemble", !chat.isEmpty, !team.isEmpty, ["main", "reviewer"].contains(role) else { return }
        var values = ensembleRoleSelections(chat: chat, team: team)
        values[role] = model
        UserDefaults.standard.set(values, forKey: ensembleRolePreferenceKey(chat: chat, team: team))
    }
    func migrateEnsembleRoleSelections(from draft: String, to thread: String, team: String) {
        guard engineID == "ensemble", !draft.isEmpty, !thread.isEmpty else { return }
        let values = ensembleRoleSelections(chat: draft, team: team), target = ensembleRolePreferenceKey(chat: thread, team: team)
        if !values.isEmpty, UserDefaults.standard.dictionary(forKey: target) == nil {
            UserDefaults.standard.set(values, forKey: target)
        }
        UserDefaults.standard.removeObject(forKey: ensembleRolePreferenceKey(chat: draft, team: team))
    }
    func migrateEGMReviewer(from draft: String, to thread: String) {
        guard !draft.isEmpty, !thread.isEmpty, ["codex", "claude"].contains(engineID) else { return }
        let oldKey = egmReviewerPreferenceKey(draft), newKey = egmReviewerPreferenceKey(thread)
        if let selected = UserDefaults.standard.string(forKey: oldKey),
           UserDefaults.standard.string(forKey: newKey) == nil { UserDefaults.standard.set(selected, forKey: newKey) }
        UserDefaults.standard.removeObject(forKey: oldKey)
    }

    private func preferenceKey(for id: String) -> String { (profileScope.isEmpty ? "" : "engine." + profileScope + ".") + "opened.codex.models." + modelScope(for: id) }
    private var preferenceKey: String { preferenceKey(for: providerID) }
    private var lastProviderKey: String {
        preferenceKey(for: "chatgpt") + ".lastProvider"
    }
    private var savedProviderID: String {
        UserDefaults.standard.string(forKey: lastProviderKey) ?? "chatgpt"
    }
    private func savedChoice(_ suffix: String) -> CodexModelChoice? {
        guard let data = UserDefaults.standard.data(forKey: preferenceKey + suffix) else { return nil }
        return try? JSONDecoder().decode(CodexModelChoice.self, from: data)
    }
    private func saveChoice(_ value: CodexModelChoice, suffix: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: preferenceKey + suffix)
        }
    }
    // A depth selection belongs to this exact model and provider scope, not
    // merely the most recently selected model. Bound the cache and validate
    // every restored choice against the current catalogue before applying it.
    private var savedModelChoices: [CodexModelChoice] {
        guard let data = UserDefaults.standard.data(forKey: preferenceKey + ".byModel") else { return [] }
        return (try? JSONDecoder().decode([CodexModelChoice].self, from: data)) ?? []
    }

    private func saveModelChoice(_ choice: CodexModelChoice) {
        var values = savedModelChoices.filter { $0.model != choice.model }
        values.insert(choice, at: 0)
        if let data = try? JSONEncoder().encode(Array(values.prefix(128))) {
            UserDefaults.standard.set(data, forKey: preferenceKey + ".byModel")
        }
    }

    var visibleModels: [CodexJSON] {
        models.filter { item in
            (item["model"] as? String).map { !hiddenModelIDs.contains($0) } ?? false
        }
    }
    var visibleIDs: [String] {
        var seen = Set<String>()
        return visibleModels.compactMap { $0["model"] as? String }.filter { seen.insert($0).inserted }
    }
    private var capabilities: [CodexModelCapability] {
        visibleModels.compactMap { item in
            guard let id = item["model"] as? String else { return nil }
            let levels = (item["supportedReasoningEfforts"] as? [CodexJSON] ?? []).compactMap { $0["reasoningEffort"] as? String }
            let fast = (providerID == "chatgpt" || engineID == "hermes") && ((item["additionalSpeedTiers"] as? [String] ?? []).contains("fast")
                || (item["serviceTiers"] as? [CodexJSON] ?? []).contains { ($0["id"] as? String) == "fast" })
            return CodexModelCapability(id: id, levels: levels, defaultEffort: item["defaultReasoningEffort"] as? String ?? "", supportsFast: fast)
        }
    }
    private var choice: CodexModelChoice { CodexModelChoice(model: model, effort: effort, fast: fast) }

    private func normalize(_ candidate: CodexModelChoice) -> CodexModelChoice {
        candidate.resolved(capabilities, lastUsed: lastUsedChoice)
    }
    private func applyChoice(_ candidate: CodexModelChoice) {
        let value = normalize(candidate)
        if model != value.model { model = value.model }
        if effort != value.effort { effort = value.effort }
        if fast != value.fast { fast = value.fast }
    }
    private func persistSelection(_ candidate: CodexModelChoice, threadID: String? = nil) {
        guard !candidate.model.isEmpty, loadedModelScope == modelScope,
              visibleIDs.contains(candidate.model) else { return }
        let thread = threadID ?? currentThreadID
        if !thread.isEmpty { saveChoice(candidate, suffix: ".thread." + thread) }
        lastUsedChoice = candidate
        saveChoice(candidate, suffix: ".lastUsed")
        saveModelChoice(candidate)
        if multiProviderSupported { UserDefaults.standard.set(providerID, forKey: lastProviderKey) }
    }
    private var threadChoice: CodexModelChoice {
        currentThreadID.isEmpty ? lastUsedChoice : (savedChoice(".thread." + currentThreadID) ?? lastUsedChoice)
    }
    func activateThread(_ id: String, provider: String? = nil) {
        if multiProviderSupported {
            // A chat always uses its original provider. The new-chat preference
            // is independent, and opening a chat does not overwrite it.
            let target = id.isEmpty ? savedProviderID : (provider ?? providerID)
            if catalogByProvider[target] != nil { switchProviderLocally(target) }
            else if !id.isEmpty {
                providerID = target
                models = []
                model = ""; effort = ""; fast = false
                loadedModelScope = ""
            }
        }
        currentThreadID = id
        guard loadedModelScope == modelScope else { return }
        // Navigating to an old conversation must not change the new-chat preference.
        applyChoice(threadChoice)
    }
    func bindThread(_ id: String) {
        currentThreadID = id
        guard !model.isEmpty, loadedModelScope == modelScope else { return }
        // Store this thread's initial choice separately; the next turn is what
        // confirms the actual last-used configuration.
        saveChoice(choice, suffix: ".thread." + id)
    }
    func setEffort(_ value: String) {
        guard levels.contains(value) else { return }
        effort = value
        persistSelection(choice)
    }
    func setFast(_ value: Bool) {
        fast = value && supportsFast
        persistSelection(choice)
    }
    func setModelVisible(_ id: String, _ visible: Bool) {
        guard models.contains(where: { $0["model"] as? String == id }) else { return }
        if visible { hiddenModelIDs.remove(id) } else { hiddenModelIDs.insert(id) }
        UserDefaults.standard.set(Array(hiddenModelIDs).sorted(), forKey: preferenceKey + ".hidden")
        // Normalize for the active UI but do not overwrite a saved thread just
        // because a model was temporarily hidden. Re-enabling restores it.
        applyChoice(threadChoice)
    }

    @Published private(set) var providerID = "chatgpt"
    @Published private(set) var customProviders: [CodexJSON] = []
    @Published private(set) var multiProviderSupported = false
    @Published private(set) var catalogByProvider: [String: [CodexJSON]] = [:]
    var customProvider: CodexJSON? { customProviders.first { $0["id"] as? String == providerID } }
    var providerIDs: [String] {
        engineID == "codex" ? ["chatgpt"] + customProviders.compactMap { $0["id"] as? String } : [engineID]
    }
    func providerTitle(_ id: String) -> String {
        if engineID != "codex" { return engineName }
        if id == "chatgpt" { return "ChatGPT" }
        let profile = customProviders.first { $0["id"] as? String == id }
        return profile?["name"] as? String ?? id
    }
    func catalog(for id: String) -> [CodexJSON] {
        multiProviderSupported ? (catalogByProvider[id] ?? []) : (providerID == id ? models : [])
    }
    func hiddenIDs(for id: String) -> Set<String> {
        providerID == id ? hiddenModelIDs : Set(UserDefaults.standard.stringArray(forKey: preferenceKey(for: id) + ".hidden") ?? [])
    }
    func IDs(for id: String, visibleOnly: Bool = false) -> [String] {
        let hidden = hiddenIDs(for: id)
        return Array(Set(catalog(for: id).compactMap { $0["model"] as? String }).filter { !visibleOnly || !hidden.contains($0) }).sorted()
    }
    func setModelVisible(_ model: String, provider id: String, _ visible: Bool) {
        if id == providerID { setModelVisible(model, visible); return }
        guard IDs(for: id).contains(model) else { return }
        var hidden = hiddenIDs(for: id)
        if visible { hidden.remove(model) } else { hidden.insert(model) }
        UserDefaults.standard.set(Array(hidden).sorted(), forKey: preferenceKey(for: id) + ".hidden")
        objectWillChange.send()
    }
    func setProviderVisible(_ id: String, _ visible: Bool) {
        for model in IDs(for: id) { setModelVisible(model, provider: id, visible) }
    }
    func selectProviderModel(provider id: String, model: String, allowRestoredChange: Bool = false) {
        guard multiProviderSupported, currentThreadID.isEmpty || providerID == id || (currentThreadID.hasPrefix("restored-") && allowRestoredChange),
              IDs(for: id, visibleOnly: true).contains(model) else { return }
        switchProviderLocally(id)
        if self.model == model { persistSelection(choice) } else { select(model) }
    }
    private func switchProviderLocally(_ id: String) {
        guard let available = catalogByProvider[id] else { return }
        if providerID != id { providerID = id }
        if !NSArray(array: models).isEqual(NSArray(array: available)) { models = available }
        loadedModelScope = modelScope
        let hidden = Set(UserDefaults.standard.stringArray(forKey: preferenceKey + ".hidden") ?? [])
        if hiddenModelIDs != hidden { hiddenModelIDs = hidden }
        lastUsedChoice = savedChoice(".lastUsed") ?? savedChoice(".defaults") ?? CodexModelChoice()
        applyChoice(threadChoice)
    }
    @Published private(set) var providersSupported = false
    var serverAddress: String { base?.absoluteString ?? "" }

    /// Initial connection may explicitly wake the selected workspace. The
    /// latency itself is measured afterward, never over the wake/retry loop.
    func measureLatency() async throws -> Int? {
        if !reachable { try await wakeServer() }
        return try await probeLatency()
    }

    /// The foreground heartbeat and manual pull share one bounded presence
    /// probe. /health warms a worker; never call it from a periodic probe.
    /// A legacy server without /presence is unmeasured, not falsely offline.
    func probeLatency() async throws -> Int? {
        guard isNetworkActive, ready, !Task.isCancelled, let base, warming == nil,
              let probe = probeFlight.begin() else { return nil }
        defer { probeFlight.finish(probe) }
        let current = wakeGeneration
        let expectedSession = session
        let expectedPresence = presenceSession
        let endpoint = base.appendingPathComponent("presence")
        let started = ConnectionProbePolicy.tick()
        let diagnostic = DiagnosticsRequest(engine: DiagnosticsEngine(rawValue: engineID) ?? .codex, operation: "presence", profileID: diagnosticsProfileID)
        var outcome = DiagnosticsOutcome.failure
        var httpStatus: Int?
        defer { diagnostic.finish(Task.isCancelled ? .cancelled : outcome, httpStatus: httpStatus) }
        func validScope() -> Bool {
            isNetworkActive && ready && wakeGeneration == current && session === expectedSession
                && presenceSession === expectedPresence && probeFlight.contains(probe) && !Task.isCancelled
        }
        do {
            guard validScope() else { throw CancellationError() }
            var request = URLRequest(url: endpoint)
            request.httpMethod = "GET"
            request.timeoutInterval = 4
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let (data, response) = try await expectedPresence.data(for: request)
            guard validScope() else { throw CancellationError() }
            guard let http = response as? HTTPURLResponse, http.url == endpoint else {
                throw GatewayError("Server presence unavailable")
            }
            httpStatus = http.statusCode
            if http.statusCode == 200,
               let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any], result["ok"] as? Bool == true {
                presenceUnavailable = false
                if !reachable { reachable = true }
                outcome = .success
                return ConnectionProbePolicy.milliseconds(since: started)
            }
            if [403, 404, 405].contains(http.statusCode) {
                presenceUnavailable = true
                if !reachable { reachable = true }
                outcome = .unknown // Responding legacy server, no validated RTT sample.
                return nil
            }
            throw GatewayError("Server presence unavailable")
        } catch {
            guard validScope(), !(error is CancellationError),
                  (error as? URLError)?.code != .cancelled else { throw CancellationError() }
            presenceUnavailable = false
            if reachable { reachable = false }
            throw error
        }
    }

    private(set) var email = ""
    private(set) var plan = ""
    private(set) var supportsXtool = false
    private(set) var supportsToolSetup = false
    private(set) var supportsXtoolImport = false
    private(set) var supportsXtoolPhasedSetup = false
    private(set) var supportsXtoolBackgroundImport = false
    var supportsSystemXtoolBackgroundImport: Bool { supportsXtoolBackgroundImport && certificatePin == nil && base?.scheme == "https" }
    var supportsResumableXtoolImport: Bool { supportsXtoolBackgroundImport && base?.scheme == "https" }
    var xtoolTransferCertificatePin: String? { certificatePin }
    private(set) var automaticXtool = false
    @Published var xtoolEnabled = false
    private(set) var integrationActivationSupported = false
    private(set) var integrationIsolationSupported = false
    @Published var buildWatch = UUID()
    private(set) var projectsEnabled = false
    private var projectLayoutVersion = 0
    @Published private(set) var workspaceToolsSupported = false
    @Published private(set) var fullServerBrowsingSupported = false
    @Published private(set) var serverBrowsingRequiresUpgrade = true
    @Published private(set) var terminalToolsSupported = false
    private(set) var cwd = ""
    private var base: URL?
    private var secret = ""
    private(set) var featherAvailable = false

    func uploadChatMovie(data: Data, ext: String, frames: [Data], directory: String,
                         stillSelected: () -> Bool, progress: (Int, Int) -> Void) async throws -> (id: String, frameCount: Int) {
        guard ready, supportsVideoAttachments, isNetworkActive,
              ["mp4", "mov", "m4v"].contains(ext), data.count <= 20 * 1024 * 1024,
              (1...4).contains(frames.count), frames.allSatisfy({ $0.count <= 40000 }) else {
            throw GatewayError(CatalogLanguage.text("Обновите сервер или выберите видео до 20 МБ.", "Update the server or choose a video up to 20 MB.", "Оновіть сервер або виберіть відео до 20 МБ."))
        }
        let expected = connectionID, address = serverAddress
        func verifyConnection() throws {
            try Task.checkCancellation()
            guard isNetworkActive, connectionID == expected, serverAddress == address, ready, stillSelected() else {
                throw CancellationError()
            }
        }
        try verifyConnection()
        let start = try await call("workspace/mediaStart", ["project": directory, "size": data.count, "extension": ext])
        guard let id = start["id"] as? String, id.count == 32,
              id.unicodeScalars.allSatisfy({ "0123456789abcdef".unicodeScalars.contains($0) }),
              let chunk = start["chunkSize"] as? Int, (4096...1048576).contains(chunk) else {
            throw GatewayError("Invalid media upload receipt")
        }
        do {
            var offset = 0
            while offset < data.count {
                try verifyConnection()
                let end = min(data.count, offset + chunk)
                let result = try await call("workspace/mediaChunk", ["id": id, "offset": offset,
                    "dataBase64": data.subdata(in: offset..<end).base64EncodedString()])
                try verifyConnection()
                guard result["offset"] as? Int == end else { throw GatewayError("Unexpected media upload offset") }
                offset = end
                progress(offset, data.count)
            }
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            try verifyConnection()
            let receipt = try await call("workspace/mediaFinish", ["id": id, "sha256": hash,
                "frames": frames.map { $0.base64EncodedString() }])
            guard receipt["id"] as? String == id, receipt["frameCount"] as? Int == frames.count,
                  receipt["path"] as? String == "OpenedChatMedia/\(id)/video.\(ext)" else {
                throw GatewayError("Media upload was not confirmed")
            }
            try verifyConnection()
            return (id, frames.count)
        } catch {
            if isNetworkActive, expected == connectionID, address == serverAddress {
                _ = try? await Task { @MainActor in try await call("workspace/mediaCancel", ["id": id]) }.value
            }
            throw error
        }
    }

    func uploadChatAttachment(_ file: PromptAttachment, directory: String,
                              stillSelected: () -> Bool, progress: (Int, Int) -> Void) async throws -> String {
        guard ready, supportsFileAttachments, isNetworkActive, file.byteCount <= 20 * 1024 * 1024,
              !TelegramSessionAttachment.looksLikeSession(name: file.name, data: file.data) else {
            throw GatewayError("Обновите сервер или выберите обычный файл до 20 МБ.")
        }
        let name = file.name
        guard !name.isEmpty, name.utf8.count <= 240, ![".", "..", ".attachment.part"].contains(name),
              !name.contains("/"), !name.contains("\\"),
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            throw GatewayError("Недопустимое имя файла.")
        }
        let expected = connectionID, address = serverAddress
        func verify() throws {
            try Task.checkCancellation()
            guard isNetworkActive, connectionID == expected, serverAddress == address, ready, stillSelected() else { throw CancellationError() }
        }
        try verify()
        let start = try await call("workspace/mediaStart", ["project": directory, "size": file.byteCount, "fileName": name])
        guard let id = start["id"] as? String, id.count == 32,
              id.unicodeScalars.allSatisfy({ "0123456789abcdef".unicodeScalars.contains($0) }),
              let chunk = start["chunkSize"] as? Int, (4096...1048576).contains(chunk) else {
            throw GatewayError("Invalid attachment upload receipt")
        }
        do {
            var offset = 0
            while offset < file.byteCount {
                try verify()
                let end = min(file.byteCount, offset + chunk)
                let result = try await call("workspace/mediaChunk", ["id": id, "offset": offset,
                    "dataBase64": file.data.subdata(in: offset..<end).base64EncodedString()])
                try verify()
                guard result["offset"] as? Int == end else { throw GatewayError("Unexpected attachment upload offset") }
                offset = end; progress(offset, file.byteCount)
            }
            try verify()
            let hash = SHA256.hash(data: file.data).map { String(format: "%02x", $0) }.joined()
            let response = try await call("workspace/mediaFinish", ["id": id, "sha256": hash])
            let path = "OpenedChatAttachments/\(id)/\(name)"
            guard response["id"] as? String == id, response["path"] as? String == path else {
                throw GatewayError("Attachment upload was not confirmed")
            }
            try verify()
            return path
        } catch {
            if isNetworkActive, expected == connectionID, address == serverAddress {
                _ = try? await Task { @MainActor in try await call("workspace/mediaCancel", ["id": id]) }.value
            }
            throw error
        }
    }

    func importXcodeArchive(
        reader: XtoolArchiveReader, size: Int64,
        progress: @escaping @MainActor (Int64, Int64) -> Void
    ) async throws {
        guard isNetworkActive, ready, supportsXtoolImport else {
            throw GatewayError(CatalogLanguage.text("Обновите сервер для импорта Xcode.", "Update the server to import Xcode.", "Оновіть сервер для імпорту Xcode."))
        }
        let expected = connectionID
        let address = serverAddress
        func verifyConnection() throws {
            try Task.checkCancellation()
            guard isNetworkActive, expected == connectionID, address == serverAddress, ready else { throw CancellationError() }
        }
        try verifyConnection()
        let pendingKey = OpenCodeXtool.key(menuReceiptScope + "|" + address, "gateway.xip.pending")
        let defaults = UserDefaults.standard
        if let previous = defaults.string(forKey: pendingKey), !previous.isEmpty {
            _ = try? await call("xtool/importCancel", ["id": previous])
            try verifyConnection()
        }
        var params: [String: Any] = ["size": size, "confirmed": true]
        if supportsXtoolPhasedSetup { params["requireTools"] = true }
        let start = try await call("xtool/importStart", params)
        guard let id = start["id"] as? String,
              let chunkSize = start["chunkSize"] as? Int, chunkSize >= 4096, chunkSize <= 4 * 1024 * 1024
        else { throw GatewayError("Could not initialize Xcode import.") }
        defaults.set(id, forKey: pendingKey)
        do {
            var offset: Int64 = 0
            while offset < size {
                try verifyConnection()
                let data = try await reader.next(maxCount: chunkSize)
                try verifyConnection()
                let result = try await call("xtool/importChunk", ["id": id, "offset": offset, "dataBase64": data.base64EncodedString()])
                try verifyConnection()
                offset += Int64(data.count)
                guard (result["offset"] as? NSNumber)?.int64Value == offset else { throw GatewayError("Unexpected import offset.") }
                progress(offset, size)
            }
            let hash = try await reader.digest()
            try verifyConnection()
            let result = try await call("xtool/importFinish", ["id": id, "sha256": hash])
            guard result["imported"] as? Bool == true else { throw GatewayError("Import was not confirmed.") }
            if defaults.string(forKey: pendingKey) == id { defaults.removeObject(forKey: pendingKey) }
        } catch {
            if isNetworkActive, expected == connectionID, address == serverAddress, ready {
                let canceled = await Task { @MainActor in
                    try? await call("xtool/importCancel", ["id": id])
                }.value
                if canceled?["canceled"] as? Bool == true, defaults.string(forKey: pendingKey) == id {
                    defaults.removeObject(forKey: pendingKey)
                }
            }
            throw error
        }
    }

    func featherURL(job: String, path: String) async throws -> URL {
        guard let base, featherAvailable else { throw GatewayError("Скачайте IPA и откройте его в Feather через Файлы.") }
        let result = try await call("xtool/feather", ["id": job, "path": path])
        guard let token = result["token"] as? String, token.count == 64, token.allSatisfy({ $0.isHexDigit }),
              let url = FeatherInstaller.importURL(for: base.appendingPathComponent("feather").appendingPathComponent(token + ".ipa"))
        else { throw GatewayError("Не удалось подготовить IPA для Feather") }
        return url
    }
    private var key = ""
    private let attest = DCAppAttestService.shared
    private var session = URLSession(configuration: .ephemeral, delegate: NoRedirect(pin: nil), delegateQueue: nil)
    private var signingKey: P256.Signing.PrivateKey?
    private var signing = false

    private func post(_ path: String, _ data: Data, signature: String? = nil, timeout: TimeInterval = 60, diagnosticMethod: String? = nil) async throws -> CodexJSON {
        let diagnostic = DiagnosticsRequest(engine: DiagnosticsEngine(rawValue: engineID) ?? .codex,
                                            operation: DiagnosticsOperation.gateway(diagnosticMethod ?? path), profileID: diagnosticsProfileID)
        var outcome = DiagnosticsOutcome.failure
        var httpStatus: Int?
        defer { diagnostic.finish(Task.isCancelled ? .cancelled : outcome, httpStatus: httpStatus) }
        guard isNetworkActive, !Task.isCancelled else { throw CancellationError() }
        guard let base else { throw GatewayError("Нет адреса") }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        request.setValue(signature, forHTTPHeaderField: "X-Assertion")
        let transport = session
        let (body, response): (Data, URLResponse)
        do {
            (body, response) = try await transport.data(for: request)
        } catch {
            guard isNetworkActive, transport === session else { throw CancellationError() }
            if Self.transient(error), reachable { reachable = false }
            throw error
        }
        guard isNetworkActive, transport === session, !Task.isCancelled else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else {
            throw GatewayError("Сервер не вернул HTTP-ответ.")
        }
        let status = http.statusCode
        httpStatus = status
        if [502, 503, 504].contains(status) {
            if reachable { reachable = false }
            throw GatewayHTTPError(status: status, message: L10n.text("Сервер пока недоступен. Пробуем восстановить соединение."))
        }
        // Large thread/read snapshots (and attachment responses) must not
        // monopolize the UI actor while Foundation constructs their JSON tree.
        let decoded = await GatewayDecodedJSON.decode(body)
        guard isNetworkActive, transport === session, !Task.isCancelled else { throw CancellationError() }
        guard let result = decoded.value else {
            throw GatewayError("Сервер вернул HTTP \(status) без данных Opened Chat. Проверьте адрес, публикацию порта и работу сервера.")
        }
        guard status == 200 else {
            throw GatewayError(result["error"] as? String ?? "Ошибка сервера (HTTP \(status))")
        }
        if !reachable { reachable = true }
        outcome = .success
        return result
    }

    private static func transient(_ error: Error) -> Bool {
        if let http = error as? GatewayHTTPError { return http.transient }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && [NSURLErrorTimedOut, NSURLErrorCannotConnectToHost,
            NSURLErrorNetworkConnectionLost, NSURLErrorCannotFindHost].contains(ns.code)
    }

    /// A credential-free HTTPS request wakes an idle Docker proxy. The server
    /// supervisor and reconnecting app-server handle the actual process start.
    func wakeServer() async throws {
        guard isNetworkActive, !Task.isCancelled else { throw CancellationError() }
        if let warming { return try await warming.value }
        if probeFlight.current != nil { resetPresenceProbe() }
        guard let base else { throw GatewayError("Нет адреса") }
        let current = wakeGeneration
        let task = Task { @MainActor in
            var failure: Error = GatewayHTTPError(status: 502, message: L10n.text("Сервер пока недоступен. Пробуем восстановить соединение."))
            for delay in [0, 1, 2, 3, 5, 7] {
                try Task.checkCancellation()
                guard isNetworkActive, current == wakeGeneration else { throw CancellationError() }
                if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000) }
                do {
                    let diagnostic = DiagnosticsRequest(engine: DiagnosticsEngine(rawValue: engineID) ?? .codex, operation: "health", profileID: diagnosticsProfileID)
                    var outcome = DiagnosticsOutcome.failure
                    var httpStatus: Int?
                    defer { diagnostic.finish(Task.isCancelled ? .cancelled : outcome, httpStatus: httpStatus) }
                    var request = URLRequest(url: base.appendingPathComponent("health"))
                    request.httpMethod = "GET"
                    request.timeoutInterval = 6
                    request.cachePolicy = .reloadIgnoringLocalCacheData
                    let (_, response) = try await session.data(for: request)
                    httpStatus = (response as? HTTPURLResponse)?.statusCode
                    if let http = response as? HTTPURLResponse,
                       [200, 403, 404, 405].contains(http.statusCode) {
                        // 403/404/405 can be a live legacy gateway that lacks /health.
                        if current == wakeGeneration, !reachable { reachable = true }
                        outcome = .success
                        return
                    }
                    if let http = response as? HTTPURLResponse {
                        failure = GatewayHTTPError(status: http.statusCode, message: "HTTP \(http.statusCode)")
                    }
                } catch {
                    if !Self.transient(error) { throw error }
                    failure = error
                }
            }
            if current == wakeGeneration, reachable { reachable = false }
            throw failure
        }
        warming = task
        defer { if current == wakeGeneration { warming = nil } }
        return try await task.value
    }

    private func challenge(activePoll: Bool = false) async throws -> CodexJSON {
        do { return try await post("challenge", Data(), timeout: activePoll ? 8 : 12) }
        catch {
            guard !activePoll, Self.transient(error) else { throw error }
            try await wakeServer()
            return try await post("challenge", Data(), timeout: 12)
        }
    }

    func cliCredential(tool: String, operation: CLICredentialOperation, expectedScope: String,
                       stillSelected: () -> Bool) async throws -> Bool {
        guard let variable = CLICredentialPolicy.variables[tool], ready, isNetworkActive,
              !expectedScope.isEmpty, expectedScope == nativeAuthScope, stillSelected() else { throw CancellationError() }
        var params: CodexJSON = ["tool": tool]
        switch operation {
        case .status: break
        case .save(let key):
            guard CLICredentialPolicy.validKey(key) else { throw GatewayError("Invalid CLI credential") }
            params["key"] = key
            params["confirmed"] = true
        case .delete:
            params["confirmed"] = true
        }
        let result: CodexJSON
        do { result = try await call(operation.method, params, allowWakeRetry: false) }
        catch {
            guard !Task.isCancelled, expectedScope == nativeAuthScope, stillSelected() else { throw CancellationError() }
            throw GatewayError("Unable to verify CLI credentials")
        }
        guard !Task.isCancelled, expectedScope == nativeAuthScope, stillSelected() else { throw CancellationError() }
        guard result["variable"] as? String == variable, let configured = result["configured"] as? Bool,
              operation.expectsConfigured.map({ $0 == configured }) ?? true else { throw GatewayError("Unexpected CLI credential receipt") }
        return configured
    }

    func call(_ method: String, _ params: CodexJSON = [:], allowWakeRetry: Bool = true,
              activeEnsemblePoll: Bool = false) async throws -> CodexJSON {
        guard isNetworkActive, !Task.isCancelled else { throw CancellationError() }
        guard !activeEnsemblePoll || (engineID == "ensemble" && method == "thread/read" && !allowWakeRetry) else {
            throw CancellationError()
        }
        var params = params
        if multiProviderSupported && ["thread/list", "thread/read", "thread/start", "thread/resume", "thread/name/set", "thread/delete", "thread/archive", "turn/start", "turn/interrupt", "model/list"].contains(method) {
            params["openedProvider"] = params["openedProvider"] ?? (method == "thread/list" ? "all" : providerID)
        }
        let context7Profile = profileScope
        let context7Scope = nativeAuthScope
        let xtoolScope = method.hasPrefix("xtool/") ? nativeAuthScope : nil
        let integrationMutation = ["integration/save", "integration/delete"].contains(method)
        let projectAttachment = ["workspace/attachmentInfo", "workspace/attachmentChunk", "integration/nativeAttachmentRead", "custom/projectCommand"].contains(method)
        let cliCredentialScoped = method.hasPrefix("cli/credential")
        if cliCredentialScoped, base.map(OpenCodeTransportPolicy.isSecureURL) != true { throw OpenCodeError.insecureConnection }
        let oauthScoped = method.hasPrefix("oauth/") || method.hasPrefix("ensemble/opencode/oauth")
        let providerCredentialMutation = ["provider/save", "hermes/provider/save", "ensemble/opencode/providerSave", "ensemble/codex/providerSave"].contains(method)
        // Turn admission and chat creation/resume must also remain bound to
        // the original paired engine through challenge and assertion awaits.
        // A changed scope must never redirect a private voice transcript.
        let chatAdmission = ["thread/start", "thread/resume", "turn/start"].contains(method)
        let requestScope = (activeEnsemblePoll || integrationMutation || projectAttachment || cliCredentialScoped || oauthScoped || providerCredentialMutation || chatAdmission) ? nativeAuthScope : xtoolScope
        do {
            let result = try await callOnce(method, params, requiredScope: requestScope, activeEnsemblePoll: activeEnsemblePoll)
            if method == "custom/context7/save", params["confirmed"] as? Bool == true, let key = params["key"] as? String {
                guard context7Scope == nativeAuthScope, context7Profile == profileScope, !Task.isCancelled,
                      !context7Profile.isEmpty,
                      (result["mcp"] as? [CodexJSON])?.contains(where: { $0["name"] as? String == "context7" && $0["url"] as? String == "https://mcp.context7.com/mcp" && $0["service"] as? String == "context7" }) == true,
                      (result["keys"] as? [CodexJSON])?.contains(where: { $0["id"] as? String == "context7" && $0["host"] as? String == "mcp.context7.com" }) == true else { throw CancellationError() }
                let slot = "opened.agent.keys." + context7Profile
                var keys: CodexJSON = [:]
                if let raw = KeychainStore.read(slot), let old = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? CodexJSON { keys = old }
                keys["context7"] = ["host":"mcp.context7.com","header":"Authorization","scheme":"bearer","description":"Context7 API key","key":key]
                if let bytes = try? JSONSerialization.data(withJSONObject: keys) { KeychainStore.save(String(decoding: bytes, as: UTF8.self), for: slot) }
            }
            if method == "integration/save", let name = params["name"] as? String,
               result[name] as? Bool == true, let key = params["key"] as? String {
                guard isNetworkActive, context7Scope == nativeAuthScope, context7Profile == profileScope, !Task.isCancelled else { throw CancellationError() }
                try SharedIntegrationCredentials.saveConfirmed(key, name: name, scope: profileScope, account: params["account"] as? String)
                SharedIntegrationCredentials.setSyncSuppressed(false, name: name, scope: profileScope)
            }
            if method == "integration/delete", let name = params["name"] as? String {
                guard isNetworkActive, context7Scope == nativeAuthScope, context7Profile == profileScope, !Task.isCancelled else { throw CancellationError() }
                SharedIntegrationCredentials.setSyncSuppressed(true, name: name, scope: profileScope)
            }
            if ["custom/key/save", "custom/key/delete"].contains(method), params["confirmed"] as? Bool == true,
               let id = params["id"] as? String {
                let slot = "opened.agent.keys." + profileScope
                var keys: CodexJSON = [:]
                if let raw = KeychainStore.read(slot), let old = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? CodexJSON { keys = old }
                if method == "custom/key/save" {
                    var value = params; value.removeValue(forKey: "confirmed"); value.removeValue(forKey: "id")
                    keys[id] = value
                } else { keys.removeValue(forKey: id) }
                if let bytes = try? JSONSerialization.data(withJSONObject: keys) { KeychainStore.save(String(decoding: bytes, as: UTF8.self), for: slot) }
            }
            return result
        }
        catch {
            guard Self.transient(error), !Task.isCancelled else { throw error }
            if reachable { reachable = false }
            let retryable: Set<String> = ["status", "account/read", "account/rateLimits/read", "model/list",
                "thread/list", "thread/read", "workspace/list", "workspace/read", "workspace/video", "workspace/mediaThumbnail", "workspace/directory", "workspace/backupRead", "workspace/backupList", "workspace/backupReadInfo", "workspace/backupReadChunk", "fs/readDirectory", "fs/readFile",
                "terminal/status", "plugin/catalog", "plugin/actionStatus", "plugin/details", "integration/status", "integration/configuration", "integration/actionStatus", "provider/status", "hermes/provider/status",
                "xtool/status", "xtool/setupStatus", "xtool/pending"]
            // A lost response to a mutation is ambiguous. Do not submit it a second time.
            guard allowWakeRetry, retryable.contains(method) else { throw GatewayError(L10n.text("Связь прервалась. Проверьте результат операции перед повтором.")) }
            if let xtoolScope, nativeAuthScope != xtoolScope { throw CancellationError() }
            try await wakeServer()
            return try await callOnce(method, params, requiredScope: xtoolScope)
        }
    }

    private func callOnce(_ method: String, _ params: CodexJSON, requiredScope: String? = nil,
                          activeEnsemblePoll: Bool = false) async throws -> CodexJSON {
        let importReceiptScope = requiredScope ?? ((method.hasPrefix("workspace/import") || method == "project/create" || method == "workspace/obsidianVault") ? nativeAuthScope : nil)
        func verifyImportScope() throws {
            if let importReceiptScope {
                try Task.checkCancellation()
                guard isNetworkActive, nativeAuthScope == importReceiptScope else { throw CancellationError() }
            }
        }
        var params = params
        if method == "turn/start", params["serviceTierForTurn"] == nil, supportsFast { params["serviceTierForTurn"] = fast ? "fast" : "default" }
        if method == "turn/start", let thread = params["threadId"] as? String {
            let receipts = OpenedMenuReceiptStore.receipts(scope: menuReceiptScope, session: thread)
            if !receipts.isEmpty { params["openedMenuReceipts"] = receipts.map(\.payload) }
        }
        // Personal ECDSA assertions use independent one-time challenges, not
        // a device counter. Permit concurrent file/terminal/status requests
        // while a long model request is in flight. App Attest has a monotonic
        // sign counter, so only that mode must serialize full requests.
        let serial = signingKey == nil
        if serial {
            let deadline = Date().addingTimeInterval(activeEnsemblePoll ? 3 : 15)
            while signing {
                guard Date() < deadline else { throw GatewayError(L10n.text("Сервер занят другим запросом. Повторите позже.")) }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            signing = true
        }
        defer { if serial { signing = false } }
        let local = method.hasPrefix("workspace/") || method.hasPrefix("fs/") || method.hasPrefix("terminal/") || method == "plugin/catalog" || method == "plugin/actionStatus" || method == "integration/actionStatus"
        try verifyImportScope()
        let nonce = try await challenge(activePoll: activeEnsemblePoll)
        try verifyImportScope()
        guard let challenge = nonce["challenge"] as? String else { throw GatewayError("Неверный ответ") }
        let data = try JSONSerialization.data(withJSONObject: [
            "keyId": key, "challenge": challenge, "method": method, "params": params
        ] as CodexJSON)
        let proof: Data
        if let signingKey {
            proof = try signingKey.signature(for: data).derRepresentation
        } else {
            proof = try await attest.generateAssertion(key, clientDataHash: Data(SHA256.hash(data: data)))
        }
        try verifyImportScope()
        let submittedScope = loadedModelScope
        let submittedConnection = connectionID
        let backupTransfer = method.hasPrefix("workspace/backup") || method.hasPrefix("backup/history") || method.hasPrefix("workspace/import")
        // Legacy Ensemble launch can spend its 60s upstream POST allowance
        // after native model/preflight checks. A little more client headroom
        // avoids a falsely failed mutation that may already have launched.
        // Current gateways return the actual receipt early. Never retry it.
        let timeout: TimeInterval = activeEnsemblePoll ? 15
            : (engineID == "ensemble" && method == "turn/start") ? 100
            : method == "egm/pluginInstall" ? 240
            : backupTransfer ? (method.hasSuffix("Finish") ? 1800 : 150) : (local ? 25 : 60)
        let result = try await post("rpc", data, signature: proof.base64EncodedString(), timeout: timeout, diagnosticMethod: method)
        try verifyImportScope()
        if submittedConnection == connectionID && ["egm/pluginInstall", "egm/pluginToggle"].contains(method) { egmPluginRevision += 1 }
        if submittedConnection == connectionID {
            observeLiveWork(method: method, parameters: params, result: result)
            if ["terminal/status", "terminal/start", "terminal/stop"].contains(method),
               let raw = result["state"] as? String, let completion = DiagnosticsProcessState.completed(raw),
               let id = result["id"] as? String {
                DiagnosticsStore.shared.recordProcessCompletion(
                    engine: DiagnosticsEngine(rawValue: engineID) ?? .codex, profileID: diagnosticsProfileID,
                    observationID: id, state: completion, exitCode: result["exitCode"] as? Int,
                    durationMs: result["durationMs"] as? Int ?? 0)
            }
        }
        if method == "turn/start", submittedScope == loadedModelScope,
           (!multiProviderSupported || (params["openedProvider"] as? String) == providerID),
           let requestedModel = params["model"] as? String, let thread = params["threadId"] as? String {
            let submitted = CodexModelChoice(model: requestedModel,
                                             effort: params["effort"] as? String ?? "",
                                             fast: params["serviceTierForTurn"] as? String == "fast")
            persistSelection(normalize(submitted), threadID: thread)
        }
        if method == "xtool/enable" || method == "xtool/disable" || method == "xtool/setupStatus" {
            if let enabled = result["enabled"] as? Bool, xtoolEnabled != enabled { xtoolEnabled = enabled }
        }
        if xtoolEnabled && (method == "turn/start" || method == "xtool/start") {
            buildWatch = UUID()
        }
        return result
    }

    private func observeLiveWork(method: String, parameters: CodexJSON, result: CodexJSON) {
        if method == "turn/start", let threadID = parameters["threadId"] as? String,
           let turn = result["turn"] as? CodexJSON {
            let running = ["inProgress", "running", "pending", "queued"].contains(turn["status"] as? String ?? "")
            LiveWork.set("gateway.chat." + threadID, kind: .chat, count: running ? 1 : 0)
        } else if method == "thread/read", let threadID = parameters["threadId"] as? String,
                  let thread = result["thread"] as? CodexJSON, let turns = thread["turns"] as? [CodexJSON] {
            let running = ["inProgress", "running", "pending", "queued"].contains(turns.last?["status"] as? String ?? "")
            LiveWork.set("gateway.chat." + threadID, kind: .chat, count: running ? 1 : 0)
        } else if ["xtool/start", "xtool/status"].contains(method) {
            if let state = result["state"] as? String {
                LiveWork.set("gateway.build", kind: .build, count: state == "running" ? 1 : 0)
            }
        } else if ["xtool/enable", "xtool/setup", "xtool/setupStatus", "xtool/disable"].contains(method) {
            if let state = result["state"] as? String {
                LiveWork.set("gateway.setup", kind: .setup, count: ["running", "checking"].contains(state) ? 1 : 0)
            }
        } else if method == "provider/select" || method == "account/logout" {
            LiveWork.clear(prefix: "gateway.chat.")
        }
    }

    /// Refresh from the signed gateway status when the owner requests wider access.
    /// This lets a running client recognize a server restarted in another terminal.
    func refreshServerBrowsingCapability() async throws -> Bool {
        let connection = connectionID
        let address = serverAddress
        let engine = engineID
        let status = try await call("status")
        guard connection == connectionID, address == serverAddress, engine == engineID else { throw CancellationError() }
        fullServerBrowsingSupported = status["fullServerBrowsing"] as? Bool == true
        serverBrowsingRequiresUpgrade = status["fullServerBrowsing"] == nil
        return fullServerBrowsingSupported
    }

    /// Native Codex app-server schemas and the earliest Opened Chat gateways
    /// share these fs aliases. Never assume a new workspace/ route exists.
    func createFreshProject(root: String, name: String, expectedScope: String) async throws -> ProjectCreationReceipt {
        guard !Task.isCancelled, isNetworkActive, nativeAuthScope == expectedScope, !expectedScope.isEmpty,
              cwd == root, ProjectLayout.path(root) == root, ProjectLayout.slug(name) == name else { throw CancellationError() }
        let result = try await call("project/create", ["name": name], allowWakeRetry: false)
        guard !Task.isCancelled, isNetworkActive, nativeAuthScope == expectedScope, cwd == root else { throw CancellationError() }
        guard let receipt = ProjectCreationReceipt.parseManaged(root: root, name: name, response: result) else { throw WorkspaceError.unavailable }
        // New gateway creates the book itself. Old gateway receipts never
        // authorize a second enable call against an existing directory.
        return receipt
    }

    func projectDirectories() async throws -> [String] {
        let root = cwd
        let first = ProjectLayout.defaultPath(root: root)
        guard !first.isEmpty else { throw WorkspaceError.invalidPath }
        if projectLayoutVersion >= 2 {
            let result = try await call("project/list")
            guard cwd == root, result["root"] as? String == root,
                  let paths = result["paths"] as? [String] else { throw WorkspaceError.invalidPath }
            let directories = ProjectLayout.ordered(paths, root: root)
            guard directories.contains(first) else { throw WorkspaceError.invalidPath }
            return directories
        }
        func paths(_ entries: [CodexJSON]) -> [String] {
            ProjectLayout.ordered(entries.compactMap { entry in
                guard entry["isDirectory"] as? Bool == true,
                      let name = (entry["fileName"] ?? entry["name"]) as? String,
                      !name.isEmpty, !name.contains("/") else { return nil }
                return (root as NSString).appendingPathComponent(name)
            }, root: root)
        }
        var directories = paths(try await workspaceDirectory(path: root))
        if !directories.contains(first) {
            // Older gateways don't provision the first folder on startup.
            do { _ = try await call("project/create", ["name": ProjectLayout.defaultFolder]) }
            catch {
                // A concurrent CREATE may have succeeded. Verify instead of
                // retrying blindly or opening work itself as a project.
                let verified = paths(try await workspaceDirectory(path: root))
                guard verified.contains(first) else { throw error }
            }
            directories = paths(try await workspaceDirectory(path: root))
        }
        guard cwd == root, directories.contains(first) else { throw WorkspaceError.invalidPath }
        return directories
    }

    @MainActor
    func importWorkspaceFile(path: String, fullAccess: Bool, expectedScope: String,
                             reader: WorkspaceImportReader, size: Int64,
                             progress: @escaping @MainActor (Int64) -> Void) async throws {
        guard supportsWorkspaceImport else { throw WorkspaceImportError.updateRequired }
        guard size >= 0 && size <= WorkspaceImportLimits.maxBytes,
              WorkspaceImportLimits.validName((path as NSString).lastPathComponent) else { throw WorkspaceImportError.invalidFile }
        func checkScope() throws {
            try Task.checkCancellation()
            guard isNetworkActive, nativeAuthScope == expectedScope else { throw CancellationError() }
        }
        try checkScope()
        let begin = try await call("workspace/importStart", ["path": path, "size": size, "fullAccess": fullAccess], allowWakeRetry: false)
        guard let id = begin["id"] as? String, id.count == 32, id.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              begin["chunkSize"] as? Int == WorkspaceImportLimits.chunkBytes else { throw WorkspaceImportError.unconfirmed }
        do {
            try checkScope()
            var offset: Int64 = 0
            while offset < size {
                let data = try await reader.next()
                try checkScope()
                guard !data.isEmpty, offset + Int64(data.count) <= size else { throw WorkspaceImportError.changed }
                let expected = offset + Int64(data.count)
                let receipt = try await call("workspace/importChunk", ["id": id, "offset": offset, "dataBase64": data.base64EncodedString()], allowWakeRetry: false)
                try checkScope()
                guard (receipt["offset"] as? NSNumber)?.int64Value == expected else { throw WorkspaceImportError.unconfirmed }
                offset = expected
                progress(offset)
            }
            let digest = try await reader.digest()
            try checkScope()
            let finish = try await call("workspace/importFinish", ["id": id, "sha256": digest], allowWakeRetry: false)
            try checkScope()
            guard finish["path"] as? String == path, (finish["size"] as? NSNumber)?.int64Value == size else { throw WorkspaceImportError.unconfirmed }
        } catch {
            // A fresh task may cancel an upload on the same still-active
            // destination even when the view's own task was cancelled.
            // If the profile changed, server-side TTL cleans the orphan.
            Task { @MainActor in
                guard isNetworkActive, nativeAuthScope == expectedScope else { return }
                _ = try? await call("workspace/importCancel", ["id": id], allowWakeRetry: false)
            }
            throw error
        }
    }

    func workspaceDirectory(path: String, fullAccess: Bool = false) async throws -> [CodexJSON] {
        if fullAccess && !fullServerBrowsingSupported { throw WorkspaceError.upgradeRequired }
        let params: CodexJSON = fullAccess ? ["path": path, "fullAccess": true] : ["path": path]
        let response: CodexJSON
        do {
            response = try await call("fs/readDirectory", params)
        } catch {
            guard workspaceToolsSupported, workspaceMethodMissing(error) else { throw error }
            response = try await call("workspace/list", params)
        }
        guard let entries = response["entries"] as? [CodexJSON] else { throw WorkspaceError.unavailable }
        return entries
    }

    func workspaceRead(path: String, fullAccess: Bool = false) async throws -> CodexJSON {
        if fullAccess && !fullServerBrowsingSupported { throw WorkspaceError.upgradeRequired }
        let params: CodexJSON = fullAccess ? ["path": path, "fullAccess": true] : ["path": path]
        do { return try await call("fs/readFile", params) }
        catch {
            guard workspaceToolsSupported, workspaceMethodMissing(error) else { throw error }
            return try await call("workspace/read", params)
        }
    }

    /// Lazy voice-note playback uses the exact existing workspace read
    /// endpoint. Never retry across a different server/profile while fetching
    /// private audio, and verify the signed request at each suspension point.
    func readVoiceAttachment(path: String, expectedScope: String) async throws -> CodexJSON {
        guard isNetworkActive, !Task.isCancelled, nativeAuthScope == expectedScope else { throw CancellationError() }
        return try await callOnce("workspace/read", ["path": path], requiredScope: expectedScope)
    }

    private func workspaceMethodMissing(_ error: Error) -> Bool {
        guard error is GatewayError else { return false }
        let message = error.localizedDescription.lowercased()
        return ["method not found", "unknown method", "unknown operation", "неизвестная операция"].contains { message.contains($0) }
    }

    func connect(_ input: String, _ token: String, engine: String = "codex", rememberLegacy: Bool = true, credentialCaptureOnly: Bool = false, claudeAPIKey: String? = nil, preferClaudeAccount: Bool = false) async throws {
        guard isNetworkActive, !Task.isCancelled else { throw CancellationError() }
        guard ["codex", "claude", "hermes", "ensemble"].contains(engine) else { throw GatewayError("Unknown engine") }
        expectedEngine = engine
        engineID = engine
        supportsAgentVoiceCapabilities = false
        supportsAutomaticMenuReceipts = false
        if engine == "claude" && preferClaudeAccount { suppressClaudeKeyRestore = true }
        claudeAPIKeySupported = false; claudeAPIKeyConfigured = false; claudeAccountLoginSupported = false
        warming?.cancel(); warming = nil; wakeGeneration = UUID(); reachable = false
        let parts = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "#", omittingEmptySubsequences: false)
        let personal = parts.count == 2
        let fields = personal ? String(parts[1]).components(separatedBy: ".") : ["", "system", token]
        func valid(_ value: String) -> Bool {
            value.count == 64 && value.allSatisfy { $0.isHexDigit }
        }
        guard parts.count <= 2, fields.count == 3, !personal || fields[0] == "oc1",
              fields[1] == "system" || valid(fields[1]), valid(fields[2]),
              let url = URL(string: String(parts[0])), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil else {
            throw GatewayError("Скопируйте всю ссылку из терминала вместе с частью после #")
        }
        session.invalidateAndCancel()
        certificatePin = fields[1] == "system" ? nil : fields[1]
        resetPresenceProbe()
        session = URLSession(configuration: .ephemeral,
            delegate: NoRedirect(pin: certificatePin), delegateQueue: nil)
        base = url
        loadedModelScope = ""
        currentThreadID = ""
        customProviders = []; catalogByProvider = [:]; multiProviderSupported = false
        hermesProviders = []; hermesProvidersSupported = false; hermesMultipleModelsSupported = false
        providerID = engine == "codex" ? "chatgpt" : engine
        models = []; hiddenModelIDs = []
        model = ""; effort = ""; fast = false
        featherAvailable = fields[1] == "system"
        secret = fields[2]
        signingKey = nil
        let digest = SHA256.hash(data: Data(secret.utf8)).map { String(format: "%02x", $0) }.joined()
        let label = personal ? "codex.personal." + digest
            : "codex.attest." + url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let saved = KeychainStore.read(label)
        let missing = GatewayError("Сервер уже привязан к другому устройству. Проверьте ссылку или сбросьте привязку на сервере.")
        // A manual credential backup can reuse a known pairing only. Never
        // enroll a new device or start an OAuth flow just to read keys.
        if credentialCaptureOnly && (saved == nil || !personal && !attest.isSupported) { throw missing }
        try await wakeServer()
        let info = try await challenge()
        guard let nonce = info["challenge"] as? String, let enrolled = info["enrolled"] as? Bool,
              personal == (info["mode"] as? String == "personal") else {
            throw GatewayError("Проверьте ссылку и режим подключения")
        }
        if credentialCaptureOnly && !enrolled { throw missing }
        if personal {
            let signer: P256.Signing.PrivateKey
            if let saved, let raw = Data(base64Encoded: saved) {
                signer = try P256.Signing.PrivateKey(rawRepresentation: raw)
            } else {
                guard !enrolled else { throw missing }
                signer = P256.Signing.PrivateKey()
                let encoded = signer.rawRepresentation.base64EncodedString()
                KeychainStore.save(encoded, for: label)
                guard KeychainStore.read(label) == encoded else { throw GatewayError("Не удалось сохранить ключ на iPhone") }
            }
            signingKey = signer
            key = signer.publicKey.derRepresentation.base64EncodedString()
        } else {
            guard attest.isSupported else { throw GatewayError("App Attest недоступен. Используйте ссылку из установщика.") }
            if enrolled {
                guard let saved else { throw missing }
                key = saved
            } else {
                key = try await attest.generateKey()
                KeychainStore.save(key, for: label)
            }
        }
        if !enrolled {
            let proof: Data
            if let signingKey {
                proof = try signingKey.signature(for: Data(nonce.utf8)).derRepresentation
            } else {
                proof = try await attest.attestKey(key, clientDataHash: Data(SHA256.hash(data: Data(nonce.utf8))))
            }
            let data = try JSONSerialization.data(withJSONObject: [
                "keyId": key, "challenge": nonce, "attestation": proof.base64EncodedString()
            ])
            _ = try await post("pair", data)
        }
        if credentialCaptureOnly {
            let status = try await call("status")
            guard (status["engine"] as? String ?? "codex") == expectedEngine else {
                throw GatewayError("The saved address belongs to a different engine.")
            }
            return
        }
        if engine == "claude", let claudeAPIKey {
            try await loginClaudeAPIKey(claudeAPIKey, refresh: false)
        }
        var authenticated = try await check(requireClaudeAccount: engine == "claude" && preferClaudeAccount)
        if engine == "claude", preferClaudeAccount, !claudeAccountLoginSupported {
            throw GatewayError(L10n.text("Обновите сервер Claude Code для входа в аккаунт через приложение."))
        }
        // Restoring a saved key is restricted to the exact existing profile,
        // absent server credentials, and an upgraded Claude gateway.
        if !authenticated, engine == "claude", claudeAPIKey == nil, !suppressClaudeKeyRestore, !claudeAccountLoginPresented, claudeAPIKeySupported, !claudeAPIKeyConfigured,
           !profileScope.isEmpty,
           let record = ProviderKeyVault.records(scope: profileScope).first(where: { $0.id == "claude-api" && $0.baseURL == "https://api.anthropic.com" }) {
            try await loginClaudeAPIKey(record.key, refresh: false)
            authenticated = try await check()
        }
        if !authenticated, !(engine == "claude" && claudeAccountLoginSupported) {
            guard engine == "codex" else {
                if engine == "ensemble" { throw GatewayError("Ensemble: start the configured local service on 127.0.0.1:23000.") }
                throw GatewayError(L10n.text("Войдите в аккаунт выбранного агента на сервере и повторите подключение."))
            }
            let login = try await call("login")
            guard let value = login["userCode"] as? String else { throw GatewayError("Нет кода входа") }
            code = value
        }
        if rememberLegacy { remember(input, token, engine: engine) }
    }

    func check(requireClaudeAccount: Bool = false) async throws -> Bool {
        let status = try await call("status")
        let actual = status["engine"] as? String ?? "codex"
        guard actual == expectedEngine else {
            throw GatewayError(L10n.text("Ссылка относится к другому движку. Проверьте выбранный сервер."))
        }
        engineID = actual
        nativeAccessRequired = status["nativeAccessRequired"] as? Bool == true
        nativeToolsAvailable = status["nativeTools"] as? Bool == true
        supportsAdvisoryPlan = status["advisoryPlan"] as? Bool == true
        egmNativeSupported = status["egmNativePlugin"] as? Bool == true && ["codex", "claude"].contains(actual)
        egmBundled = actual == "ensemble" && status["egmBundled"] as? Bool == true
        supportsImages = status["images"] as? Bool ?? (actual == "codex")
        supportsVideoAttachments = status["mediaAttachments"] as? Bool == true
        supportsFileAttachments = status["fileAttachments"] as? Bool == true
        supportsVoiceConversationContext = status["voiceConversationContext"] as? Bool == true
        supportsAgentVoiceCapabilities = status["agentVoiceCapabilities"] as? Bool == true
        supportsAutomaticMenuReceipts = status["automaticMenuReceipts"] as? Bool == true
        supportsThreadManagement = status["threadManagement"] as? Bool == true
        supportsWorkspaceTrash = status["workspaceTrash"] as? Bool == true
        supportsWorkspaceImport = status["workspaceImport"] as? Bool == true
        confirmedIntegrations = status["confirmedIntegrations"] as? Bool == true
        hermesProvidersSupported = actual == "hermes" && status["hermesProviders"] as? Bool == true
        claudeAPIKeySupported = actual == "claude" && status["claudeAPIKeyAuth"] as? Bool == true
        claudeAPIKeyConfigured = actual == "claude" && status["claudeAPIKeyConfigured"] as? Bool == true
        if actual == "claude" {
            let capability = try? await call("claude/auth/loginCapabilities", allowWakeRetry: false)
            try Task.checkCancellation()
            claudeAccountLoginSupported = capability?["accountLogin"] as? Bool == true
        } else { claudeAccountLoginSupported = false }
        if requireClaudeAccount && actual == "claude" { return false }
        guard status["loggedIn"] as? Bool == true else { return false }
        LiveWork.clear(prefix: "gateway.")
        connectionID = UUID()
        windows = []
        limitsLoading = false
        limitsUpdated = nil
        limitsError = nil
        supportsLimits = status["quotas"] as? Bool == true
        supportsPluginCatalog = status["pluginCatalog"] as? Bool == true
        email = status["email"] as? String ?? ""
        plan = status["plan"] as? String ?? ""
        supportsXtool = status["xtool"] as? Bool == true
        automaticXtool = status["automaticXtool"] as? Bool == true
        integrationActivationSupported = status["integrationActivation"] as? Bool == true
        integrationIsolationSupported = status["integrationIsolation"] as? Bool == true
        xtoolEnabled = status["xtoolEnabled"] as? Bool == true
        supportsToolSetup = status["toolSetup"] as? Bool == true
        supportsXtoolImport = status["xtoolImport"] as? Bool == true
        supportsXtoolPhasedSetup = status["xtoolPhasedSetup"] as? Bool == true
        supportsXtoolBackgroundImport = status["xtoolBackgroundImport"] as? Bool == true
        projectsEnabled = status["projects"] as? Bool == true
        projectLayoutVersion = status["projectLayout"] as? Int ?? 0
        workspaceToolsSupported = status["workspaceTools"] as? Bool == true
        fullServerBrowsingSupported = status["fullServerBrowsing"] as? Bool == true
        serverBrowsingRequiresUpgrade = status["fullServerBrowsing"] == nil
        terminalToolsSupported = workspaceToolsSupported || status["terminalProtocol"] as? Int == 2
        cwd = status["cwd"] as? String ?? ""
        providersSupported = status["modelProviders"] as? Bool == true
        if providersSupported { applyProvider(try await call("provider/status")) }
        else { providerID = engineID == "codex" ? "chatgpt" : engineID; customProviders = []; multiProviderSupported = false; catalogByProvider = [:] }
        try await loadModels()
        code = ""
        ready = true
        return true
    }

    func loginClaudeAPIKey(_ raw: String, refresh: Bool = true) async throws {
        guard expectedEngine == "claude", engineID == "claude" else { throw GatewayError("This operation requires Claude Code") }
        let receiptScope = nativeAuthScope
        let receiptProfile = profileScope
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-ant-api"), key.count <= 522 else {
            throw GatewayError(CatalogLanguage.text("Введите API-ключ Anthropic", "Enter an Anthropic API key", "Введіть API-ключ Anthropic"))
        }
        // Capability check before sending the key, so older or mismatched
        // servers never receive secrets they cannot handle.
        let capability: CodexJSON
        do { capability = try await call("claude/auth/status") }
        catch {
            throw GatewayError(CatalogLanguage.text("Обновите сервер Claude Code для входа по API.", "Update the Claude Code server to sign in with an API key.", "Оновіть сервер Claude Code для входу за API."))
        }
        guard capability["configured"] is Bool else { throw GatewayError("Update the Claude Code server.") }
        guard nativeAuthScope == receiptScope, !Task.isCancelled else { throw CancellationError() }
        let result = try await call("claude/auth/apiKey", ["key": key, "confirmed": true], allowWakeRetry: false)
        guard result["configured"] as? Bool == true else { throw GatewayError("Claude API authentication was not confirmed") }
        guard nativeAuthScope == receiptScope, !Task.isCancelled else { throw CancellationError() }
        claudeAPIKeySupported = true; claudeAPIKeyConfigured = true; suppressClaudeKeyRestore = false
        if !receiptProfile.isEmpty {
            _ = ProviderKeyVault.save(scope: receiptProfile, record: .init(id: "claude-api", name: "Anthropic", baseURL: "https://api.anthropic.com", models: ["default"], key: key, runtime: "anthropic_messages"))
        }
        if refresh {
            guard try await check() else { throw GatewayError("Claude API authentication was not confirmed") }
        }
    }

    func removeClaudeAPIKey(refresh: Bool = true) async throws {
        guard engineID == "claude", claudeAPIKeySupported else { throw GatewayError("Update the Claude Code server.") }
        let receiptScope = nativeAuthScope
        let receiptProfile = profileScope
        let result = try await call("claude/auth/removeAPIKey", ["confirmed": true], allowWakeRetry: false)
        guard result["configured"] as? Bool == false else { throw GatewayError("Claude API key removal was not confirmed") }
        guard nativeAuthScope == receiptScope, !Task.isCancelled else { throw CancellationError() }
        claudeAPIKeyConfigured = false
        if !receiptProfile.isEmpty || diagnosticsProfileID != nil {
            ProviderKeyVault.remove(scope: receiptProfile, id: "claude-api")
        }
        ready = false
        if refresh { _ = try await check() }
    }

    private func applyHermesProviderStatus(_ result: CodexJSON) {
        let rows = result["providers"] as? [CodexJSON] ?? []
        if !NSArray(array: hermesProviders).isEqual(NSArray(array: rows)) { hermesProviders = rows }
        let multiple = result["multipleModels"] as? Bool == true
        if hermesMultipleModelsSupported != multiple { hermesMultipleModelsSupported = multiple }
    }

    func loadHermesProviders() async throws {
        guard hermesProvidersSupported else { return }
        let result = try await call("hermes/provider/status")
        applyHermesProviderStatus(result)
    }

    func saveHermesProvider(id: String?, name: String, model: String, models: [String]? = nil, baseURL: String, key: String, apiMode: String, activate: Bool = true, refreshModels: Bool = true, expectedScope: String? = nil) async throws {
        if let expectedScope { guard isNetworkActive, nativeAuthScope == expectedScope, !Task.isCancelled else { throw CancellationError() } }
        guard hermesProvidersSupported else { throw GatewayError("Update the Hermes server.") }
        let requested = models ?? [model]
        guard requested.count <= 1 || hermesMultipleModelsSupported else { throw GatewayError("Update the Hermes server for multiple models.") }
        var parameters: CodexJSON = ["id": id ?? "new", "name": name, "model": model,
            "baseURL": baseURL, "key": key, "apiMode": apiMode, "activate": activate]
        if hermesMultipleModelsSupported { parameters["models"] = requested }
        let result = try await call("hermes/provider/save", parameters, allowWakeRetry: expectedScope == nil)
        if let expectedScope { guard isNetworkActive, nativeAuthScope == expectedScope, !Task.isCancelled else { throw CancellationError() } }
        applyHermesProviderStatus(result)
        if let savedID = result["savedID"] as? String,
           let row = hermesProviders.first(where: { ($0["id"] as? String) == savedID }),
           let endpoint = row["baseURL"] as? String {
            let saved = ProviderKeyVault.records(scope: profileScope).first { $0.id == savedID && $0.baseURL == endpoint }
            let retainedKey = key.isEmpty ? (saved?.key ?? "") : key
            let confirmedModels = row["models"] as? [String] ?? [row["model"] as? String ?? model]
            if !retainedKey.isEmpty {
                ProviderKeyVault.save(scope: profileScope, record: .init(id: savedID, name: name, baseURL: endpoint, models: confirmedModels, key: retainedKey, runtime: apiMode))
            }
        }
        if refreshModels { try await loadModels(); if activate { selectActiveHermesModel() } }
    }

    func selectHermesProvider(_ id: String) async throws {
        let result = try await call("hermes/provider/select", ["id": id])
        applyHermesProviderStatus(result)
        try await loadModels()
        selectActiveHermesModel()
    }

    func deleteHermesProvider(_ id: String) async throws {
        let result = try await call("hermes/provider/delete", ["id": id])
        applyHermesProviderStatus(result)
        ProviderKeyVault.remove(scope: profileScope, id: id)
        try await loadModels()
    }

    private func selectActiveHermesModel() {
        guard let row = hermesProviders.first(where: { ($0["active"] as? Bool) == true }),
              let id = row["id"] as? String, let name = row["model"] as? String else { return }
        let candidates = [id + "/" + name, "custom:" + id + "/" + name]
        if let target = candidates.first(where: { visibleIDs.contains($0) }) { select(target); return }
        // A user may enter the short name (e.g. gpt-oss-20b). Match only an
        // unambiguous model actually advertised for this endpoint.
        let matches = visibleIDs.filter { value in
            (value.hasPrefix(id + "/") || value.hasPrefix("custom:" + id + "/")) && value.hasSuffix("/" + name)
        }
        if matches.count == 1, let target = matches.first { select(target) }
    }

    private func applyProvider(_ data: CodexJSON) {
        let multiple = data["multiProvider"] as? Bool == true
        if multiProviderSupported != multiple { multiProviderSupported = multiple }
        if multiProviderSupported {
            let providers = data["providers"] as? [CodexJSON] ?? []
            if !NSArray(array: customProviders).isEqual(NSArray(array: providers)) { customProviders = providers }
            if !providerIDs.contains(providerID) { providerID = "chatgpt"; currentThreadID = "" }
        } else {
            var custom = data["custom"] as? CodexJSON
            custom?["id"] = "custom"
            let providers = custom.map { [$0] } ?? []
            if !NSArray(array: customProviders).isEqual(NSArray(array: providers)) { customProviders = providers }
            if !catalogByProvider.isEmpty { catalogByProvider = [:] }
            let active = data["active"] as? String ?? "chatgpt"
            if providerID != active { providerID = active }
        }
    }
    func saveProvider(id: String? = nil, name: String, model: String, baseURL: String, key: String, refreshModels: Bool = true, expectedScope: String? = nil) async throws {
        if let expectedScope { guard isNetworkActive, nativeAuthScope == expectedScope, multiProviderSupported, !Task.isCancelled else { throw CancellationError() } }
        var params: CodexJSON = ["name":name,"model":model,"baseURL":baseURL,"key":key]
        if multiProviderSupported { params["id"] = id ?? "new" }
        let result = try await call("provider/save", params, allowWakeRetry: expectedScope == nil)
        if let expectedScope { guard isNetworkActive, nativeAuthScope == expectedScope, !Task.isCancelled else { throw CancellationError() } }
        applyProvider(result)
        if !key.isEmpty, let match = customProviders.first(where: {
            ($0["name"] as? String) == name && ($0["model"] as? String) == model &&
            ($0["baseURL"] as? String) == baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }), let savedID = match["id"] as? String, let endpoint = match["baseURL"] as? String {
            ProviderKeyVault.save(scope: profileScope, record: .init(id: savedID, name: name, baseURL: endpoint, models: [model], key: key))
        }
        if refreshModels { try await loadModels() }
    }
    func deleteProvider(id: String? = nil) async throws {
        let deletedID = id ?? (multiProviderSupported ? providerID : "custom")
        let params: CodexJSON = multiProviderSupported ? ["id": deletedID] : [:]
        applyProvider(try await call("provider/delete", params))
        ProviderKeyVault.remove(scope: profileScope, id: deletedID)
        try await loadModels()
    }
    func chooseProvider(_ id: String) async throws {
        if multiProviderSupported {
            guard catalogByProvider[id] != nil else { return }
            switchProviderLocally(id)
            UserDefaults.standard.set(id, forKey: lastProviderKey)
            return
        }
        applyProvider(try await call("provider/select", ["id":id]))
        try await loadModels()
    }
    func loadModels() async throws {
        if multiProviderSupported {
            // Only the subscribed provider needs discovery; custom model IDs
            // are declared by their server-owned profile. No key leaves gateway.
            var catalogs: [String: [CodexJSON]] = [:]
            let oldProvider = providerID
            do { catalogs["chatgpt"] = try await fetchModels(provider: "chatgpt") }
            catch {
                if Task.isCancelled { throw error }
                // The custom API remains usable if subscription discovery is down.
                catalogs["chatgpt"] = catalogByProvider["chatgpt"] ?? []
                if customProviders.isEmpty { throw error }
            }
            for profile in customProviders {
                if let id = profile["id"] as? String, let model = profile["model"] as? String {
                    catalogs[id] = [["model":model,"displayName":model,"supportedReasoningEfforts":[String]()]]
                }
            }
            if !NSDictionary(dictionary: catalogByProvider).isEqual(NSDictionary(dictionary: catalogs)) { catalogByProvider = catalogs }
            let preferred = currentThreadID.isEmpty ? savedProviderID : oldProvider
            let target = catalogs[preferred] != nil ? preferred : "chatgpt"
            switchProviderLocally(target)
            // Leave empty catalogs visible; the user can add/select another
            // provider's model without being locked out of the app.
            return
        }
        if hermesProvidersSupported { try await loadHermesProviders() }
        let fetched = try await fetchModels(provider: nil)
        // Compatibility with a previously installed gateway: its full model
        // inventory is not permission to select unconfigured endpoint models.
        if engineID == "hermes" && hermesProvidersSupported {
            let scopedModels = fetched.filter { item in
                guard let id = item["model"] as? String else { return false }
                for row in hermesProviders {
                    guard let providerID = row["id"] as? String else { continue }
                    let prefixes = [providerID + "/", "custom:" + providerID + "/"]
                    guard let prefix = prefixes.first(where: { id.hasPrefix($0) }) else { continue }
                    let modelID = String(id.dropFirst(prefix.count))
                    let explicit = row["models"] as? [String] ?? [row["model"] as? String ?? ""]
                    return explicit.contains(modelID) || (
                        URL(string: row["baseURL"] as? String ?? "")?.host == "api.groq.com" &&
                        ["openai/gpt-oss-20b", "openai/gpt-oss-120b"].contains(modelID) &&
                        explicit.contains(String(modelID.dropFirst("openai/".count)))
                    )
                }
                return id.range(of: #"^(custom:)?openedchat-[0-9a-f]{32}/"#, options: .regularExpression) == nil
            }
            if !NSArray(array: models).isEqual(NSArray(array: scopedModels)) { models = scopedModels }
        } else if !NSArray(array: models).isEqual(NSArray(array: fetched)) {
            models = fetched
        }
        let scope = modelScope
        if loadedModelScope != scope {
            currentThreadID = ""
            loadedModelScope = scope
            let hidden = Set(UserDefaults.standard.stringArray(forKey: preferenceKey + ".hidden") ?? [])
            if hiddenModelIDs != hidden { hiddenModelIDs = hidden }
            lastUsedChoice = savedChoice(".lastUsed") ?? savedChoice(".defaults") ?? CodexModelChoice()
        }
        guard !models.isEmpty else {
            if !model.isEmpty { model = "" }
            if !effort.isEmpty { effort = "" }
            if fast { fast = false }
            if engineID == "hermes" { return } // Provider configuration must remain reachable.
            throw GatewayError("Сервер не вернул доступных моделей")
        }
        applyChoice(threadChoice)
    }
    private func fetchModels(provider: String?) async throws -> [CodexJSON] {
        var catalog: [CodexJSON] = []
        var cursor: String?
        for _ in 0..<10 {
            var params: CodexJSON = ["limit":100]
            if let provider { params["openedProvider"] = provider }
            if let cursor { params["cursor"] = cursor }
            let result = try await call("model/list", params)
            catalog += result["data"] as? [CodexJSON] ?? []
            guard let next = result["nextCursor"] as? String, next != cursor else { break }
            cursor = next
        }
        return catalog.filter { item in
            guard let name = item["model"] as? String else { return false }
            if engineID == "hermes" && name == "hermes-agent" { return false }
            return engineID != "codex" || (provider ?? providerID) != "chatgpt" || name.lowercased().hasPrefix("gpt-")
        }
    }
    var supportsFast: Bool {
        guard providerID == "chatgpt" || engineID == "hermes" else { return false }
        return (selected["additionalSpeedTiers"] as? [String] ?? []).contains("fast")
            || (selected["serviceTiers"] as? [CodexJSON] ?? []).contains { ($0["id"] as? String) == "fast" }
    }

    var selected: CodexJSON { models.first { $0["model"] as? String == model } ?? [:] }
    func modelTitle(_ id: String) -> String {
        guard engineID == "hermes" else { return id }
        let title = models.first { ($0["model"] as? String) == id }?["displayName"] as? String ?? id
        return hermesDisplayTitle(title, id: id)
    }

    private func hermesDisplayTitle(_ title: String, id: String) -> String {
        // Sanitize display from older Hermes bridges too. Keep the full ID for RPC.
        if let provider = id.split(separator: "/", maxSplits: 1).first {
            let suffix = " · " + String(provider)
            if title.hasSuffix(suffix) { return String(title.dropLast(suffix.count)) }
        }
        if let range = title.range(of: #" · (custom:)?openedchat-[0-9a-f]{32}$"#, options: .regularExpression) {
            return String(title[..<range.lowerBound])
        }
        if let range = title.range(of: #"^(custom:)?openedchat-[0-9a-f]{32}/"#, options: .regularExpression) {
            return String(title[range.upperBound...])
        }
        return title
    }

    // One projection for both the settings catalogue and the OpenCode-style
    // native chat menu. UUIDs and wire IDs are identifiers, not display text.
    private func hermesProviderIdentity(_ item: CodexJSON) -> ProviderInfo {
        let id = item["model"] as? String ?? ""
        let native = hermesProviders.first { row in
            guard let providerID = row["id"] as? String else { return false }
            return id.hasPrefix(providerID + "/") || id.hasPrefix("custom:" + providerID + "/")
        }
        if let nativeID = native?["id"] as? String {
            return ProviderInfo(id: nativeID, name: native?["name"] as? String ?? "API")
        }
        let group = item["openedProviderID"] as? String ?? "hermes-models"
        let rawName = item["openedProviderName"] as? String ?? L10n.text("Модели")
        let name = rawName.range(of: #"^(custom:)?openedchat-[0-9a-f]{32}$"#, options: .regularExpression) != nil ? "API" : rawName
        return ProviderInfo(id: group, name: name)
    }
    var hermesCatalogModels: [ModelInfo] {
        guard engineID == "hermes" else { return [] }
        var seen = Set<String>()
        return models.compactMap { item in
            guard let id = item["model"] as? String, id != "hermes-agent", seen.insert(id).inserted else { return nil }
            let provider = hermesProviderIdentity(item)
            let name = hermesDisplayTitle(item["displayName"] as? String ?? id, id: id)
            return ModelInfo(id: id, modelID: name, providerID: provider.id, name: name,
                             enabled: !hiddenModelIDs.contains(id), status: nil, variants: nil, experimental: nil, limit: nil)
        }
    }
    var hermesCatalogProviders: [ProviderInfo] {
        guard engineID == "hermes" else { return [] }
        var result: [String: ProviderInfo] = [:]
        for row in hermesProviders {
            guard let id = row["id"] as? String else { continue }
            result[id] = ProviderInfo(id: id, name: row["name"] as? String ?? "API")
        }
        for item in models {
            let provider = hermesProviderIdentity(item)
            result[provider.id] = provider
        }
        return result.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    func setHermesProviderVisible(_ id: String, _ visible: Bool) {
        let ids = Set(hermesCatalogModels.filter { $0.providerID == id }.map(\.id))
        guard !ids.isEmpty else { return }
        if visible { hiddenModelIDs.subtract(ids) } else { hiddenModelIDs.formUnion(ids) }
        UserDefaults.standard.set(Array(hiddenModelIDs).sorted(), forKey: preferenceKey + ".hidden")
        applyChoice(threadChoice)
    }
    var levels: [String] {
        (selected["supportedReasoningEfforts"] as? [CodexJSON] ?? []).compactMap { $0["reasoningEffort"] as? String }
    }
    func select(_ id: String) {
        guard visibleIDs.contains(id) else { applyChoice(choice); return }
        if id == model { return }
        let remembered = savedModelChoices.first { $0.model == id }
        applyChoice(remembered ?? (id == lastUsedChoice.model ? lastUsedChoice : CodexModelChoice(model: id)))
        persistSelection(choice)
    }

    func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch { self.error = L10n.error(error) }
        }
    }
}
