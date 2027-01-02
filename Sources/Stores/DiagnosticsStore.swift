import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#endif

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
    case success, failure, cancelled, unknown
}

enum DiagnosticsRunState: String, Codable, Sendable {
    case completed, failed, interrupted, unknown

    var outcome: DiagnosticsOutcome {
        switch self {
        case .completed: return .success
        case .failed: return .failure
        case .interrupted: return .cancelled
        case .unknown: return .unknown
        }
    }
}

enum DiagnosticsRunStage: String, Codable, Sendable { case submission, runtime, status }
enum DiagnosticsFailureSource: String, Codable, Sendable { case api_poll, api_sse, native_receipt, local }

/// The gateway sends only known classes and routing metadata. Validate again at
/// the device boundary; never accept arbitrary provider error text for export.
struct DiagnosticsRunDetail: Codable, Sendable {
    let state: DiagnosticsRunState
    let stage: DiagnosticsRunStage
    let selectedModel: String?
    let selectedProvider: String?
    let runtimeModel: String?
    let runtimeProvider: String?
    let reason: String?
    let source: DiagnosticsFailureSource?
    let providerStatus: Int?
    let hermesStatus: Int?
    let tokenLimit: Int?
    let requestedTokens: Int?

    private static let reasons: Set<String> = [
        "model_temporarily_unavailable", "model_not_found", "model_entitlement", "auth", "auth_permanent", "billing", "billing_unverified", "free_plan_limit", "usage_window",
        "rate_limit", "upstream_rate_limit", "upstream_blocked", "region_blocked", "overloaded", "server_error", "timeout", "ssl_cert_verification",
        "context_overflow", "payload_too_large", "image_too_large", "image_corrupt", "content_policy_blocked", "provider_policy_blocked", "data_policy_denied",
        "guardrail_blocked", "format_error", "role_alternation", "invalid_encrypted_content", "multimodal_tool_content_unsupported", "reasoning_mandatory",
        "reasoning_configuration", "thinking_signature", "long_context_tier", "oauth_long_context_beta_forbidden", "llama_cpp_grammar_pattern", "incomplete_response",
        "empty_response", "invalid_response", "malformed_tool_call", "truncated", "loop_error", "interpreter_shutdown", "session_busy", "gateway_connection", "host_error",
        "workspace_unavailable", "launch_credentials_unavailable", "local_runtime_unavailable", "disk_full", "iteration_budget_exhausted",
        "hermes_timeout", "hermes_unavailable", "hermes_http_error", "missing_run_id", "run_not_retained", "run_unknown", "no_details"
    ]
    private static func label(_ raw: String?) -> String? {
        guard let raw, raw.utf8.count <= 120,
              raw == "Custom API" || raw.range(of: #"^[A-Za-z0-9][A-Za-z0-9._/-]{0,119}$"#, options: .regularExpression) != nil,
              !raw.contains(".."), !raw.hasSuffix("/"),
              raw.range(of: #"/{2}|(?:^|/)(?:sk[-_]|rk[-_]|gsk_|gh[pousr]_|github_pat_|xox[baprs]-|xapp-|hf_|glpat-|npm_|pypi-|AIza|AKIA|ASIA|ya29[._-]|Bearer|apikey|token|password|secret)|[A-Za-z0-9_]{25,}|(?:^|[-_/])[0-9a-f]{16,}(?:$|[-_/])|[0-9]{16,}"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return raw
    }

    var sanitized: Self {
        let limit = tokenLimit.flatMap { (1...100_000_000).contains($0) ? $0 : nil }
        let safeReason: String? = (state == .completed || state == .interrupted) ? nil : (reason.flatMap { Self.reasons.contains($0) ? $0 : nil } ?? "no_details")
        return Self(state: state, stage: stage,
            selectedModel: Self.label(selectedModel), selectedProvider: Self.label(selectedProvider),
            runtimeModel: Self.label(runtimeModel), runtimeProvider: Self.label(runtimeProvider),
            reason: safeReason, source: safeReason == nil ? nil : source,
            providerStatus: safeReason == nil ? nil : providerStatus.flatMap { (400...599).contains($0) ? $0 : nil },
            hermesStatus: safeReason == nil ? nil : hermesStatus.flatMap { (400...599).contains($0) ? $0 : nil },
            tokenLimit: safeReason == nil ? nil : limit,
            requestedTokens: safeReason == nil || limit == nil ? nil : requestedTokens.flatMap { (1...100_000_000).contains($0) ? $0 : nil })
    }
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

/// A deliberately closed schema: all operation names are constants. Never
/// preserve request URLs, prompts, response bodies, free-text errors or IDs.
enum DiagnosticsOperation {
    static let rpc: Set<String> = [
        "health", "presence", "challenge", "pair", "rpc", "status", "login", "diagnostics/logs", "backup/credentials", "gateway/start", "unknown",
        "account/read", "account/logout", "account/rateLimits/read", "model/list",
        "thread/list", "thread/read", "thread/start", "thread/resume",
        "turn/start", "turn/interrupt", "turn/result", "project/create", "provider/status",
        "provider/save", "provider/delete", "provider/select", "hermes/provider/status", "hermes/provider/save", "hermes/provider/select", "hermes/provider/delete", "egm/pluginToggle", "egm/options", "egm/start", "egm/status", "egm/cancel", "command/exec",
        "ensemble/memberStatus", "ensemble/memberCapabilities", "ensemble/codex/loginStart", "ensemble/codex/loginStatus", "ensemble/codex/loginCancel", "ensemble/codex/providerStatus", "ensemble/codex/providerSave", "ensemble/codex/providerUseChatGPT",
        "ensemble/claude/apiStatus", "ensemble/claude/apiSave", "ensemble/claude/apiRemove", "ensemble/claude/loginStart", "ensemble/claude/loginStatus", "ensemble/claude/loginSubmit", "ensemble/claude/loginCancel",
        "claude/auth/status", "claude/auth/apiKey", "claude/auth/removeAPIKey", "claude/auth/loginCapabilities", "claude/auth/loginStart", "claude/auth/loginStatus", "claude/auth/loginSubmit", "claude/auth/loginCancel",
        "ensemble/opencode/catalog", "ensemble/opencode/modelSelect", "ensemble/opencode/providerSave",
        "ensemble/opencode/providerDetails", "ensemble/opencode/providerUpdate",
        "workspace/list", "workspace/read", "workspace/write", "workspace/createDirectory", "workspace/obsidianVault",
        "workspace/directory", "workspace/video", "workspace/mediaStart", "workspace/mediaChunk", "workspace/mediaFinish", "workspace/mediaCancel", "workspace/mediaThumbnail", "workspace/importStart", "workspace/importChunk", "workspace/importFinish", "workspace/importCancel", "fs/readDirectory", "fs/readFile",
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

    // Request logging is on every polling path. Precompute only the closed
    // schema; never cache arbitrary incoming routes or retain IDs/secrets.
    private static let routeTemplates = routes.map { ($0, $0.split(separator: "/", omittingEmptySubsequences: true)) }
    private static let allowedOpenCode = Set(verbs.union(["OTHER"]).flatMap { verb in routes.map { verb + " " + $0 } })

    static func gateway(_ method: String) -> String {
        rpc.contains(method) ? method : "other"
    }

    static func openCode(_ method: String, path: String) -> String {
        let verb = verbs.contains(method) ? method : "OTHER"
        // A file route can contain an arbitrary number of path segments.
        if path.hasPrefix("/api/fs/read/") { return verb + " /api/fs/read/:path" }
        let requested = path.split(separator: "/", omittingEmptySubsequences: true)
        for (route, template) in routeTemplates {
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
        return allowedOpenCode.contains(operation) ? operation : "OTHER /other"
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
    let run: DiagnosticsRunDetail?

    init(timestamp: Date, engine: DiagnosticsEngine, operation: String, outcome: DiagnosticsOutcome, httpStatus: Int?, durationMs: Int, profileID: UUID? = nil, processState: DiagnosticsProcessState? = nil, exitCode: Int? = nil, run: DiagnosticsRunDetail? = nil) {
        self.timestamp = timestamp
        self.engine = engine
        self.profileID = profileID
        let validatedOperation = DiagnosticsOperation.validated(operation, engine: engine)
        self.operation = validatedOperation
        let safeRun = engine == .hermes && validatedOperation == "turn/result" ? run?.sanitized : nil
        self.run = safeRun
        self.outcome = safeRun?.state.outcome ?? outcome
        self.httpStatus = safeRun == nil ? httpStatus.flatMap { (100...599).contains($0) ? $0 : nil } : nil
        self.durationMs = min(86_400_000, max(0, durationMs))
        self.processState = validatedOperation == "shell/result" ? processState : nil
        self.exitCode = validatedOperation == "shell/result" ? exitCode.flatMap { (-255...255).contains($0) ? $0 : nil } : nil
    }

    // Re-validate persisted values, including typed run metadata.
    var sanitized: Self {
        var value = Self(timestamp: timestamp, engine: engine, operation: operation, outcome: outcome,
                         httpStatus: httpStatus, durationMs: durationMs, profileID: profileID, processState: processState, exitCode: exitCode, run: run)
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

/// Saving the bounded diagnostic ring used to encode and copy the entire
/// history on the main actor for every HTTP response. Only one serial worker
/// writes snapshots now. While it works, newer snapshots replace the pending
/// one, but the newest state (including clears) is always written last.
final class DiagnosticsPersistence: @unchecked Sendable {
    private let queue = DispatchQueue(label: "opened.diagnostics.persistence", qos: .utility)
    private let lock = NSLock()
    private let storageKey: String
    private var pending: [DiagnosticsEntry]?
    private var draining = false

    init(storageKey: String) { self.storageKey = storageKey }

    func enqueue(_ entries: [DiagnosticsEntry]) {
        lock.lock()
        pending = entries
        let start = !draining
        if start {
            draining = true
            queue.async { self.drain() }
        }
        lock.unlock()
    }

    private func drain() {
        while true {
            lock.lock()
            guard let snapshot = pending else {
                draining = false
                lock.unlock()
                return
            }
            pending = nil
            lock.unlock()
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: storageKey)
            }
        }
    }

    /// Explicit log erasure is rare and must not leave an old snapshot on disk.
    /// Never called by the HTTP logging/polling path.
    func flush() { queue.sync {} }
}

@MainActor
final class DiagnosticsStore: ObservableObject {
    static let shared = DiagnosticsStore()
    private static let storageKey = "opened.diagnostics.sanitized.v1"
    private static let limit = 125
    private let persistence = DiagnosticsPersistence(storageKey: "opened.diagnostics.sanitized.v1")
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
        #if canImport(UIKit)
        // The diagnostic singleton lives for the process lifetime. Flush the
        // bounded latest snapshot during backgrounding, before iOS can suspend
        // the worker. Do not keep the store or any private request data here.
        let writer = persistence
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                               object: nil, queue: .main) { _ in writer.flush() }
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification,
                                               object: nil, queue: .main) { _ in writer.flush() }
        #endif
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
        // entries is already sorted and bounded per bucket. Inserting in
        // order avoids an O(n log n) full sort plus a newly allocated count
        // dictionary on every request; ties keep old entries first as before.
        let insertion = entries.firstIndex { $0.timestamp < entry.timestamp } ?? entries.endIndex
        var ring = entries
        ring.insert(entry, at: insertion)
        var count = 0
        if let overflow = ring.firstIndex(where: {
            guard $0.bucket == entry.bucket else { return false }
            count += 1
            return count > Self.limit
        }) {
            if overflow == insertion { return }
            ring.remove(at: overflow)
        }
        entries = ring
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
        persistence.flush()
    }

    func clearProfile(_ profileID: UUID) {
        profileClearedAt[profileID] = Date()
        entries.removeAll { $0.profileID == profileID }
        save()
        persistence.flush()
    }

    private func save() {
        persistence.enqueue(entries)
    }
}
