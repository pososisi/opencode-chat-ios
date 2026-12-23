import Foundation

enum EngineKind: String, Codable, CaseIterable, Hashable {
    case openCode, codex, claude, hermes

    var title: String {
        switch self {
        case .openCode: return "OpenCode"
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .hermes: return "Hermes Agent"
        }
    }

    var symbol: String {
        switch self {
        case .openCode: return "chevron.left.forwardslash.chevron.right"
        case .codex: return "terminal"
        case .claude: return "sparkle"
        case .hermes: return "brain.head.profile"
        }
    }

    var port: Int { self == .claude ? 8788 : self == .hermes ? 8789 : 8787 }
}

struct EngineProfile: Codable, Hashable, Identifiable {
    let id: UUID
    let kind: EngineKind
    var name: String
    var legacyStorage: Bool? = nil

    var storageScope: String { legacyStorage == true ? "" : id.uuidString }
    func storageKey(_ key: String) -> String { storageScope.isEmpty ? key : "engine." + storageScope + "." + key }
}

struct EngineCredentials: Codable, Equatable {
    let address: String
    let secret: String
}

struct EngineProfileList: Codable, Equatable {
    var profiles: [EngineProfile] = []
    var activeID: UUID?

    var activeProfile: EngineProfile? { profiles.first { $0.id == activeID } }

    func suggestedName(for kind: EngineKind) -> String {
        let names = Set(profiles.map(\.name))
        let count = profiles.filter { $0.kind == kind }.count
        if count == 0, !names.contains(kind.title) { return kind.title }
        var index = max(2, count + 1)
        while names.contains("\(kind.title) • \(index)") { index += 1 }
        return "\(kind.title) • \(index)"
    }

    mutating func add(kind: EngineKind, name: String, id: UUID = UUID()) -> EngineProfile {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = EngineProfile(id: id, kind: kind, name: clean.isEmpty ? suggestedName(for: kind) : clean)
        profiles.append(profile)
        activeID = id
        return profile
    }

    mutating func remove(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        if activeID == id { activeID = profiles.first?.id }
    }
}
