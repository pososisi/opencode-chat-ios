import Foundation

/// Only fixed service/state values are stored or transmitted. Never include
/// account IDs, repository names, credentials, settings text or server paths.
struct OpenedMenuReceipt: Codable, Equatable {
    enum State: String, Codable {
        case configured, enabled, verified, disabled, unverified, canceled, unsupported, installed, reviewed
        case notConfigured = "not-configured"
    }

    let service: String
    let state: State
    var plugin: String? = nil

    static let allowedServices = Set(OpenedMenuRequest.services + OpenedMenuRequest.settings + ["github-bind", "codemagic-bind"])
    var valid: Bool {
        Self.allowedServices.contains(service) && (plugin == nil || ((service == "plugins" && OpenedMenuRequest.validPluginSlug(plugin ?? "")) || (service == "cli-hub" && CLIHubCatalog.tool(plugin ?? "")?.canInstall == true)))
    }
    var payload: [String: String] {
        var output = ["service": service, "state": state.rawValue]
        if let plugin { output["plugin"] = plugin }
        return output
    }

    /// Only affirmative checked state (including a deliberate disable) can
    /// initiate a notification. Opening an aggregate menu, cancellation or
    /// a failed status check does not spend a model turn.
    var canNotifyAutomatically: Bool {
        valid && [.configured, .enabled, .verified, .disabled, .notConfigured, .installed].contains(state)
    }

    var notificationText: String {
        "Opened Chat owner settings result: " + service + (plugin.map { " (" + $0 + ")" } ?? "") +
        " = " + state.rawValue + ". This is an informational observation, not new permission to execute tools or spend money. Recheck actual availability if needed and acknowledge or continue only the already authorized request."
    }

    static func afterDismissal(before: State?, after: State) -> State {
        if before == .notConfigured && after == .notConfigured { return .canceled }
        return after
    }
}

/// Bounded, connection-isolated, per-conversation memory. Scope is a local
/// hash; it is never sent to an agent. No inference or turn is started here.
@MainActor
enum OpenedMenuReceiptStore {
    private struct Conversation: Codable {
        var updated: Date
        var receipts: [OpenedMenuReceipt]
    }
    private static let key = "opened.menu.receipts.v1"

    private static func load() -> [String: Conversation] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: Conversation].self, from: data)) ?? [:]
    }

    static func record(_ receipt: OpenedMenuReceipt, scope: String, session: String) {
        guard receipt.valid, !scope.isEmpty, !session.isEmpty, session.utf8.count <= 512 else { return }
        var all = load()
        let identity = scope + "|" + session
        var previous = all[identity]?.receipts ?? []
        previous.removeAll { ($0.service == receipt.service && $0.plugin == receipt.plugin) || !$0.valid }
        previous.append(receipt)
        all[identity] = Conversation(updated: Date(), receipts: Array(previous.suffix(40)))
        if all.count > 120 {
            let keep = Set(all.sorted { $0.value.updated > $1.value.updated }.prefix(120).map(\.key))
            all = all.filter { keep.contains($0.key) }
        }
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func receipts(scope: String, session: String) -> [OpenedMenuReceipt] {
        guard !scope.isEmpty, !session.isEmpty else { return [] }
        return (load()[scope + "|" + session]?.receipts ?? []).filter(\.valid)
    }

    static func instruction(scope: String, session: String) -> String? {
        let receipts = receipts(scope: scope, session: session)
        guard !receipts.isEmpty else { return nil }
        let lines = receipts.map { "- " + $0.service + ($0.plugin.map { " (" + $0 + ")" } ?? "") + ": " + $0.state.rawValue }.joined(separator: "\n")
        return """
        Opened Chat integration status receipts, observed when the owner closed settings or confirmed a project association. These are historical observations, not current guarantees. Configured/enabled does not prove live API connectivity; verified indicates an actual access/readiness check; canceled is an unchanged unconfigured setting; reviewed only indicates a menu was reviewed. Never assume a secret, build, or tool result from these receipts. Recheck if needed.
        \(lines)
        """
    }
}


/// Internal status turns are hidden only by exact scoped admission identity,
/// never by their text. IDs are retained across restarts, independent of the
/// bounded historical receipt catalogue.
@MainActor
enum OpenedHiddenReceiptTurns {
    private static var cache: [String: Set<String>] = [:]
    private static func key(scope: String, session: String) -> String {
        // Scope is already a local auth hash. Avoid encoding delimiter collisions.
        "opened.menu.hidden.v1." + String(scope.utf8.count) + "." + scope + "." + session
    }

    static func ids(scope: String, session: String) -> Set<String> {
        guard !scope.isEmpty, !session.isEmpty else { return [] }
        let slot = key(scope: scope, session: session)
        if let saved = cache[slot] { return saved }
        let saved = Set(UserDefaults.standard.stringArray(forKey: slot) ?? [])
        cache[slot] = saved
        return saved
    }

    static func record(_ id: String, scope: String, session: String) {
        guard !scope.isEmpty, !session.isEmpty, !id.isEmpty, id.utf8.count <= 512 else { return }
        let slot = key(scope: scope, session: session)
        var saved = ids(scope: scope, session: session)
        guard saved.insert(id).inserted else { return }
        cache[slot] = saved
        UserDefaults.standard.set(Array(saved), forKey: slot)
    }

    private static func noticeKey(scope: String, session: String, source: String, receipt: OpenedMenuReceipt) -> String {
        let identity = [scope, session, source, receipt.service, receipt.plugin ?? ""]
        return "opened.menu.attempt.v1." + identity.map { String($0.utf8.count) + ":" + $0 }.joined()
    }

    static func wasAttempted(_ receipt: OpenedMenuReceipt, scope: String, session: String, source: String) -> Bool {
        UserDefaults.standard.string(forKey: noticeKey(scope: scope, session: session, source: source, receipt: receipt)) == receipt.state.rawValue
    }

    static func markAttempted(_ receipt: OpenedMenuReceipt, scope: String, session: String, source: String) {
        guard receipt.canNotifyAutomatically, !scope.isEmpty, !session.isEmpty,
              !source.isEmpty, source.utf8.count <= 512 else { return }
        UserDefaults.standard.set(receipt.state.rawValue, forKey: noticeKey(scope: scope, session: session, source: source, receipt: receipt))
    }

    static func openCodeID(now: Date = Date(), nonce: UUID = UUID()) -> String {
        let milliseconds = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        let sortable = (milliseconds &* 4096) & 0xffffffffffff
        return "msg_" + String(format: "%012llx", sortable)
            + nonce.uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(14)
    }
}

/// An explicit owner operation can wait for an in-flight turn to finish.
/// Never persist an unsent job for surprise execution after app relaunch.
struct OpenedPendingReceipt: Equatable {
    let receipt: OpenedMenuReceipt
    let scope: String
    let session: String
    let viewScope: String
    let profile: UUID
    /// A card has a durable identity; a direct credential mutation has none
    /// because each owner-confirmed mutation is a distinct action.
    var sourceID: String? = nil

    @MainActor
    var alreadyAttempted: Bool {
        guard let sourceID else { return false }
        return OpenedHiddenReceiptTurns.wasAttempted(receipt, scope: scope, session: session, source: sourceID)
    }

    /// Called synchronously at the actual transport submission boundary only.
    /// An unsent in-memory queue may be discarded on leaving the chat without
    /// consuming its durable deduplication slot. An ambiguous submission is
    /// never replayed automatically, even if no transport receipt arrived.
    @MainActor
    func beginSubmission() -> Bool {
        guard receipt.canNotifyAutomatically, !scope.isEmpty, !session.isEmpty else { return false }
        guard let sourceID else { return true }
        guard !sourceID.isEmpty, sourceID.utf8.count <= 512, !alreadyAttempted else { return false }
        OpenedHiddenReceiptTurns.markAttempted(receipt, scope: scope, session: session, source: sourceID)
        return true
    }
}
