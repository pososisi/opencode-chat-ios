import Foundation

struct SavedProviderKey: Codable, Identifiable {
    var id: String
    var name: String
    var baseURL: String
    var models: [String]
    var key: String
    var runtime: String?
}

/// Keep custom provider keys bound to the original exact endpoint. Restore
/// only into a deliberately selected, compatible engine, never a new host
/// without an explicit owner action.
enum ProviderKeyVault {
    private static let prefix = "opened.provider.vault."
    static func records(scope: String) -> [SavedProviderKey] {
        guard let raw = KeychainStore.read(prefix + scope) else { return [] }
        return (try? JSONDecoder().decode([SavedProviderKey].self, from: Data(raw.utf8))) ?? []
    }

    @discardableResult
    static func save(scope: String, record: SavedProviderKey) -> Bool {
        guard !record.key.isEmpty, let url = URLComponents(string: record.baseURL),
              url.host != nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return false }
        if record.id == OmniRoutePriority.providerID {
            guard OmniRoutePriority.normalizedEndpoint(record.baseURL) == record.baseURL,
                  record.models.allSatisfy({ OmniRoutePriority(rawValue: $0) != nil }) else { return false }
        } else if url.scheme != "https" { return false }
        var values = records(scope: scope)
        values.removeAll { $0.id == record.id }
        values.append(record)
        if let data = try? JSONEncoder().encode(values), let text = String(data: data, encoding: .utf8) {
            return KeychainStore.save(text, for: prefix + scope)
        }
        return false
    }

    @discardableResult
    static func saveOpenCode(scope: String, id: String, name: String, baseURL: String, models: [String], key: String, runtime: String? = nil) -> Bool {
        save(scope: scope, record: .init(id: id, name: name, baseURL: baseURL, models: models, key: key, runtime: runtime))
    }

    static func remove(scope: String, id: String) {
        let values = records(scope: scope).filter { $0.id != id }
        if let data = try? JSONEncoder().encode(values), let text = String(data: data, encoding: .utf8) {
            KeychainStore.save(text, for: prefix + scope)
        }
    }
}
