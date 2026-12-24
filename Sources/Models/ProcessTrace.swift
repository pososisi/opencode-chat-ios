import Foundation

/// A local projection of engine-reported events, inspired by the expandable
/// Tool and Task components in Vercel AI Elements. No diagnostic service or
/// extra model call is involved. Hidden reasoning is never copied here.
enum ProcessTrace {
    enum FieldKind: String, Codable, Hashable {
        case tool, model, target, request, response, error, exitCode, plan, summary, attachments, agent, resultSize, changeCount, status, tokens, diff
        var persistable: Bool {
            switch self {
            case .tool, .model, .exitCode, .resultSize, .changeCount, .tokens: return true
            default: return false
            }
        }
        var monospace: Bool { [.tool, .target, .exitCode, .diff].contains(self) }
    }

    struct Field: Hashable, Codable, Identifiable {
        let kind: FieldKind
        let value: String
        var id: String { kind.rawValue + "|" + value }
        var isArchiveSafe: Bool {
            guard kind.persistable else { return false }
            switch kind {
            case .tool, .model: return ProcessTrace.name(value) == value
            default: return Int(value) != nil
            }
        }
    }

    enum Outcome: String, Codable, Hashable { case running, completed, failed, interrupted, unknown }

    private static let secretPattern = [
        #"(?is)-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----"#,
        #"(?i)\b(?:sk-[A-Za-z0-9_-]{12,}|gh[pousr]_[A-Za-z0-9_]{12,}|github_pat_[A-Za-z0-9_]{12,}|xox[baprs]-[A-Za-z0-9-]{12,})\b"#,
        #"(?i)\bBearer\s+[^\s,;"']+"#,
        #"(?i)(?:api[_-]?key|access[_-]?token|refresh[_-]?token|authorization|password|client[_-]?secret|secret|token)\s*[:=]\s*(?:"[^"]+"|'[^']+'|[^\s,;]+)"#,
        #"(?i)https?://[^\s/@]+:[^\s/@]+@"#,
        #"(?i)(?:--(?:api-key|token|password|header|secret)\s+)(?:"[^"]+"|'[^']+'|[^\s]+)"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static let lock = NSLock()
    private static var redactionAt = Date.distantPast
    private static var knownSecrets: Set<String> = []

    private static func secrets() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        if Date().timeIntervalSince(redactionAt) > 30 {
            knownSecrets = KeychainStore.backupRedactionValues().filter { $0.count >= 6 }
            redactionAt = Date()
        }
        return knownSecrets
    }

    static func text(_ text: String?, limit: Int = 1600) -> String? {
        guard let text, !text.isEmpty else { return nil }
        var value = String(text.prefix(max(limit * 2, 2048)))
        // The removed bytes never become part of the UI or disk cache.
        for secret in secrets() where !secret.isEmpty {
            value = value.replacingOccurrences(of: secret, with: "[REDACTED]")
        }
        // Hide even an incomplete PEM before truncating a preview.
        if let begin = value.range(of: "-----BEGIN ", options: .caseInsensitive),
           value[begin.lowerBound...].prefix(100).uppercased().contains("PRIVATE KEY") {
            value = String(value[..<begin.lowerBound]) + "[REDACTED]"
        }
        for regex in secretPattern {
            value = regex.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "[REDACTED]")
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.count > limit { return String(value.prefix(limit)) + "…" }
        return value
    }

    static func name(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 128,
              value.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "_-.:/+@ ".unicodeScalars.contains($0) }),
              let safe = text(value, limit: 128), safe == value else { return nil }
        return safe
    }

    private static func confidentialPath(_ value: String) -> Bool {
        value.lowercased().split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains { part in
            let p = String(part)
            return p.hasPrefix(".env") || p == ".ssh" || p == ".aws" || p == ".gnupg" || p == ".codex" ||
                p == ".claude" || p == ".hermes" || p == ".opened-chat" || p == ".netrc" || p == ".npmrc" ||
                p == "auth.json" || p == "credentials" || p.contains("private_key") || p.hasSuffix(".pem") ||
                p.hasSuffix(".key") || p.hasSuffix(".pfx") || p.hasSuffix(".p12")
        }
    }

    static func field(_ kind: FieldKind, _ value: String?, limit: Int = 1600) -> Field? {
        if kind == .target, let value, confidentialPath(value) { return nil }
        if kind == .model || kind == .tool {
            return name(value).map { .init(kind: kind, value: $0) }
        }
        return text(value, limit: limit).map { .init(kind: kind, value: $0) }
    }

    static func outcome(_ status: String?, executing: Bool, failed: Bool = false) -> Outcome {
        if failed || ["failed", "error", "declined", "denied", "rejected"].contains(status ?? "") { return .failed }
        if ["interrupted", "cancelled", "canceled", "aborted", "stopped", "skipped"].contains(status ?? "") { return .interrupted }
        if executing || ["pending", "running", "inProgress", "streaming", "queued", "stopping"].contains(status ?? "") { return .running }
        if ["completed", "complete", "success", "succeeded", "exited", "finished"].contains(status ?? "") { return .completed }
        return .unknown
    }

    static func display(_ value: Any?, depth: Int = 0) -> String? {
        guard depth < 4, let value else { return nil }
        if let str = value as? String { return text(str) }
        if let num = value as? NSNumber { return num.stringValue }
        if let json = value as? JSONValue {
            switch json {
            case .object(let map): return display(map.mapValues { $0 as Any }, depth: depth + 1)
            case .array(let values): return display(values.map { $0 as Any }, depth: depth + 1)
            default: return text(json.stringValue)
            }
        }
        if let array = value as? [Any] {
            let parts = array.prefix(12).compactMap { display($0, depth: depth + 1) }
            return text(parts.joined(separator: "\n"), limit: 1600)
        }
        if let map = value as? [String: Any] {
            let hidden = ["key", "token", "password", "secret", "api_key", "apikey", "authorization", "cookie", "headers", "access_token", "refresh_token", "data", "base64", "reasoning", "thinking", "signature", "system"]
            let parts = map.keys.sorted().prefix(16).compactMap { key -> String? in
                if hidden.contains(key.lowercased()) { return nil }
                guard let v = display(map[key], depth: depth + 1) else { return nil }
                return key + ": " + v
            }
            return text(parts.joined(separator: "\n"), limit: 1600)
        }
        return nil
    }

    private static func target(_ input: [String: Any]) -> String? {
        for k in ["file_path", "filePath", "filepath", "path", "directory", "cwd", "pattern", "query", "url"] {
            if let value = display(input[k]), !value.isEmpty { return value }
        }
        return nil
    }

    static func toolFields(name tool: String, input: [String: Any], output: Any?, error: Any?, exit: Any? = nil) -> [Field] {
        var result: [Field] = []
        if let item = field(.tool, tool) { result.append(item) }
        let destination = target(input)
        let command = ["command", "cmd", "description", "query", "pattern", "action", "prompt", "url"].compactMap { display(input[$0]) }.first
        let sensitive = (destination.map(confidentialPath) ?? false) || (command.map(confidentialPath) ?? false)
        if !sensitive {
            if let destination, let item = field(.target, destination, limit: 250) { result.append(item) }
            // Only task-relevant parameters, not arbitrary raw tool arguments.
            if let command, command != destination, let item = field(.request, command, limit: 1000) { result.append(item) }
            if let resultText = display(output), let item = field(.response, resultText, limit: 1600) { result.append(item) }
            if let errorText = display(error), let item = field(.error, errorText, limit: 1000) { result.append(item) }
        }
        if let value = exit.flatMap({ display($0) }), let number = Int(value), let item = field(.exitCode, String(number)) { result.append(item) }
        if let value = output as? String, let item = field(.resultSize, String(value.count)) { result.append(item) }
        return result
    }

    static func openCodeFields(_ part: OpenCodeMessage.ContentPart) -> [Field] {
        let map = part.state?.input?.objectValue?.mapValues { $0 as Any } ?? [:]
        return toolFields(name: part.toolName, input: map,
            output: part.state?.output ?? part.state?.content ?? part.text.map(JSONValue.string),
            error: part.state?.error, exit: part.state?.metadata?.objectValue?["exitCode"] ?? part.state?.metadata?.objectValue?["exit"])
    }

    static func preview(_ fields: [Field]) -> String? {
        for kind in [FieldKind.target, .request, .summary, .response, .agent, .tool] {
            if let value = fields.first(where: { $0.kind == kind })?.value {
                return text(value.replacingOccurrences(of: "\n", with: " "), limit: 170)
            }
        }
        return nil
    }

    static func codexFields(item: CodexJSON, type: String, tool: String) -> [Field] {
        switch type {
        case "userMessage":
            let content = item["content"] as? [CodexJSON] ?? []
            let request = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            var fields = [field(.request, request)].compactMap { $0 }
            let attached = content.filter { ["image", "localImage", "file"].contains($0["type"] as? String ?? "") }.count
            if attached > 0 { fields.append(.init(kind: .attachments, value: String(attached))) }
            return fields
        case "agentMessage":
            return [field(.model, item["model"] as? String), field(.response, ChatContextTitle.stripping(from: item["text"] as? String ?? ""), limit: 2000)].compactMap { $0 }
        case "reasoning":
            // The backend's explicitly exposed summary only. Never use
            // reasoning.content, hidden thinking, encrypted or raw tokens.
            let summary = (item["summary"] as? [String]) ?? (item["summary"] as? [CodexJSON] ?? []).compactMap { $0["text"] as? String }
            return [field(.summary, summary.joined(separator: "\n"), limit: 700)].compactMap { $0 }
        case "commandExecution":
            return toolFields(name: "command", input: ["command": item["command"] ?? "", "cwd": item["cwd"] ?? ""],
                output: item["aggregatedOutput"] ?? item["output"], error: item["error"], exit: item["exitCode"])
        case "fileChange":
            let changes = item["changes"] as? [CodexJSON] ?? []
            let paths = changes.compactMap { ($0["path"] as? String).flatMap { text($0, limit: 250) } }.filter { !confidentialPath($0) }
            var fields = [field(.tool, item["tool"] as? String ?? "fileChange"), field(.target, paths.prefix(12).joined(separator: "\n"))].compactMap { $0 }
            if !changes.isEmpty { fields.append(.init(kind: .changeCount, value: String(changes.count))) }
            let diffs = changes.compactMap { change -> String? in
                guard let path = change["path"] as? String, !confidentialPath(path),
                      let diff = change["diff"] as? String, !diff.isEmpty else { return nil }
                return path + "\n" + diff
            }
            if !diffs.isEmpty, let excerpt = field(.diff, diffs.prefix(4).joined(separator: "\n\n"), limit: 2400) {
                fields.append(excerpt)
            }
            if let trace = item["openedTrace"] as? CodexJSON {
                fields.append(contentsOf: adapterFields(trace))
            }
            return fields
        case "webSearch":
            let action = item["action"] as? CodexJSON ?? [:]
            return toolFields(name: "webSearch", input: ["query": item["query"] ?? action["query"] ?? "",
                "url": action["url"] ?? "", "action": action["type"] ?? ""], output: nil, error: item["error"])
        case "plan":
            return [field(.plan, display(item["text"] ?? item["plan"]), limit: 1500)].compactMap { $0 }
        case "agentCommentary":
            return [field(.summary, item["text"] as? String, limit: 1200)].compactMap { $0 }
        case "teamStart":
            let members = (item["members"] as? [String] ?? []).compactMap(name)
            return [field(.tool, "Ensemble"), field(.agent, members.joined(separator: ", "))].compactMap { $0 }
        case "contextCompaction", "enteredReviewMode", "exitedReviewMode":
            return []
        default:
            let args = (item["arguments"] as? CodexJSON) ?? (item["input"] as? CodexJSON) ?? [:]
            var fields = toolFields(name: tool, input: args, output: item["result"] ?? item["contentItems"] ?? item["output"], error: item["error"], exit: item["exitCode"])
            if let server = item["server"] as? String, let value = field(.agent, server) { fields.append(value) }
            if let trace = item["openedTrace"] as? CodexJSON { fields.append(contentsOf: adapterFields(trace)) }
            if let agents = item["receiverThreadIds"] as? [String], !agents.isEmpty {
                fields.append(.init(kind: .agent, value: String(agents.count)))
            }
            return fields
        }
    }

    private static func adapterFields(_ trace: CodexJSON) -> [Field] {
        [field(.target, trace["target"] as? String), field(.request, trace["request"] as? String),
         field(.response, trace["resultPreview"] as? String), field(.error, trace["errorPreview"] as? String),
         field(.resultSize, display(trace["resultCharacters"]))].compactMap { $0 }
    }
}
