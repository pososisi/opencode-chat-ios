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
        precondition(store.entries.count == 500)
        store.clear(.codex)
        precondition(store.entries.count == 375 && !store.entries.contains { $0.engine == .codex })
        store.clear(nil)
        precondition(store.entries.isEmpty)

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
        print("Diagnostics privacy, per-profile ring, legacy entries and selective clear checks passed.")
    }
}
