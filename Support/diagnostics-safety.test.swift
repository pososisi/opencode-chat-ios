// macOS: swiftc Sources/Stores/DiagnosticsStore.swift Support/diagnostics-safety.test.swift -o /tmp/diagnostics-test && /tmp/diagnostics-test
import Foundation

@main struct DiagnosticsSafetyTests {
    @MainActor static func main() {
        let secret = "CANARY_SECRET_abc-123"
        let cases: [(String, String, String)] = [
            ("GET", "/api/session/\(secret)/message", "GET /api/session/:id/message"),
            ("POST", "/api/session/\(secret)/permission/\(secret)/reply", "POST /api/session/:id/permission/:id/reply"),
            ("GET", "/api/fs/read/secret/\(secret)/file.txt", "GET /api/fs/read/:path"),
            ("POST", "/api/integration/\(secret)/connect/key", "POST /api/integration/:id/connect/key"),
            ("GET", "/auth/connect/\(secret)", "GET /auth/connect/:id"),
            (secret, "https://private.example/\(secret)?key=\(secret)", "OTHER /other")
        ]
        for (method, path, expected) in cases {
            let actual = DiagnosticsOperation.openCode(method, path: path)
            precondition(actual == expected)
            precondition(!actual.contains(secret))
        }
        precondition(DiagnosticsOperation.gateway("thread/read") == "thread/read")
        precondition(DiagnosticsOperation.gateway(secret) == "other")

        let malformed = DiagnosticsEntry(timestamp: Date(), engine: .opencode,
            operation: secret, outcome: .failure, httpStatus: -2, durationMs: Int.max)
        let encoded = try! JSONEncoder().encode(malformed)
        precondition(!String(decoding: encoded, as: UTF8.self).contains(secret))
        precondition(malformed.operation == "OTHER /other")
        precondition(malformed.httpStatus == nil && malformed.durationMs == 86_400_000)

        let store = DiagnosticsStore.shared
        store.clear(nil)
        for engine in DiagnosticsEngine.allCases {
            for _ in 0..<130 {
                store.append(DiagnosticsEntry(timestamp: Date(), engine: engine,
                    operation: engine == .opencode ? "GET /api/info" : "status",
                    outcome: .success, httpStatus: 200, durationMs: 10))
            }
            precondition(store.entries.filter { $0.engine == engine }.count == 125)
        }
        precondition(store.entries.count == DiagnosticsEngine.allCases.count * 125)
        store.clear(.codex)
        precondition(store.entries.count == (DiagnosticsEngine.allCases.count - 1) * 125 && !store.entries.contains { $0.engine == .codex })
        store.clear(nil)
        precondition(store.entries.isEmpty)

        precondition(DiagnosticsProcessState.completed("running") == nil)
        let process = DiagnosticsEntry(timestamp: Date(), engine: .opencode, operation: "shell/result",
            outcome: .failure, httpStatus: nil, durationMs: 3000, processState: .exited, exitCode: 1)
        precondition(process.operation == "shell/result" && process.exitCode == 1 && process.httpStatus == nil)
        let invalidExit = DiagnosticsEntry(timestamp: Date(), engine: .opencode, operation: "GET /api/info",
            outcome: .success, httpStatus: 200, durationMs: 10, processState: .exited, exitCode: 255)
        precondition(invalidExit.exitCode == nil && invalidExit.processState == nil)
        store.recordProcessCompletion(engine: .opencode, profileID: nil, observationID: secret,
            state: .exited, exitCode: 1, durationMs: 3000)
        store.recordProcessCompletion(engine: .opencode, profileID: nil, observationID: secret,
            state: .exited, exitCode: 1, durationMs: 3000)
        precondition(store.entries.count == 1 && store.entries[0].outcome == .failure)
        precondition(!String(decoding: try! JSONEncoder().encode(store.entries), as: UTF8.self).contains(secret))
        store.clear(nil)
        let first = UUID(), second = UUID()
        for profile in [first, second] {
            for _ in 0..<130 {
                store.append(DiagnosticsEntry(timestamp: Date(), engine: .opencode, operation: "GET /api/info",
                    outcome: .success, httpStatus: 200, durationMs: 20, profileID: profile))
            }
        }
        precondition(store.entries.count == 250)
        precondition(store.entries.filter { $0.profileID == first }.count == 125)
        precondition(store.entries.filter { $0.profileID == second }.count == 125)
        let delayed = DiagnosticsEntry(timestamp: Date().addingTimeInterval(-1), engine: .opencode, operation: "GET /api/info",
            outcome: .success, httpStatus: 200, durationMs: 1, profileID: first)
        store.clearProfile(first)
        store.append(delayed)
        precondition(store.entries.count == 125 && store.entries.allSatisfy { $0.profileID == second })
        let old = DiagnosticsEntry(timestamp: Date(), engine: .opencode, operation: "GET /api/info",
            outcome: .success, httpStatus: 200, durationMs: 12)
        let legacy = try! JSONDecoder().decode(DiagnosticsEntry.self, from: JSONEncoder().encode(old))
        precondition(legacy.profileID == nil)
        store.append(legacy)
        precondition(store.entries.count == 126 && store.entries.filter { $0.profileID == nil }.count == 1)
        store.clear(nil)
        precondition(store.entries.isEmpty)
        // HTTP requests may finish out of order. Incremental insertion must
        // retain the newest 125 of each profile, regardless of arrival order.
        let reference = Date().addingTimeInterval(2)
        let shuffled = (0..<300).map { ($0 * 71) % 300 }
        for offset in shuffled {
            store.append(DiagnosticsEntry(timestamp: reference.addingTimeInterval(Double(offset)),
                engine: .opencode, operation: "GET /api/info", outcome: .success, httpStatus: 200,
                durationMs: offset, profileID: first))
        }
        precondition(store.entries.map(\.durationMs) == Array((175..<300).reversed()))
        store.clear(nil)
        for offset in 0..<130 {
            store.append(DiagnosticsEntry(timestamp: reference, engine: .codex,
                operation: "status", outcome: .success, httpStatus: 200, durationMs: offset))
        }
        precondition(store.entries.map(\.durationMs) == Array(0..<125), "Equal timestamps retain oldest insertion order")
        store.clear(nil)
        let persisted = UserDefaults.standard.data(forKey: "opened.diagnostics.sanitized.v1")!
        precondition(try! JSONDecoder().decode([DiagnosticsEntry].self, from: persisted).isEmpty)

        // Flood the coalescing writer with newer snapshots, then clear. An
        // earlier save cannot race and restore erased records after a flush.
        let testKey = "opened.diagnostics.test." + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: testKey) }
        let writer = DiagnosticsPersistence(storageKey: testKey)
        for offset in 0..<1000 {
            writer.enqueue([DiagnosticsEntry(timestamp: Date(), engine: .codex,
                operation: "status", outcome: .success, httpStatus: 200, durationMs: offset)])
        }
        writer.flush()
        let latest = try! JSONDecoder().decode([DiagnosticsEntry].self,
            from: UserDefaults.standard.data(forKey: testKey)!)
        precondition(latest.count == 1 && latest[0].durationMs == 999)
        writer.enqueue([])
        writer.flush()
        let erased = try! JSONDecoder().decode([DiagnosticsEntry].self,
            from: UserDefaults.standard.data(forKey: testKey)!)
        precondition(erased.isEmpty)
        print("Diagnostics privacy, per-profile ring, legacy entries, out-of-order requests, coalesced persistence and selective clear checks passed.")
    }
}
