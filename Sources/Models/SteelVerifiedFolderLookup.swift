import Foundation

/// Only a confirmed missing HTTP resource permits falling back to discovery.
/// Authentication, transport, and malformed/mismatched records fail closed.
enum SteelRecordLookupFailure: LocalizedError {
    case missing, invalid, terminal
    var errorDescription: String? {
        switch self {
        case .missing: return "Browser session record unavailable."
        case .invalid: return "Invalid browser session record."
        case .terminal: return "Steel live view is no longer available."
        }
    }
}

/// An in-memory cache of folder *locations*, never browser state, ownership,
/// credentials, or control URLs. Every lookup reads and verifies the exact
/// session record again, including its expiry.
@MainActor
final class SteelVerifiedFolderLookup {
    private let capacity = 32
    private var scope = ""
    private var generation = UUID()
    private var revision: UInt64 = 0
    private var folders: [String: String] = [:]
    private var order: [String] = []

    func reset() {
        scope = ""
        generation = UUID()
        revision &+= 1
        folders.removeAll()
        order.removeAll()
    }

    /// Typed read failures never turn a timeout or access denial into a new
    /// directory scan. Only an actually absent record can move the lookup.
    func resolve(
        scope requestedScope: String, sessionID: String, allowTerminal: Bool,
        isCurrent: () -> Bool,
        discover: () async throws -> [String],
        read: (String) async throws -> String,
        now: () -> Date = Date.init
    ) async throws -> (folder: String, record: [String: Any]) {
        guard !requestedScope.isEmpty, UUID(uuidString: sessionID) != nil else {
            throw SteelRecordLookupFailure.invalid
        }
        guard !Task.isCancelled, isCurrent() else { throw CancellationError() }
        if requestedScope != scope {
            reset()
            scope = requestedScope
        }

        let stamp = generation
        var writeRevision = revision
        func checkCurrent() throws {
            try Task.checkCancellation()
            guard isCurrent(), scope == requestedScope, generation == stamp else { throw CancellationError() }
        }

        func verifiedRead(_ folder: String) async throws -> (record: [String: Any], terminal: Bool) {
            try checkCurrent()
            let text = try await read(folder)
            try checkCurrent()
            guard text.utf8.count < 32_768,
                  let record = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  record["sessionId"] as? String == sessionID,
                  let status = record["status"] as? String, ["live", "ended", "expired"].contains(status),
                  let expiration = record["expiresAt"] as? Double, expiration.isFinite, expiration > 0 else {
                throw SteelRecordLookupFailure.invalid
            }
            if status != "live" || expiration <= now().timeIntervalSince1970 * 1000 {
                // Preserve existing terminal-card semantics but never expose
                // stale owner status, keys or control links from a dead session.
                let terminal: [String: Any] = [
                    "sessionId": sessionID, "status": status == "live" ? "expired" : status,
                    "expiresAt": expiration, "createdAt": record["createdAt"] as? Double ?? expiration - 300_000,
                    "controller": "agent", "handoffReason": "", "busy": false, "canControl": false
                ]
                return (terminal, true)
            }
            return (record, false)
        }

        func commit(_ result: (record: [String: Any], terminal: Bool), folder: String) throws -> (folder: String, record: [String: Any]) {
            try checkCurrent()
            if result.terminal {
                invalidate(sessionID)
                guard allowTerminal else { throw SteelRecordLookupFailure.terminal }
            } else if writeRevision == revision {
                // A newer concurrent invalidation cannot be undone by an old
                // successful read that completed after it.
                remember(folder, sessionID: sessionID)
            }
            return (folder, result.record)
        }

        var visited = Set<String>()
        if let known = folders[sessionID] {
            visited.insert(known)
            do {
                return try commit(try await verifiedRead(known), folder: known)
            } catch SteelRecordLookupFailure.missing {
                try checkCurrent()
                invalidate(sessionID, matching: known)
                writeRevision = revision
            } catch SteelRecordLookupFailure.invalid {
                try checkCurrent()
                invalidate(sessionID, matching: known)
                throw SteelRecordLookupFailure.invalid
            }
            // No other catch: timeout/auth/cancellation/terminal errors are
            // propagated. Do not discard a verified path on network failure.
        }

        try checkCurrent()
        let candidates = try await discover()
        try checkCurrent()
        for folder in candidates where OpenCodeConfigSnapshot.validPath(folder) && visited.insert(folder).inserted {
            try checkCurrent()
            do {
                return try commit(try await verifiedRead(folder), folder: folder)
            } catch SteelRecordLookupFailure.missing {
                try checkCurrent()
                continue
            } catch SteelRecordLookupFailure.invalid {
                try checkCurrent()
                invalidate(sessionID)
                throw SteelRecordLookupFailure.invalid
            }
        }
        throw SteelRecordLookupFailure.missing
    }

    private func invalidate(_ sessionID: String, matching folder: String? = nil) {
        if let folder, folders[sessionID] != folder { return }
        folders.removeValue(forKey: sessionID)
        order.removeAll { $0 == sessionID }
        revision &+= 1
    }

    private func remember(_ folder: String, sessionID: String) {
        folders[sessionID] = folder
        order.removeAll { $0 == sessionID }
        order.append(sessionID)
        if order.count > capacity { folders.removeValue(forKey: order.removeFirst()) }
    }
}
