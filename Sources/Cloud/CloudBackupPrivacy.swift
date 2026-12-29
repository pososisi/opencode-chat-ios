import Foundation

@MainActor
enum CloudBackupPrivacy {
    private static var knownSecrets: Set<String> = []
    static func begin() { knownSecrets = KeychainStore.backupRedactionValues() }
    static func end() { knownSecrets.removeAll() }
    // Known secret file names, credential directories, and dependency caches
    // are deliberately outside the portable source-project backup.
    static func excluded(_ name: String) -> Bool {
        let n = name.lowercased()
        if n == ".reverse-api" || n.hasSuffix(".har") || n.hasSuffix(".har.gz") || n.hasSuffix(".har.zip") { return true }
        if n == ".env.example" || n == ".env.sample" || n == ".env.template" { return false }
        if TelegramSessionAttachment.sensitiveName(n) || n.hasSuffix(".session") ||
            n.hasSuffix(".session-journal") || n.hasSuffix(".session-wal") || n.hasSuffix(".session-shm") ||
            ["telegram-session.json", "telegram_session.json", "session.string", "session_string.txt"].contains(n) { return true }
        if n.hasPrefix(".opened-backup-") || n.hasPrefix(".opened-restore-") || n == ".opened-chat-restored" || n.hasPrefix(".env") || n.hasSuffix(".pem") || n.hasSuffix(".p12") || n.hasSuffix(".pfx") ||
            n.hasSuffix(".key") || n.hasSuffix(".mobileprovision") || n.hasSuffix(".keystore") ||
            n.hasSuffix(".jks") || n.contains("credential") || n.contains("secret") ||
            n.hasPrefix("id_rsa") || n.hasPrefix("id_ed25519") { return true }
        return [".git",".ssh",".gnupg",".aws",".azure",".config",".codex",".claude",".hermes",".ensemble",".opened-chat",
                ".npmrc",".netrc",".pypirc",".docker","auth.json","settings.local.json",".git-credentials",".envrc",".secrets",
                "node_modules",".build","deriveddata","__pycache__",".venv",".cache",".local",".kube",".terraform",".gnupg"].contains(n)
    }

    static func validComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") &&
        !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    private static let confidentialFields: Set<String> = ["key","token","apikey","api_key","password","secret","serverurl","servertoken","authorization","cookie","clientsecret","privatekey","speechmaticskey","deepgramkey","localapis","accesstoken","refreshtoken","app_hash","api_hash","auth_key","authkey"]
    private static func sensitiveField(_ name: String) -> Bool {
        confidentialFields.contains(name.lowercased()) ||
        name.range(of: #"(?i)^(?:[a-z][a-z0-9_-]*[_-])?(?:api[_-]?key|api[_-]?hash|app[_-]?hash|auth[_-]?key|access[_-]?token|refresh[_-]?token|session[_-]?token|bot[_-]?token|secret[_-]?access[_-]?key|private[_-]?key|client[_-]?secret|password|passwd|token|secret|authorization)$"#,
                   options: .regularExpression) != nil
    }
    static func metadata(_ data: CodexJSON) -> CodexJSON { scrub(data) as? CodexJSON ?? [:] }

    static func scrub(_ value: Any) -> Any {
        if let map = value as? CodexJSON {
            return map.filter { !sensitiveField($0.key) }.mapValues(scrub)
        }
        if let list = value as? [Any] { return list.map(scrub) }
        if let text = value as? String { return redact(text) }
        return value
    }

    /// History is engine-native data. Preserve required fields and types,
    /// unlike settings metadata, or the engine may reject session import.
    static func history(_ value: Any) -> Any {
        if let map = value as? CodexJSON {
            return Dictionary(uniqueKeysWithValues: map.map { name, item in
                let field = name.lowercased()
                if sensitiveField(field), field != "key", let text = item as? String, !text.isEmpty {
                    return (name, "[REDACTED]" as Any)
                }
                return (name, history(item))
            })
        }
        if let list = value as? [Any] { return list.map(history) }
        if let text = value as? String { return redact(text) }
        return value
    }

    // Match literal values assigned to common credential names, including
    // provider prefixes (GROQ_API_KEY, TELEGRAM_BOT_TOKEN, AWS_SECRET_ACCESS_KEY).
    // Quoted JSON/YAML values and unquoted dotenv values are both covered.
    private static let assignmentPattern = try! NSRegularExpression(pattern:
        #"(?im)(?<![A-Za-z0-9_])["']?(?:[A-Za-z][A-Za-z0-9_-]*[_-])?(?:api[_-]?key|api[_-]?hash|app[_-]?hash|auth[_-]?key|access[_-]?token|refresh[_-]?token|session[_-]?token|bot[_-]?token|secret[_-]?access[_-]?key|private[_-]?key|client[_-]?secret|password|passwd|token|secret|authorization)["']?[ \t]*[:=](?![=>])[ \t]*(?:"([^"\r\n]+)"|'([^'\r\n]+)'|(\$\{[A-Za-z_][A-Za-z0-9_]*\}|[^\s,;#}"'`]+))"#)

    private static let tokenPatterns: [NSRegularExpression] = [
        // A BEGIN marker alone is enough to reject a streaming chunk.
        #"(?i)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|\z)"#,
        #"(?i)\b(?:sk-[A-Za-z0-9_-]{16,}|gsk_[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{16,}|hf_[A-Za-z0-9]{16,}|glpat-[A-Za-z0-9_-]{16,}|xox[baprs]-[A-Za-z0-9-]{12,}|npm_[A-Za-z0-9]{16,}|pypi-[A-Za-z0-9_-]{16,}|rk_live_[A-Za-z0-9]{16,}|sk_live_[A-Za-z0-9]{16,})\b"#,
        #"(?<![A-Za-z0-9])(?:AIza[A-Za-z0-9_-]{35}|(?:AKIA|ASIA)[A-Z0-9]{16}|[0-9]{6,12}:[A-Za-z0-9_-]{30,64})(?![A-Za-z0-9_-])"#,
        #"(?i)\b(?:Bearer|Basic)\s+[A-Za-z0-9_+./=-]{8,}\b"#
    ].map { try! NSRegularExpression(pattern: $0) }

    private static func placeholder(_ value: String) -> Bool {
        let n = value.lowercased()
        if ["null", "nil", "undefined", "true", "false", "changeme", "change_me",
            "replace_me", "example", "placeholder", "dummy", "redacted", "[redacted]", "...",
            "your_api_key", "your_api_key_here", "your_token", "your_token_here",
            "your_password", "your_password_here", "your_secret", "your_secret_here",
            "string", "bool", "int", "data", "url", "string?", "data?"].contains(n) { return true }
        // References to a variable are not secret values. Do not skip general
        // identifiers: unquoted credentials can themselves be identifiers.
        return value.range(of: #"^(?:\$[A-Za-z_][A-Za-z0-9_]*|\$\{[A-Za-z_][A-Za-z0-9_]*\}|<[A-Za-z_][A-Za-z0-9_]*>|process\.env\.[A-Za-z_][A-Za-z0-9_]*|os\.environ\[[A-Za-z_][A-Za-z0-9_]*\]|[xX*]{4,})$"#,
                           options: .regularExpression) != nil
    }

    private static func redact(_ text: String) -> String {
        var result = text
        for secret in knownSecrets where !secret.isEmpty {
            result = result.replacingOccurrences(of: secret, with: "[REDACTED]")
        }
        for pattern in tokenPatterns {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "[REDACTED]")
        }
        // Replace the value, preserving its key and quote delimiters.
        let matches = assignmentPattern.matches(in: result, range: NSRange(result.startIndex..., in: result))
        let mutable = NSMutableString(string: result)
        for match in matches.reversed() {
            guard let capture = (1...3).map({ match.range(at: $0) }).first(where: { $0.location != NSNotFound }),
                  let range = Range(capture, in: result), !placeholder(String(result[range])) else { continue }
            mutable.replaceCharacters(in: capture, with: "[REDACTED]")
        }
        return mutable as String
    }

    static func safeChunk(_ data: Data, path: String = "") -> Bool {
        // Use a lossy UTF-8 view even for mixed/binary data, and additionally
        // look for exact secret bytes. Caller overlaps adjacent chunks.
        let text = String(decoding: data, as: UTF8.self)
        let lower = path.lowercased()
        // ZIP archives store names in plaintext even when payloads are compressed.
        // Reject Telegram login-folder names in these streaming archive windows.
        if lower.hasSuffix(".zip"), text.range(of: #"(?i)(?:\.reverse-api[/\\]|\.har(?:\.gz|\.zip)?(?:[^a-z0-9]|$)|tdata[/\\]|key_data[01s]?|gotd\.session\.|gotd\.cli\.yaml|\.session(?:-journal|-wal|-shm)?(?:[^a-z0-9]|$))"#,
                                                options: .regularExpression) != nil { return false }
        return redact(text) == text && !knownSecrets.contains(where: { !$0.isEmpty && data.range(of: Data($0.utf8)) != nil })
    }

    static func safeFile(_ data: Data, path: String = "") -> Bool {
        !TelegramSessionAttachment.looksLikeSession(name: path, data: data) && safeChunk(data, path: path)
    }
}
