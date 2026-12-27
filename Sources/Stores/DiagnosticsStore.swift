import Foundation
import Combine

enum DiagnosticsEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case opencode, codex, claude, hermes, ensemble
    var id: String { rawValue }
    var title: String {
        switch self {
        case .opencode: return "OpenCode"
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .hermes: return "Hermes Agent"
        case .ensemble: return "Ensemble"
        }
    }
}

enum DiagnosticsOutcome: String, Codable, Sendable {
    case success, failure, cancelled
}

enum DiagnosticsProcessState: String, Codable, Sendable {
    case exited, timeout, killed, unknown

    static func completed(_ raw: String) -> Self? {
        switch raw {
        case "running": return nil
        case "exited", "finished": return .exited
        case "timeout": return .timeout
        case "killed": return .killed
        default: return .unknown
        }
    }
}

/// A deliberately closed schema: all operation names are constants picked by the
/// client. Never preserve a request URL, parameters, error description or ID.
enum DiagnosticsOperation {
    static let rpc: Set<String> = [
        "health", "presence", "challenge", "pair", "rpc", "status", "login", "diagnostics/logs", "backup/credentials", "gateway/start", "unknown",
        "account/read", "account/logout", "account/rateLimits/read", "model/list",
        "thread/list", "thread/read", "thread/start", "thread/resume",
        "turn/start", "turn/interrupt", "project/create", "provider/status",
        "provider/save", "provider/delete", "provider/select", "hermes/provider/status", "hermes/provider/save", "hermes/provider/select", "hermes/provider/delete", "command/exec",
        "workspace/list", "workspace/read", "workspace/write", "workspace/createDirectory",
        "workspace/directory", "workspace/video", "workspace/mediaStart", "workspace/mediaChunk", "workspace/mediaFinish", "workspace/mediaCancel", "workspace/mediaThumbnail", "fs/readDirectory", "fs/readFile",
        "terminal/start", "terminal/status", "terminal/write", "terminal/stop",
        "plugin/list", "plugin/catalog", "plugin/action", "plugin/actionStatus",
        "integration/status", "integration/configuration", "integration/save",
        "integration/delete", "integration/toggle", "integration/execute", "integration/actionStatus",
        "xtool/enable", "xtool/disable", "xtool/setup", "xtool/setupStatus",
        "xtool/importStart", "xtool/importChunk", "xtool/importFinish", "xtool/importCancel",
        "xtool/start", "xtool/status", "xtool/pending", "xtool/feather"
    ]
    static let verbs: Set<String> = ["GET", "POST", "PATCH", "PUT", "DELETE", "HEAD"]
    static let routes: [String] = [
        "/api/info", "/api/project", "/api/project/:id", "/api/provider", "/api/model",
        "/api/model/default", "/api/integration", "/api/integration/:id/connect/key",
        "/api/session", "/api/session/:id", "/api/session/:id/model",
        "/api/session/:id/message", "/api/session/:id/permission",
        "/api/session/:id/permission/:id/reply", "/api/session/:id/question",
        "/api/session/:id/question/:id/reply", "/api/session/:id/question/:id/reject",
        "/api/session/:id/form", "/api/session/:id/form/:id", "/api/session/:id/form/:id/reply",
        "/api/session/:id/interrupt", "/api/session/:id/prompt", "/api/session/:id/command",
        "/api/session/:id/shell", "/api/experimental/session/import",
        "/api/experimental/session/:id/export", "/api/experimental/session/:id/instructions/entries/:id",
        "/api/command", "/api/fs/find", "/api/fs/list", "/api/fs/read/:path",
        "/api/experimental/fs/write", "/api/shell", "/api/shell/:id", "/api/shell/:id/output",
        "/api/websearch", "/api/mcp", "/api/credential", "/api/credential/:id",
        "/api/credential/:id/activate", "/api/config", "/api/location/reload",
        "/auth/connect/:id", "/other"
    ]

    static func gateway(_ method: String) -> String {
        rpc.contains(method) ? method : "other"
    }

    static func openCode(_ method: String, path: String) -> String {
        let verb = verbs.contains(method) ? method : "OTHER"
        // A file route can contain an arbitrary number of path segments.
        if path.hasPrefix("/api/fs/read/") { return verb + " /api/fs/read/:path" }
        let requested = path.split(separator: "/", omittingEmptySubsequences: true)
        for route in routes {
            let template = route.split(separator: "/", omittingEmptySubsequences: true)
            if template.count == requested.count && zip(template, requested).allSatisfy({ pair in
                pair.0 == ":id" || pair.0 == pair.1
            }) {
                return verb + " " + route
            }
        }
        return verb + " /other"
    }

    static func validated(_ operation: String, engine: DiagnosticsEngine) -> String {
        if operation == "shell/result" { return operation }
        guard engine == .opencode else { return gateway(operation) }
        let allowed = (verbs.union(["OTHER"])).contains { verb in
            routes.contains { operation == verb + " " + $0 }
        }
        return allowed ? operation : "OTHER /other"
    }
}

struct DiagnosticsEntry: Codable, Identifiable, Sendable {
    var id = UUID()
    let timestamp: Date
    let engine: DiagnosticsEngine
    let profileID: UUID?
    let operation: String
    let outcome: DiagnosticsOutcome
    let httpStatus: Int?
    let durationMs: Int
    let processState: DiagnosticsProcessState?
    let exitCode: Int?

    init(timestamp: Date, engine: DiagnosticsEngine, operation: String, outcome: DiagnosticsOutcome, httpStatus: Int?, durationMs: Int, profileID: UUID? = nil, processState: DiagnosticsProcessState? = nil, exitCode: Int? = nil) {
        self.timestamp = timestamp
        self.engine = engine
        self.profileID = profileID
        let validatedOperation = DiagnosticsOperation.validated(operation, engine: engine)
        self.operation = validatedOperation
        self.outcome = outcome
        self.httpStatus = httpStatus.flatMap { (100...599).contains($0) ? $0 : nil }
        self.durationMs = min(86_400_000, max(0, durationMs))
        self.processState = validatedOperation == "shell/result" ? processState : nil
        self.exitCode = validatedOperation == "shell/result" ? exitCode.flatMap { (-255...255).contains($0) ? $0 : nil } : nil
    }

    // Re-validate even persisted values; no untrusted string reaches the UI.
    var sanitized: Self {
        var value = Self(timestamp: timestamp, engine: engine, operation: operation, outcome: outcome,
                         httpStatus: httpStatus, durationMs: durationMs, profileID: profileID, processState: processState, exitCode: exitCode)
        value.id = id
        return value
    }
}

struct DiagnosticsBucket: Hashable {
    let engine: DiagnosticsEngine
    let profileID: UUID?
}

extension DiagnosticsEntry {
    var bucket: DiagnosticsBucket { DiagnosticsBucket(engine: engine, profileID: profileID) }
}

struct DiagnosticsRequest: Sendable {
    private let timestamp = Date()
    private let started = ProcessInfo.processInfo.systemUptime
    let engine: DiagnosticsEngine
    let profileID: UUID?
    let operation: String

    init(engine: DiagnosticsEngine, operation: String, profileID: UUID? = nil) {
        self.engine = engine
        self.profileID = profileID
        self.operation = DiagnosticsOperation.validated(operation, engine: engine)
    }

    func finish(_ outcome: DiagnosticsOutcome, httpStatus: Int?) {
        let duration = Int(min(86_400, max(0, ProcessInfo.processInfo.systemUptime - started)) * 1000)
        let entry = DiagnosticsEntry(timestamp: timestamp, engine: engine, operation: operation,
                                    outcome: outcome, httpStatus: httpStatus, durationMs: duration, profileID: profileID)
        Task { @MainActor in DiagnosticsStore.shared.append(entry) }
    }
}

@MainActor
final class DiagnosticsStore: ObservableObject {
    static let shared = DiagnosticsStore()
    private static let storageKey = "opened.diagnostics.sanitized.v1"
    private static let limit = 125
    @Published private(set) var entries: [DiagnosticsEntry]
    private var clearedAt: [DiagnosticsEngine: Date] = [:]
    private var profileClearedAt: [UUID: Date] = [:]
    private var allClearedAt = Date.distantPast
    // Only used in memory to deduplicate a terminal's last poll. Never saved
    // or displayed with the record; bounded independently of the log ring.
    private var observedProcessKeys: Set<String> = []

    private init() {
        let saved = UserDefaults.standard.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([DiagnosticsEntry].self, from: $0) } ?? []
        entries = Self.trim(saved.map(\.sanitized))
    }

    private static func trim(_ values: [DiagnosticsEntry]) -> [DiagnosticsEntry] {
        var counts: [DiagnosticsBucket: Int] = [:]
        let sorted = values.sorted { $0.timestamp > $1.timestamp }
        return sorted.filter { entry in
            let bucket = entry.bucket
            let count = counts[bucket, default: 0]
            guard count < limit else { return false }
            counts[bucket] = count + 1
            return true
        }
    }

    func append(_ entry: DiagnosticsEntry) {
        guard entry.timestamp >= allClearedAt,
              entry.timestamp >= clearedAt[entry.engine, default: .distantPast] else { return }
        if let profileID = entry.profileID,
           entry.timestamp < profileClearedAt[profileID, default: .distantPast] { return }
        entries = Self.trim(entries + [entry])
        save()
    }

    func recordProcessCompletion(engine: DiagnosticsEngine, profileID: UUID?, observationID: String,
                                 state: DiagnosticsProcessState, exitCode: Int?, durationMs: Int) {
        guard !observationID.isEmpty, observationID.utf8.count <= 128 else { return }
        let key = engine.rawValue + "|" + (profileID?.uuidString ?? "") + "|" + observationID
        if observedProcessKeys.count >= 1024 { observedProcessKeys.removeAll(keepingCapacity: true) }
        guard observedProcessKeys.insert(key).inserted else { return }
        let outcome: DiagnosticsOutcome
        if state == .killed { outcome = .cancelled }
        else if state == .exited && exitCode == 0 { outcome = .success }
        else { outcome = .failure }
        append(.init(timestamp: Date(), engine: engine, operation: "shell/result",
                     outcome: outcome, httpStatus: nil, durationMs: durationMs,
                     profileID: profileID, processState: state, exitCode: exitCode))
    }

    func clear(_ engine: DiagnosticsEngine?) {
        if let engine { clearedAt[engine] = Date() }
        else { allClearedAt = Date() }
        entries.removeAll { engine == nil || $0.engine == engine }
        save()
    }

    func clearProfile(_ profileID: UUID) {
        profileClearedAt[profileID] = Date()
        entries.removeAll { $0.profileID == profileID }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
