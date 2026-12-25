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
        if n == ".env.example" || n == ".env.sample" || n == ".env.template" { return false }
        if TelegramSessionAttachment.sensitiveName(n) { return true }
        if n.hasPrefix(".opened-backup-") || n.hasPrefix(".opened-restore-") || n == ".opened-chat-restored" || n.hasPrefix(".env") || n.hasSuffix(".pem") || n.hasSuffix(".p12") || n.hasSuffix(".pfx") ||
            n.hasSuffix(".key") || n.hasSuffix(".mobileprovision") || n.hasSuffix(".keystore") ||
            n.hasSuffix(".jks") || n.contains("credential") || n.contains("secret") ||
            n.hasPrefix("id_rsa") || n.hasPrefix("id_ed25519") { return true }
        return [".git",".ssh",".gnupg",".aws",".azure",".config",".codex",".claude",".hermes",".ensemble",".opened-chat",
                ".npmrc",".netrc",".pypirc",".docker","auth.json","settings.local.json",
                "node_modules",".build","deriveddata","__pycache__",".venv",".cache",".local",".kube",".terraform",".gnupg"].contains(n)
    }

    static func validComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") &&
        !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    private static let confidentialFields: Set<String> = ["key","token","apikey","api_key","password","secret","serverurl","servertoken","authorization","cookie","clientsecret","privatekey","speechmaticskey","deepgramkey","localapis","accesstoken","refreshtoken","app_hash","api_hash","auth_key","authkey"]
    static func metadata(_ data: CodexJSON) -> CodexJSON { scrub(data) as? CodexJSON ?? [:] }

    static func scrub(_ value: Any) -> Any {
        if let map = value as? CodexJSON {
            return map.filter { !confidentialFields.contains($0.key.lowercased()) }.mapValues(scrub)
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
                if confidentialFields.contains(field), field != "key", let text = item as? String, !text.isEmpty {
                    return (name, "[REDACTED]" as Any)
                }
                return (name, history(item))
            })
        }
        if let list = value as? [Any] { return list.map(history) }
        if let text = value as? String { return redact(text) }
        return value
    }

    private static func redact(_ text: String) -> String {
        var result = text
        for secret in knownSecrets { result = result.replacingOccurrences(of: secret, with: "[REDACTED]") }
        for pattern in ["(?i)-----BEGIN [A-Z ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z ]*PRIVATE KEY-----",
                        "(?i)\\b(?:sk-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{16,})\\b",
                        #"(?i)(?:api[_-]?key|api[_-]?hash|app[_-]?hash|auth[_-]?key|access[_-]?token|password|client[_-]?secret)\s*[:=]\s*["']([A-Za-z0-9_+./=-]{16,})["']"#,
                        #"(?i)\bBearer\s+[A-Za-z0-9_+./=-]{24,}\b"#] {
            result = result.replacingOccurrences(of: pattern, with: "[REDACTED]", options: .regularExpression)
        }
        return result
    }

    static func safeChunk(_ data: Data) -> Bool {
        // Use a lossy UTF-8 view even for mixed/binary data, and additionally
        // look for exact secret bytes. Caller overlaps adjacent chunks.
        let text = String(decoding: data, as: UTF8.self)
        return redact(text) == text && !knownSecrets.contains(where: { data.range(of: Data($0.utf8)) != nil })
    }

    static func safeFile(_ data: Data) -> Bool {
        guard let text = String(data: data, encoding: .utf8) else { return !knownSecrets.contains(where: { data.range(of: Data($0.utf8)) != nil }) }
        return redact(text) == text
    }
}
