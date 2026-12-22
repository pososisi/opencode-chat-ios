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
        print("Diagnostics privacy and ring checks passed.")
    }
}
