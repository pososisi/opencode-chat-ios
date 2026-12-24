import Foundation

enum EngineKind: String, Codable, CaseIterable, Hashable {
    case openCode, codex, claude, hermes, ensemble

    var title: String {
        switch self {
        case .openCode: return "OpenCode"
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .hermes: return "Hermes Agent"
        case .ensemble: return "Ensemble"
        }
    }

    var symbol: String {
        switch self {
        case .openCode: return "chevron.left.forwardslash.chevron.right"
        case .codex: return "terminal"
        case .claude: return "sparkle"
        case .hermes: return "brain.head.profile"
        case .ensemble: return "person.3.sequence.fill"
        }
    }

    var port: Int { self == .claude ? 8788 : self == .hermes ? 8789 : self == .ensemble ? 8790 : 8787 }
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

    @discardableResult
    mutating func rename(_ id: UUID, name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let index = profiles.firstIndex(where: { $0.id == id }),
              profiles[index].name != clean else { return false }
        profiles[index].name = clean
        return true
    }

    mutating func remove(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        if activeID == id { activeID = profiles.first?.id }
    }
}

enum EngineProbePolicy {
    static func isDirectAddress(_ host: String) -> Bool {
        let name = host.lowercased()
        if ["localhost", "::1", "[::1]"].contains(name) { return true }
        let octets = name.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = octets.compactMap { UInt8($0) }.map(Int.init)
        guard octets.count == 4, numbers.count == 4 else { return false }
        return numbers[0] == 127 || numbers[0] == 10 ||
            (numbers[0] == 192 && numbers[1] == 168) ||
            (numbers[0] == 172 && (16...31).contains(numbers[1]))
    }
}
