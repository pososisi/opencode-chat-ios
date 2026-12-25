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
