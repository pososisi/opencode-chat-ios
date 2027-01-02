import Foundation
import CoreFoundation

/// Stages describe client actions or actual server evidence, never estimated
/// inference progress. An accepted reply does not mean other running work has
/// completed, and terminal feed recovery is distinct from model thinking.
enum EnsembleClientStage: Equatable {
    case openingChat, checkingRoleModels, uploadingAttachments, submitting
    case forming, sendingPrompt, waitingForReply, waitingForOtherWork
    case waitingForFinal, connectionInterrupted

    static func observed(hasReply: Bool, terminal: Bool, deliveryPending: Bool, formationPending: Bool = false) -> Self {
        if terminal { return .waitingForFinal }
        if hasReply { return .waitingForOtherWork }
        if formationPending { return .forming }
        return deliveryPending ? .sendingPrompt : .waitingForReply
    }
}

enum EnsembleClientObservation {
    static func terminalHasDefinitiveReply(_ turn: [String: Any], visibleReplyIDs: Set<String>) -> Bool {
        guard turn["openedDirectChat"] as? Bool == true,
              ["completed", "finished", "success"].contains(turn["status"] as? String ?? ""),
              turn["openedFinalPending"] as? Bool != true,
              turn["error"] == nil || turn["error"] is NSNull,
              let id = turn["id"] as? String, !id.isEmpty,
              let items = turn["items"] as? [[String: Any]] else { return false }
        let actualIDs = Set(items.compactMap { item -> String? in
            guard item["type"] as? String == "agentMessage", let messageID = item["id"] as? String,
                  let text = item["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  visibleReplyIDs.contains(messageID) else { return nil }
            return messageID
        })
        if actualIDs.contains(id + "-summary") { return true }
        // Direct protocol identifies actual user-directed answers by an
        // explicit reply event; private coordination is never completion.
        return items.contains { item in
            guard item["type"] as? String == "ensembleAgentEvent",
                  item["openedPhase"] as? String == "reply",
                  let event = item["id"] as? String, event.hasSuffix("-event") else { return false }
            return actualIDs.contains(String(event.dropLast("-event".count)))
        }
    }

    struct LatencyMeasurement: Equatable {
        let key: String
        let milliseconds: Int
    }

    /// Accept only documented, non-sensitive numeric timings. Values ending
    /// in ObservedMs are elapsed at the gateway, not provider inference times.
    static func latencyMeasurements(_ turn: [String: Any]) -> [LatencyMeasurement] {
        guard let raw = turn["openedLatency"] as? [String: Any] else { return [] }
        let keys = ["preflightMs", "instructionsMs", "formationReceiptObservedMs", "launchRequestMs",
                    "firstSnapshotObservedMs", "firstDeliveryObservedMs", "firstMemberFeedObservedMs",
                    "firstUserReplyObservedMs", "completionObservedMs"]
        return keys.compactMap { key in
            guard let n = raw[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            let value = n.doubleValue
            guard value.isFinite, value >= 0, value <= 86_400_000, value.rounded(.towardZero) == value else { return nil }
            return LatencyMeasurement(key: key, milliseconds: Int(value))
        }
    }

    static func primaryMember(_ turn: [String: Any]) -> String? {
        guard turn["openedExecutionMode"] as? String == "primary",
              let members = turn["openedStartedMembers"] as? [String], members.count == 1,
              let member = members.first, ["codex", "opencode", "claude"].contains(member) else { return nil }
        return member
    }
}

/// The transcript is published synchronously from the authoritative read.
/// Its expensive, cumulative process trace snapshots use one separate worker
/// with at most one pending latest snapshot. A slow archive or prior compute
/// never delays the next poll. Cancellation fences publication across chats.
@MainActor
final class DeskLatestSnapshotWorker<Input, Output> {
    private struct Work {
        let input: Input
        let operation: (Input) async -> Output
        let publish: (Output) -> Void
    }

    private var generation = UUID()
    private var worker: Task<Void, Never>?
    private var pending: Work?

    func submit(_ input: Input, operation: @escaping (Input) async -> Output, publish: @escaping (Output) -> Void) {
        pending = Work(input: input, operation: operation, publish: publish)
        guard worker == nil else { return }
        let stamp = generation
        worker = Task { @MainActor in
            defer { if generation == stamp { worker = nil } }
            while !Task.isCancelled, generation == stamp, let work = pending {
                pending = nil
                let output = await work.operation(work.input)
                guard !Task.isCancelled, generation == stamp else { return }
                work.publish(output)
            }
        }
    }

    func reset() {
        generation = UUID()
        pending = nil
        worker?.cancel()
        worker = nil
    }
}
