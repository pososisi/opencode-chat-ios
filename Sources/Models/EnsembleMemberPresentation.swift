import Foundation

/// Presentation only. A friendly name must never become a routing ID, a
/// grouping key, a tool argument, or evidence of which model generated a reply.
struct EnsembleMemberPresentation: Equatable {
    enum Role: String {
        case main, reviewer

        func defaultName(localize: (String, String, String) -> String) -> String {
            switch self {
            case .main: return localize("Основной", "Main", "Основний")
            case .reviewer: return localize("Ревьюер", "Reviewer", "Рев’юер")
            }
        }
    }

    let role: Role
    let nickname: String?

    func name(localize: (String, String, String) -> String) -> String {
        nickname ?? role.defaultName(localize: localize)
    }

    // Same bounded name grammar as the owner-direct rename endpoint. No
    // markup, URLs, bidi/control marks, or credential-shaped labels.
    static func safeNickname(_ value: Any?) -> String? {
        guard let raw = value as? String, raw.utf8.count <= 256,
              raw.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let name = raw.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = #"\p{L}[\p{L}\p{M}\p{N}]*(?:[-'’][\p{L}\p{M}\p{N}]+)*"#
        let pattern = "^" + token + "(?: " + token + "){0,2}$"
        guard (1...40).contains(name.unicodeScalars.count), name.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let lower = name.lowercased()
        guard !["user", "ensemble", "opened-chat"].contains(lower),
              lower.range(of: #"^(codex|claude|opencode)-[0-9]+$"#, options: .regularExpression) == nil,
              !["sk-", "gsk-", "xai-", "aiza", "bearer"].contains(where: lower.hasPrefix),
              lower.range(of: #"^gh[pousr]_"#, options: .regularExpression) == nil else { return nil }
        return name
    }

    static func resolve(item: [String: Any], turn: [String: Any]) -> Self? {
        guard ["agentMessage", "ensembleAgentEvent"].contains(item["type"] as? String ?? ""),
              let technical = item["openedMember"] as? String, validTechnicalID(technical) else { return nil }
        let program = item["openedMemberProgram"] as? String
        let declared = (item["openedMemberRole"] as? String).flatMap(Role.init(rawValue:))
        guard item["openedMemberRole"] == nil || declared != nil,
              item["openedMemberProgram"] == nil || program != nil else { return nil }
        // Old agents carried role only on the exact paired feed event.
        // Cross-check stable member and actual program rather than infer from
        // name suffixes or the currently selected team/model.
        let paired: [String: Any]? = {
            guard item["type"] as? String == "agentMessage", let id = item["id"] as? String else { return nil }
            let candidates = (turn["items"] as? [[String: Any]] ?? []).filter {
                $0["id"] as? String == id + "-event"
                    && $0["type"] as? String == "ensembleAgentEvent"
                    && ["reply", "coordination"].contains($0["openedPhase"] as? String ?? "")
                    && $0["openedMember"] as? String == technical
                    && (program == nil || $0["openedMemberProgram"] as? String == program)
            }
            return candidates.count == 1 ? candidates[0] : nil
        }()
        let provenProgram = program ?? paired?["openedMemberProgram"] as? String
        guard let provenProgram, supportedPrograms.contains(provenProgram) else { return nil }
        let pairedRole = (paired?["openedMemberRole"] as? String).flatMap(Role.init(rawValue:))
        guard paired?["openedMemberRole"] == nil || pairedRole != nil else { return nil }
        let roster = verifiedRoster(turn: turn)
        guard turn["openedStartedMembers"] == nil || roster != nil else { return nil }
        let rosterRole = roster?.firstIndex(of: provenProgram).map { $0 == 0 ? Role.main : Role.reviewer }
        if roster != nil, rosterRole == nil { return nil }
        // Conflicting authoritative evidence is not a reason to guess a label.
        let roles = [declared, pairedRole, rosterRole].compactMap { $0 }
        guard let role = roles.first, roles.allSatisfy({ $0 == role }) else { return nil }
        if turn["openedExecutionMode"] as? String == "primary", role != .main { return nil }

        let snapshot = (turn["openedRoleNames"] as? [String: Any])?[role.rawValue]
        let supplied = [item["openedMemberName"], paired?["openedMemberName"], snapshot].compactMap { $0 }
        let clean = supplied.compactMap(safeNickname)
        // Keep names immutable for each turn; conflicting/malformed names
        // get the neutral role name, not a nickname from unrelated history.
        let nickname = !supplied.isEmpty && clean.count == supplied.count
            && clean.allSatisfy({ $0 == clean.first }) ? clean.first : nil
        return Self(role: role, nickname: nickname)
    }

    static func startedMembers(item: [String: Any], turn: [String: Any]) -> [Self] {
        guard item["type"] as? String == "teamStart",
              let members = verifiedRoster(turn: turn), item["members"] as? [String] == members else { return [] }
        let names = turn["openedRoleNames"] as? [String: Any] ?? [:]
        return members.enumerated().map { i, _ in
            let role: Role = i == 0 ? .main : .reviewer
            return Self(role: role, nickname: safeNickname(names[role.rawValue]))
        }
    }

    private static let supportedPrograms = ["codex", "claude", "opencode"]

    private static func validTechnicalID(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_-]{1,100}$"#, options: .regularExpression) != nil
    }

    private static func verifiedRoster(turn: [String: Any]) -> [String]? {
        let reported = turn["openedStartedMembers"] as? [String]
        let starts = (turn["items"] as? [[String: Any]] ?? []).filter {
            $0["type"] as? String == "teamStart" && $0["tool"] as? String == "Ensemble"
        }
        let actual = starts.count == 1 ? starts[0]["members"] as? [String] : nil
        if let reported, let actual, reported != actual { return nil }
        guard let programs = reported ?? actual,
              (1...2).contains(programs.count), Set(programs).count == programs.count,
              programs.allSatisfy({ supportedPrograms.contains($0) }) else { return nil }
        // A single member is only trustworthy with the newer explicit
        // primary-only receipt; older teams always have a lead and reviewer.
        if programs.count == 1 && turn["openedExecutionMode"] as? String != "primary" { return nil }
        if programs.count == 2 && turn["openedExecutionMode"] as? String == "primary" { return nil }
        return programs
    }
}
