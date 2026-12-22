import Foundation

struct CodexModelCapability {
    let id: String
    let levels: [String]
    let defaultEffort: String
    let supportsFast: Bool
}

/// The last-used profile and each thread share the same validated choice format,
/// but are persisted separately in the gateway's server/provider namespace.
struct CodexModelChoice: Codable, Equatable {
    var model = ""
    var effort = ""
    var fast = false

    func resolved(_ catalog: [CodexModelCapability], lastUsed: Self) -> Self {
        if catalog.contains(where: { $0.id == model }) {
            return validated(catalog, fallback: model)
        }
        if catalog.contains(where: { $0.id == lastUsed.model }) {
            return lastUsed.validated(catalog, fallback: lastUsed.model)
        }
        return validated(catalog, fallback: "")
    }

    func validated(_ catalog: [CodexModelCapability], fallback: String) -> Self {
        guard let entry = catalog.first(where: { $0.id == model })
                ?? catalog.first(where: { $0.id == fallback })
                ?? catalog.first else { return Self() }
        let previous = entry.id == model
        let defaultEffort = entry.levels.contains(entry.defaultEffort) ? entry.defaultEffort : entry.levels.first ?? ""
        return Self(model: entry.id,
                    effort: previous && entry.levels.contains(effort) ? effort : defaultEffort,
                    fast: previous && fast && entry.supportsFast)
    }
}
