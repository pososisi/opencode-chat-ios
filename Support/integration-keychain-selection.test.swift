// Compile with the actual SharedIntegrationCredentials enum extracted from
// KeychainStore.swift. An in-memory substitute avoids iOS Security.framework
// and tests only credential selection/routing, not Apple's Keychain storage.
import Foundation

enum KeychainStore {
    private static var values: [String: String] = [:]
    private static var failSave = false

    @discardableResult static func save(_ value: String, for key: String) -> Bool {
        if failSave { return false }
        values[key] = value
        return true
    }
    static func read(_ key: String) -> String? { values[key] }
    static func delete(_ key: String) { values[key] = nil }
    static func rejectWrites(_ reject: Bool) { failSave = reject }
}
enum JuiceCredentials { static let keychainKey = "juice.api.key" }
struct GatewayError: Error { init(_ message: String) {} }

@main struct Check {
    static func main() throws {
        // Same integration, different profiles, different keys.
        try SharedIntegrationCredentials.saveConfirmed("one", name: "steel", scope: "engine-one")
        try SharedIntegrationCredentials.saveConfirmed("two", name: "steel", scope: "engine-two")
        precondition(SharedIntegrationCredentials.selectable("steel", sourceScope: "engine-one")?.key == "one")
        precondition(SharedIntegrationCredentials.selectable("steel", sourceScope: "engine-two")?.key == "two")
        precondition(SharedIntegrationCredentials.selectable("steel")?.key == "two")
        precondition(SharedIntegrationCredentials.selectable("steel", sourceScope: "missing") == nil)
        precondition(SharedIntegrationCredentials.selectable("brave", sourceScope: "engine-one") == nil)
        precondition(SharedIntegrationCredentials.selectable("brave") == nil)
        precondition(SharedIntegrationCredentials.selectable("unknown") == nil)
        // A disconnect stays recorded; explicit selection doesn't alter it.
        SharedIntegrationCredentials.setSyncSuppressed(true, name: "steel", scope: "engine-one")
        _ = SharedIntegrationCredentials.selectable("steel", sourceScope: "engine-two")
        precondition(SharedIntegrationCredentials.isSyncSuppressed("steel", scope: "engine-one"))
        // Cloudflare key/Account ID must be selected as an exact pair.
        try SharedIntegrationCredentials.saveConfirmed("token-A", name: "cloudflare", scope: "engine-one", account: "a")
        try SharedIntegrationCredentials.saveConfirmed("token-B", name: "cloudflare", scope: "engine-two", account: "b")
        let first = SharedIntegrationCredentials.selectable("cloudflare", sourceScope: "engine-one")
        precondition(first?.key == "token-A" && first?.account == "a")
        let second = SharedIntegrationCredentials.selectable("cloudflare", sourceScope: "engine-two")
        precondition(second?.key == "token-B" && second?.account == "b")
        precondition(SharedIntegrationCredentials.selectable("cloudflare")?.account == "b")
        try SharedIntegrationCredentials.saveBackup("unpaired", name: "cloudflare", scope: "engine-three", updateSharedDefault: false)
        precondition(SharedIntegrationCredentials.selectable("cloudflare", sourceScope: "engine-three")?.account == nil)
        try SharedIntegrationCredentials.saveConfirmed("token-C", name: "cloudflare", scope: "engine-three")
        precondition(SharedIntegrationCredentials.selectable("cloudflare")?.key == "token-C")
        precondition(SharedIntegrationCredentials.selectable("cloudflare")?.account == nil)
        // A backup snapshot must not overwrite another live profile/default.
        try SharedIntegrationCredentials.saveBackup("snapshot", name: "steel", scope: "backup-id", updateSharedDefault: false)
        precondition(SharedIntegrationCredentials.selectable("steel")?.key == "two")
        KeychainStore.rejectWrites(true)
        do {
            try SharedIntegrationCredentials.saveConfirmed("bad", name: "steel", scope: "missing")
            preconditionFailure("A failed keychain save must throw")
        } catch { }
        precondition(SharedIntegrationCredentials.selectable("steel", sourceScope: "missing") == nil)
        print("Same-service cross-engine selection and exact paired credentials passed.")
    }
}
