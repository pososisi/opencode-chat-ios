import Foundation

@main struct EnsembleMemberPresentationTests {
    static func main() {
        let main: [String: Any] = [
            "id": "reply1", "type": "agentMessage", "openedMember": "codex-1",
            "openedMemberProgram": "codex", "openedMemberRole": "main"
        ]
        let reviewer: [String: Any] = [
            "id": "reply2", "type": "agentMessage", "openedMember": "opencode-2",
            "openedMemberProgram": "opencode", "openedMemberRole": "reviewer"
        ]
        let start: [String: Any] = ["id": "start", "type": "teamStart", "tool": "Ensemble",
            "members": ["codex", "opencode"], "status": "completed"]
        let mainEvent: [String: Any] = [
            "id": "reply1-event", "type": "ensembleAgentEvent", "openedPhase": "reply",
            "openedMember": "codex-1", "openedMemberProgram": "codex", "openedMemberRole": "main"
        ]
        let turn: [String: Any] = ["openedStartedMembers": ["codex", "opencode"], "openedExecutionMode": "team",
            "items": [start, main, mainEvent, reviewer]]

        func name(_ item: [String: Any], _ turn: [String: Any]) -> String? {
            EnsembleMemberPresentation.resolve(item: item, turn: turn)?.name(localize: { ru, _, _ in ru })
        }
        precondition(name(main, turn) == "Основной")
        precondition(name(reviewer, turn) == "Ревьюер")
        precondition(name(mainEvent, turn) == "Основной")
        precondition(EnsembleMemberPresentation.resolve(item: main, turn: turn)?.name(localize: { _, en, _ in en }) == "Main")
        precondition(EnsembleMemberPresentation.resolve(item: reviewer, turn: turn)?.name(localize: { _, _, uk in uk }) == "Рев’юер")
        precondition(EnsembleMemberPresentation.startedMembers(item: start, turn: turn).map { $0.name(localize: {ru, _, _ in ru}) } == ["Основной", "Ревьюер"])

        // Both messages, process event titles and roster use the immutable
        // role snapshot for that turn. Later nicknames do not rewrite history.
        var renamedTurn = turn
        renamedTurn["openedRoleNames"] = ["main": "Брат", "reviewer": "Алекс Ревьюер"]
        var customMain = main
        customMain["openedMemberName"] = "Брат"
        var namedEvent = mainEvent
        namedEvent["openedMemberName"] = "Брат"
        renamedTurn["items"] = [start, customMain, namedEvent, reviewer]
        precondition(name(customMain, renamedTurn) == "Брат")
        precondition(name(namedEvent, renamedTurn) == "Брат")
        precondition(name(reviewer, renamedTurn) == "Алекс Ревьюер")
        precondition(name(main, turn) == "Основной")
        precondition(EnsembleMemberPresentation.startedMembers(item: start, turn: renamedTurn).map { $0.name(localize: {ru, _, _ in ru}) } == ["Брат", "Алекс Ревьюер"])
        precondition(customMain["openedMember"] as? String == "codex-1")

        // Legacy role metadata is legitimate only through the exact paired
        // event (same technical ID/program) or the actual ordered roster.
        var legacyMain = main
        legacyMain.removeValue(forKey: "openedMemberRole")
        precondition(name(legacyMain, ["items": [mainEvent]]) == "Основной")
        precondition(name(legacyMain, ["items": [start]]) == "Основной")
        precondition(name(legacyMain, ["model": "codex+opencode"]) == nil)
        var foreignEvent = mainEvent
        foreignEvent["openedMember"] = "someone-else"
        precondition(name(legacyMain, ["items": [foreignEvent]]) == nil)
        foreignEvent = mainEvent
        foreignEvent["openedMemberProgram"] = "claude"
        precondition(name(legacyMain, ["items": [foreignEvent]]) == nil)
        var mismatched = main
        mismatched["openedMemberRole"] = "reviewer"
        precondition(name(mismatched, turn) == nil)
        mismatched["openedMemberRole"] = "owner"
        precondition(name(mismatched, turn) == nil)
        var inconsistentRoster = turn
        inconsistentRoster["openedStartedMembers"] = ["opencode", "codex"]
        precondition(name(main, inconsistentRoster) == nil)

        // Primary-only receipt never invents a reviewer; summary has no
        // individual author evidence and must not get a fake role.
        let singleStart: [String: Any] = ["type": "teamStart", "tool": "Ensemble", "members": ["codex"]]
        let primaryTurn: [String: Any] = ["openedExecutionMode": "primary", "openedStartedMembers": ["codex"], "items": [singleStart, main]]
        precondition(name(main, primaryTurn) == "Основной")
        precondition(name(reviewer, primaryTurn) == nil)
        precondition(EnsembleMemberPresentation.startedMembers(item: singleStart, turn: primaryTurn).count == 1)
        precondition(name(["id":"summary","type":"agentMessage"], primaryTurn) == nil)

        // Custom label conflicts and malformed values never override the role.
        var bad = customMain
        bad["openedMemberName"] = "<script>"
        precondition(name(bad, renamedTurn) == "Основной")
        bad["openedMemberName"] = "Другой"
        precondition(name(bad, renamedTurn) == "Основной")
        for valid in ["Луна", "Сашко Мирний", "Jean-Luc", "O’Connor", "Agent2", "Jose\u{301}"] {
            precondition(EnsembleMemberPresentation.safeNickname(valid) != nil)
        }
        for invalid in ["", "4Agent", "four words in name", "A  B", "A\nB", "A\u{202e}B",
                        "**Admin**", "<script>", "A/B", "A-", "A''B", "codex-1", "OPENCODE-2",
                        "user", "ensemble", "opened-chat", "sk-Something", "gsk-Token", "xai-Token",
                        "AIzaValue", "Bearer Token", String(repeating: "A", count: 41)] {
            precondition(EnsembleMemberPresentation.safeNickname(invalid) == nil)
        }
        print("Ensemble member presentation: localized roles, safe immutable nicknames, reliable legacy evidence and actual roster passed")
    }
}
