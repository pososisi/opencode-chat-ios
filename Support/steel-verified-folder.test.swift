import Foundation

@main
struct SteelVerifiedFolderTests {
    enum Failure: Error { case unauthorized, network }

    @MainActor
    static func main() async throws {
        let session = "d29c2995-e851-499b-9e5c-b149fdd2bb9c"
        let other = "420fe216-741e-421f-a8da-4fcb31e35a84"
        let now = Date(timeIntervalSince1970: 1700000000)
        let deadline = now.timeIntervalSince1970 * 1000 + 300000
        let lookup = SteelVerifiedFolderLookup()
        var validScope = true
        var scope = "verified-open-code-a"
        var discovery = 0
        var reads: [String] = []
        var candidates = ["/missing", "/verified", "/verified"]
        var records = [String: String]()
        var faults = [String: Failure]()

        func text(_ id: String = session, status: String = "live", expires: Double = deadline, controller: String = "agent") -> String {
            """
            {"sessionId":"\(id)","status":"\(status)","expiresAt":\(expires),"controller":"\(controller)","busy":true,"controlURL":"private-placeholder"}
            """
        }
        func resolve(_ id: String = session, terminal: Bool = false) async throws -> (folder: String, record: [String: Any]) {
            try await lookup.resolve(scope: scope, sessionID: id, allowTerminal: terminal,
                isCurrent: { validScope },
                discover: { discovery += 1; return candidates },
                read: { folder in
                    reads.append(folder)
                    if let failure = faults[folder] { throw failure }
                    guard let value = records[folder] else { throw SteelRecordLookupFailure.missing }
                    return value
                },
                now: { now })
        }

        records["/verified"] = text()
        let first = try await resolve()
        precondition(first.folder == "/verified" && reads == ["/missing", "/verified"] && discovery == 1)
        reads = []
        records["/verified"] = text(controller: "owner")
        let second = try await resolve()
        precondition(second.record["controller"] as? String == "owner")
        precondition(reads == ["/verified"] && discovery == 1)

        // A transport error or authorization denial cannot trigger a scan,
        // and does not discard the verified location.
        for failure in [Failure.network, Failure.unauthorized] {
            reads = []
            faults["/verified"] = failure
            do { _ = try await resolve(); preconditionFailure("failure swallowed") }
            catch is Failure {}
            precondition(reads == ["/verified"] && discovery == 1)
        }
        faults.removeAll()
        reads = []
        _ = try await resolve()
        precondition(reads == ["/verified"] && discovery == 1)

        // Confirmed missing record permits new discovery, without rereading the
        // known missing folder. Update to a now verified relocated folder.
        records.removeValue(forKey: "/verified")
        records["/moved"] = text()
        candidates = ["/verified", "/moved", "/moved"]
        reads = []
        let moved = try await resolve()
        precondition(moved.folder == "/moved" && reads == ["/verified", "/moved"] && discovery == 2)
        reads = []
        _ = try await resolve()
        precondition(reads == ["/moved"] && discovery == 2)

        // Mismatch/malformed contents invalidate even if another folder
        // happens to contain a record. No fallback scan on same request.
        records["/moved"] = text(other)
        candidates = ["/another"]
        records["/another"] = text()
        reads = []
        do { _ = try await resolve(); preconditionFailure("identity mismatch accepted") }
        catch SteelRecordLookupFailure.invalid {}
        precondition(reads == ["/moved"] && discovery == 2)
        reads = []
        _ = try await resolve()
        precondition(reads == ["/another"] && discovery == 3)
        records["/another"] = "not JSON"
        reads = []
        do { _ = try await resolve(); preconditionFailure("malformed record accepted") }
        catch SteelRecordLookupFailure.invalid {}
        precondition(reads == ["/another"] && discovery == 3)

        // Terminal records are sanitized, not cached; re-reading a terminal
        // session for mutation never grants access.
        records["/another"] = text(status: "live", expires: deadline - 300001)
        let expired = try await resolve(terminal: true)
        precondition(expired.record["status"] as? String == "expired")
        precondition(expired.record["controller"] as? String == "agent")
        precondition(expired.record["busy"] as? Bool == false && expired.record["controlURL"] == nil)
        let afterExpired = discovery
        do { _ = try await resolve(); preconditionFailure("expired read allowed for takeover") }
        catch SteelRecordLookupFailure.terminal {}
        precondition(discovery == afterExpired + 1)

        // Session identity and auth scope are independent cache keys.
        records["/another"] = text()
        _ = try await resolve()
        records["/another"] = text(other)
        let beforeOther = discovery
        _ = try await resolve(other)
        precondition(discovery == beforeOther + 1)
        scope = "verified-open-code-b"
        records["/another"] = text()
        let beforeScope = discovery
        _ = try await resolve()
        precondition(discovery == beforeScope + 1)
        lookup.reset()
        _ = try await resolve()
        precondition(discovery == beforeScope + 2)

        // Invalid owner scope cannot touch cache/server at all.
        validScope = false
        reads = []
        do { _ = try await resolve(); preconditionFailure("stale owner scope accepted") }
        catch is CancellationError {}
        precondition(reads.isEmpty)

        // Scope may change while an awaited discovery/read is in flight; no
        // additional paths and no returned stale record.
        let stale = SteelVerifiedFolderLookup()
        validScope = true
        reads = []
        do {
            _ = try await stale.resolve(scope: scope, sessionID: session, allowTerminal: false,
                 isCurrent: { validScope },
                 discover: { validScope = false; return ["/another"] },
                 read: { folder in reads.append(folder); return text() },
                 now: { now })
            preconditionFailure("stale discovery accepted")
        } catch is CancellationError {}
        precondition(reads.isEmpty)
        validScope = true
        do {
            _ = try await stale.resolve(scope: scope, sessionID: session, allowTerminal: false,
                 isCurrent: { validScope },
                 discover: { ["/another", "/moved"] },
                 read: { folder in reads.append(folder); validScope = false; return text() },
                 now: { now })
            preconditionFailure("stale read accepted")
        } catch is CancellationError {}
        precondition(reads == ["/another"])

        // Capacity is bounded; 33 unique live sessions evict the oldest
        // location, never a control lease or browser state.
        let bounded = SteelVerifiedFolderLookup()
        let ids = (0..<33).map { _ in UUID().uuidString }
        var listed = 0
        for id in ids {
            _ = try await bounded.resolve(scope: scope, sessionID: id, allowTerminal: false,
                 isCurrent: { true }, discover: { listed += 1; return ["/another"] },
                 read: { _ in text(id) }, now: { now })
        }
        precondition(listed == 33)
        _ = try await bounded.resolve(scope: scope, sessionID: ids[1], allowTerminal: false,
                 isCurrent: { true }, discover: { listed += 1; return ["/another"] },
                 read: { _ in text(ids[1]) }, now: { now })
        precondition(listed == 33)
        _ = try await bounded.resolve(scope: scope, sessionID: ids[0], allowTerminal: false,
                 isCurrent: { true }, discover: { listed += 1; return ["/another"] },
                 read: { _ in text(ids[0]) }, now: { now })
        precondition(listed == 34)
        print("Steel verified folder cache: scope, fresh reads, 404-only rediscovery, terminal and bounded eviction checks passed")
    }
}
