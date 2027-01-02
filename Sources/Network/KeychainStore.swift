import Foundation
import Security

/// Only this application's generic-password namespace. App Attest identifiers
/// remain device-bound; they cannot restore a Secure Enclave attestation.
enum KeychainStore {
    private static let service = "com.openedchat.ios"

    private static func query(_ key: String, sync: Any) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key,
         kSecAttrSynchronizable as String: sync]
    }

    private static func data(_ key: String, sync: Bool) -> Data? {
        var attributes = query(key, sync: sync)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func portable(_ key: String) -> Bool {
        !key.hasPrefix("codex.attest.") && key != "github.oauth.credentials.session" && !key.hasPrefix("xtool.background.ticket.") && key != "opened.voicestudio.credentials.configuration"
    }

    @discardableResult
    static func save(_ value: String, for key: String) -> Bool {
        let sync = portable(key)
        let bytes = Data(value.utf8)
        let match = query(key, sync: sync)
        var status = SecItemUpdate(match as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = match
            attributes[kSecValueData as String] = bytes
            attributes[kSecAttrAccessible as String] = sync ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { return false }
        // Only remove the legacy copy once the replacement is readable.
        if sync, data(key, sync: true) == bytes {
            SecItemDelete(query(key, sync: false) as CFDictionary)
        }
        return true
    }

    static func read(_ key: String) -> String? {
        if portable(key), let bytes = data(key, sync: true) { return String(data: bytes, encoding: .utf8) }
        guard let bytes = data(key, sync: false), let value = String(data: bytes, encoding: .utf8) else { return nil }
        if portable(key) { _ = save(value, for: key) }
        return value
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key, sync: kSecAttrSynchronizableAny) as CFDictionary)
    }

    /// In-memory redaction set used only by the owner's explicit MEGA backup.
    /// None of these values are returned to the UI, server, log or archive.
    static func backupRedactionValues() -> Set<String> {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        var values = Set<String>()
        func add(_ text: String) { if text.count >= 4 { values.insert(text) } }
        func fields(_ object: Any) {
            if let map = object as? [String: Any] {
                for (name, value) in map {
                    if ["key", "secret", "token", "password", "address", "refreshtoken", "refresh_token", "accesstoken", "access_token"].contains(name.lowercased()), let value = value as? String { add(value) }
                    else { fields(value) }
                }
            } else if let array = object as? [Any] { array.forEach(fields) }
        }
        for item in items {
            guard let name = item[kSecAttrAccount as String] as? String, (portable(name) || name == "github.oauth.credentials.session" || name.hasPrefix("xtool.background.ticket.") || name == "opened.voicestudio.credentials.configuration"), let value = read(name) else { continue }
            if name.contains(".credentials.") || name.contains("provider.vault.") || name.contains("local.api.profiles") || name.contains("agent.keys.") || name.hasPrefix("opened.backup.integration.") {
                if let object = try? JSONSerialization.jsonObject(with: Data(value.utf8)) { fields(object) }
            } else if name.hasSuffix(".key") || name.hasSuffix(".token") || name.hasSuffix(".password") || name.hasPrefix("xtool.background.ticket.") ||
                        name.hasPrefix("opened.shared.integration.") && !name.hasSuffix(".account") {
                add(value)
            }
        }
        return values
    }

    /// Migrate only entries from our own namespace. Count local success, not
    /// remote iCloud delivery (iOS provides no per-item cloud receipt).
    static func migratePortableItems() throws -> Int {
        let match: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var result: AnyObject?
        let status = SecItemCopyMatching(match as CFDictionary, &result)
        if status == errSecItemNotFound { return 0 }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            throw GatewayError("Keychain is unavailable. Unlock your iPhone and try again.")
        }
        let names = Set(items.compactMap { $0[kSecAttrAccount as String] as? String }).filter(portable)
        for name in names {
            guard let value = read(name), save(value, for: name) else {
                throw GatewayError("Some Keychain items could not be saved.")
            }
        }
        return names.count
    }
}

/// Fixed service identifiers only. Shared keys may be copied to the selected,
/// already connected server; explicit disconnections remain respected.
enum SharedIntegrationCredentials {
    static let allowed: Set<String> = ["exa","juice","cloudflare","openai","brave","tavily","perplexity","firecrawl","steel","stability","recraft","gemini","openrouter-images"]
    private static func suppressionSlot(_ name: String, scope: String) -> String {
        "opened.sync.disabled." + scope + "." + name
    }
    static func isSyncSuppressed(_ name: String, scope: String) -> Bool {
        allowed.contains(name) && KeychainStore.read(suppressionSlot(name, scope: scope)) == "1"
    }
    static func setSyncSuppressed(_ suppressed: Bool, name: String, scope: String) {
        guard allowed.contains(name) else { return }
        if suppressed { KeychainStore.save("1", for: suppressionSlot(name, scope: scope)) }
        else { KeychainStore.delete(suppressionSlot(name, scope: scope)) }
    }
    private static func slot(_ name: String) -> String { "opened.shared.integration." + name }
    static func save(_ key: String, name: String, account: String? = nil) {
        guard allowed.contains(name), !key.isEmpty else { return }
        guard KeychainStore.save(key, for: slot(name)) else { return }
        if let account, !account.isEmpty {
            if !KeychainStore.save(account, for: slot(name) + ".account"), name == "cloudflare" {
                KeychainStore.delete(slot(name) + ".account")
            }
        } else if name == "cloudflare" {
            // A newly stored token must not reuse the preceding token's ID.
            KeychainStore.delete(slot(name) + ".account")
        }
    }
    /// A successful connection is captured immediately, not only on the next
    /// cloud backup. Keep the profile's actual key distinct from the shared
    /// most recently saved default.
    static func saveConfirmed(_ key: String, name: String, scope: String, account: String? = nil) throws {
        guard allowed.contains(name), !key.isEmpty else { return }
        try saveBackup(key, name: name, scope: scope, account: account, updateSharedDefault: false)
        save(key, name: name, account: account)
    }
    /// Exact reads for a user-selected source. Never fall back to a different
    /// server's default when the selected profile has no credential.
    struct Selection {
        let key: String
        let account: String?
    }
    static func selectable(_ name: String, sourceScope: String? = nil) -> Selection? {
        guard allowed.contains(name) else { return nil }
        if let sourceScope {
            guard let item = backup(name, scope: sourceScope), !item.key.isEmpty else { return nil }
            return Selection(key: item.key, account: item.account)
        }
        guard let secret = key(name), !secret.isEmpty else { return nil }
        // A legacy account ID belongs to the legacy direct token; do
        // not silently attach it to a newer shared token.
        let pairedAccount = name == "cloudflare"
            ? ((KeychainStore.read(slot(name))?.isEmpty == false) ? account(name) : KeychainStore.read("cloudflare.account.id"))
            : nil
        return Selection(key: secret, account: pairedAccount)
    }
    private struct BackupEntry: Codable { let key: String; let account: String? }
    private static func backupSlot(_ name: String, scope: String) -> String {
        "opened.backup.integration." + (scope.isEmpty ? "legacy" : scope) + "." + name
    }
    /// Read the actual credential for a named server without changing the
    /// shared default if another server uses a different key.
    static func saveBackup(_ key: String, name: String, scope: String, account: String? = nil, updateSharedDefault: Bool = true) throws {
        guard allowed.contains(name), !key.isEmpty else { return }
        let entry = BackupEntry(key: key, account: account)
        let bytes = try JSONEncoder().encode(entry)
        guard KeychainStore.save(String(decoding: bytes, as: UTF8.self), for: backupSlot(name, scope: scope)) else {
            throw GatewayError("Could not save integration key to Keychain.")
        }
        if updateSharedDefault, self.key(name) == nil { save(key, name: name, account: account) }
    }
    private static func backup(_ name: String, scope: String) -> BackupEntry? {
        guard allowed.contains(name), let raw = KeychainStore.read(backupSlot(name, scope: scope)) else { return nil }
        return try? JSONDecoder().decode(BackupEntry.self, from: Data(raw.utf8))
    }
    static func savedServerAccount(_ name: String, sourceScope: String) -> String? {
        backup(name, scope: sourceScope)?.account
    }
    static func savedServerKey(_ name: String, sourceScope: String) -> String? {
        backup(name, scope: sourceScope)?.key
    }
    static func key(_ name: String, sourceScope: String) -> String? {
        savedServerKey(name, sourceScope: sourceScope) ?? key(name)
    }
    static func account(_ name: String, sourceScope: String) -> String? {
        if let entry = backup(name, scope: sourceScope) { return entry.account }
        return account(name) ?? (name == "cloudflare" ? KeychainStore.read("cloudflare.account.id") : nil)
    }
    static func key(_ name: String) -> String? {
        guard allowed.contains(name) else { return nil }
        if let shared = KeychainStore.read(slot(name)), !shared.isEmpty { return shared }
        if name == "cloudflare" { return KeychainStore.read("cloudflare.api.token") }
        if name == "juice" { return KeychainStore.read(JuiceCredentials.keychainKey) }
        return nil
    }
    static func account(_ name: String) -> String? {
        guard allowed.contains(name) else { return nil }
        return KeychainStore.read(slot(name) + ".account")
    }
}
