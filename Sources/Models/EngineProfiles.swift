import Foundation

enum EngineKind: String, Codable, CaseIterable, Hashable {
    case openCode, openCodeFree, codex, claude, hermes, ensemble

    var title: String {
        switch self {
        case .openCode: return "OpenCode"
        case .openCodeFree: return "OpenCode FREE"
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .hermes: return "Hermes Agent"
        case .ensemble: return "Ensemble"
        }
    }

    var symbol: String {
        switch self {
        case .openCode: return "chevron.left.forwardslash.chevron.right"
        case .openCodeFree: return "arrow.triangle.branch"
        case .codex: return "terminal"
        case .claude: return "sparkle"
        case .hermes: return "brain.head.profile"
        case .ensemble: return "person.3.sequence.fill"
        }
    }

    /// Release testing status of the Opened Chat integration, not of the upstream engine.
    var isUntested: Bool {
        switch self {
        case .openCode, .openCodeFree, .codex: return false
        case .claude, .hermes, .ensemble: return true
        }
    }

    var usesOpenCode: Bool { self == .openCode || self == .openCodeFree }

    var port: Int { usesOpenCode ? 4096 : self == .claude ? 8788 : self == .hermes ? 8789 : self == .ensemble ? 8790 : 8787 }

    enum LifecycleAction: String { case start, stop }

    func lifecycleCommand(_ action: LifecycleAction) -> String {
        let script: String
        switch self {
        case .openCode: script = "opencode"
        case .openCodeFree: script = "opencode-free"
        case .codex, .claude, .hermes, .ensemble: script = rawValue
        }
        let url = "https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/" + script + "-setup.sh"
        return #"script=$(curl -fsS "# + url + #") && bash -c "$script" -- "# + action.rawValue
    }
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

    /// Reorder the inactive rows only, preserving the active profile's slot and identity.
    @discardableResult
    mutating func moveInactive(_ source: UUID, to target: UUID) -> Bool {
        guard source != target, source != activeID, target != activeID else { return false }
        let positions = profiles.indices.filter { profiles[$0].id != activeID }
        var inactive = positions.map { profiles[$0] }
        guard let from = inactive.firstIndex(where: { $0.id == source }),
              let to = inactive.firstIndex(where: { $0.id == target }) else { return false }
        let profile = inactive.remove(at: from)
        inactive.insert(profile, at: to)
        for (position, entry) in zip(positions, inactive) { profiles[position] = entry }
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

/// Immutable model aliases, not physical model IDs. The free coding alias is
/// the default; the remaining modes require a free-only configured router.
enum OmniRoutePriority: String, Codable, CaseIterable, Identifiable {
    case balanced = "auto"
    case fast = "auto/fast"
    case coding = "auto/coding"
    case freeCoding = "auto/coding:free"
    case fillFirst = "opened-free-fill"

    static let providerID = "opened-omniroute"
    // The dynamically routed free models can accept less than OpenCode's
    // default 32k output budget. Start with the observed safe 4k ceiling;
    // preserve a smaller explicit limit rather than raising it.
    static let maximumOutputTokens = 4096
    static func hasSafeOutputLimit(_ model: [String: Any]) -> Bool {
        guard let limit = model["limit"] as? [String: Any], let output = limit["output"] as? Int else { return false }
        return (1...maximumOutputTokens).contains(output)
    }
    static func cappedModel(_ model: [String: Any]) -> [String: Any] {
        var result = model
        var limit = model["limit"] as? [String: Any] ?? [:]
        if !hasSafeOutputLimit(model) { limit["output"] = maximumOutputTokens }
        result["limit"] = limit
        return result
    }
    static let defaultMode: Self = .freeCoding
    var id: String { rawValue }
    var label: String { self == .fillFirst ? "fill-first" : rawValue }
    static func accepts(provider: String, model: String) -> Bool {
        provider == providerID && Self(rawValue: model) != nil
    }

    // Only fixed aliases are usable in the FREE engine. For fill-first the
    // operator creates the named combo with free-only targets on OmniRoute.
    static func normalizedEndpoint(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), let host = components.host?.lowercased(),
              !host.isEmpty, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)) else { return nil }
        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard path.isEmpty || path == "v1" else { return nil }
        components.path = "/v1"
        return components.string
    }
}
