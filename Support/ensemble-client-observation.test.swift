import Foundation

@main
struct EnsembleClientObservationTests {
    @MainActor
    static func main() async throws {
        let turnID = "turn-1"
        var turn: [String: Any] = [
            "id": turnID, "status": "completed", "openedDirectChat": true,
            "openedExecutionMode": "primary", "openedStartedMembers": ["codex"],
            "items": [
                ["id": "reply-1", "type": "agentMessage", "text": "Hello"],
                ["id": "reply-1-event", "type": "ensembleAgentEvent", "openedPhase": "reply"]
            ]
        ]
        precondition(EnsembleClientObservation.primaryMember(turn) == "codex")
        precondition(EnsembleClientObservation.terminalHasDefinitiveReply(turn, visibleReplyIDs: ["reply-1"]))
        precondition(!EnsembleClientObservation.terminalHasDefinitiveReply(turn, visibleReplyIDs: []))
        turn["openedFinalPending"] = true
        precondition(!EnsembleClientObservation.terminalHasDefinitiveReply(turn, visibleReplyIDs: ["reply-1"]))
        turn.removeValue(forKey: "openedFinalPending")
        turn["status"] = "inProgress"
        precondition(!EnsembleClientObservation.terminalHasDefinitiveReply(turn, visibleReplyIDs: ["reply-1"]))
        turn["status"] = "completed"
        turn["error"] = ["message": "error"]
        precondition(!EnsembleClientObservation.terminalHasDefinitiveReply(turn, visibleReplyIDs: ["reply-1"]))
        turn.removeValue(forKey: "error")
        turn["items"] = [
            ["id": "reply-1", "type": "agentMessage", "text": "Coordination only"],
            ["id": "reply-1-event", "type": "ensembleAgentEvent", "openedPhase": "coordination"]
        ]
        precondition(!EnsembleClientObservation.terminalHasDefinitiveReply(turn, visibleReplyIDs: ["reply-1"]))
        precondition(!EnsembleClientObservation.terminalHasDefinitiveReply(turn, visibleReplyIDs: [turnID + "-summary"]))
        turn["items"] = [["id": turnID + "-summary", "type": "agentMessage", "text": "Real summary"]]
        precondition(EnsembleClientObservation.terminalHasDefinitiveReply(turn, visibleReplyIDs: [turnID + "-summary"]))
        turn["openedDirectChat"] = false
        precondition(!EnsembleClientObservation.terminalHasDefinitiveReply(turn, visibleReplyIDs: [turnID + "-summary"]))
        turn["openedStartedMembers"] = ["codex", "opencode"]
        precondition(EnsembleClientObservation.primaryMember(turn) == nil)
        turn["openedStartedMembers"] = ["invented"]
        precondition(EnsembleClientObservation.primaryMember(turn) == nil)
        turn["openedStartedMembers"] = ["codex"]
        turn["openedExecutionMode"] = "team"
        precondition(EnsembleClientObservation.primaryMember(turn) == nil)

        precondition(EnsembleClientStage.observed(hasReply: false, terminal: false, deliveryPending: true, formationPending: true) == .forming)
        precondition(EnsembleClientStage.observed(hasReply: false, terminal: false, deliveryPending: true) == .sendingPrompt)
        precondition(EnsembleClientStage.observed(hasReply: false, terminal: false, deliveryPending: false) == .waitingForReply)
        precondition(EnsembleClientStage.observed(hasReply: true, terminal: false, deliveryPending: true) == .waitingForOtherWork)
        precondition(EnsembleClientStage.observed(hasReply: true, terminal: true, deliveryPending: false) == .waitingForFinal)

        turn["openedLatency"] = [
            "requestedAtMs": 1_700_000_000_000, "preflightMs": 5, "instructionsMs": 0,
            "formationReceiptObservedMs": 145, "firstUserReplyObservedMs": 1600,
            "completionObservedMs": 2000, "unknownMetric": 10, "launchResponse": "confirmed",
            "firstDeliveryObservedMs": -1, "firstSnapshotObservedMs": "24",
            "firstMemberFeedObservedMs": true, "launchRequestMs": 0.5
        ] as [String: Any]
        let observations = EnsembleClientObservation.latencyMeasurements(turn)
        precondition(observations.map(\.key) == ["preflightMs", "instructionsMs", "formationReceiptObservedMs", "firstUserReplyObservedMs", "completionObservedMs"])
        precondition(observations.map(\.milliseconds) == [5, 0, 145, 1600, 2000])

        // Slow archive/trace derivation cannot hold up later submissions.
        // Simulate cumulative server snapshots while the first trace is busy.
        let worker = DeskLatestSnapshotWorker<Int, Int>()
        var started: [Int] = []
        var published: [Int] = []
        var release: CheckedContinuation<Void, Never>?
        func submit(_ value: Int, block: Bool = false) {
            worker.submit(value, operation: { input in
                started.append(input)
                if block { await withCheckedContinuation { release = $0 } }
                return input
            }, publish: { published.append($0) })
        }
        func awaitCondition(_ condition: () -> Bool) async throws {
            for _ in 0..<1000 {
                if condition() { return }
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            preconditionFailure("Worker did not produce expected state")
        }
        submit(1, block: true)
        try await awaitCondition { release != nil }
        for value in 2...50 { submit(value) }
        precondition(started == [1] && published.isEmpty)
        release?.resume(); release = nil
        try await awaitCondition { published.count == 2 }
        precondition(started == [1, 50] && published == [1, 50])

        // A stale in-flight computation cannot publish after a chat/scope reset.
        submit(51, block: true)
        try await awaitCondition { release != nil }
        let stale = release
        release = nil
        worker.reset()
        submit(52)
        try await awaitCondition { published.last == 52 }
        stale?.resume()
        try await Task.sleep(nanoseconds: 5_000_000)
        precondition(!published.contains(51))
        precondition(published == [1, 50, 52])
        print("Ensemble client stage, direct terminal proof, actual roster and latest trace worker checks passed")
    }
}
