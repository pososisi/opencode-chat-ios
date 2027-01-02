import Foundation

/// Catalog-owned variable identifiers; never derive secret names from free-form
/// upstream descriptions, model output, or a server-provided variable.
enum CLICredentialPolicy {
    static let variables = [
        "exa": "EXA_API_KEY",
        "anygen": "ANYGEN_API_KEY",
        "novita": "NOVITA_API_KEY",
        "minimax": "MINIMAX_API_KEY"
    ]
    static let engines: Set<String> = ["opencode", "opencode-free", "codex", "claude", "hermes", "ensemble"]

    static func validKey(_ value: String) -> Bool {
        (4...4096).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    static func keychainSlot(scope: String, tool: String) -> String? {
        guard scope.utf8.count == 64, scope.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }), variables[tool] != nil else { return nil }
        // scope is a client-created hash of the original server/profile.
        return "opened.cli." + scope + "." + tool + ".key"
    }

    static func configured(_ output: String, tool: String) -> Bool? {
        guard let variable = variables[tool] else { return nil }
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        let reported = lines.filter { $0.hasPrefix("OPENED_CLI_CREDENTIAL_VARIABLE=") }
        let configured = lines.filter { $0.hasPrefix("OPENED_CLI_CREDENTIAL_CONFIGURED=") }
        guard reported == ["OPENED_CLI_CREDENTIAL_VARIABLE=" + variable], configured.count == 1 else { return nil }
        switch configured[0] {
        case "OPENED_CLI_CREDENTIAL_CONFIGURED=0": return false
        case "OPENED_CLI_CREDENTIAL_CONFIGURED=1": return true
        default: return nil
        }
    }

    static func stagingPath(_ output: String, engine: String, tool: String) -> String? {
        guard engines.contains(engine), variables[tool] != nil else { return nil }
        let marker = "OPENED_CLI_CREDENTIAL_STAGING="
        let lines = output.split(whereSeparator: \.isNewline).map(String.init).filter { $0.hasPrefix(marker) }
        guard lines.count == 1 else { return nil }
        let path = String(lines[0].dropFirst(marker.count))
        guard path.hasPrefix("/"), !path.contains("//"), path.utf8.count <= 4096,
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              let leaf = path.split(separator: "/").last, leaf.hasPrefix("pending-") else { return nil }
        let nonce = leaf.dropFirst("pending-".count)
        guard nonce.utf8.count == 32, nonce.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              path.hasSuffix("/.opened-chat/cli-credentials/" + engine + "/" + tool + "/" + leaf) else { return nil }
        return path
    }
}

extension CLIHubTool {
    var credentialVariable: String? { canInstall ? CLICredentialPolicy.variables[id] : nil }
    var hasCredentialFields: Bool { credentialVariable != nil }
}

enum CLICredentialOperation {
    case status, save(String), delete

    var method: String {
        switch self {
        case .status: return "cli/credentialStatus"
        case .save: return "cli/credentialSave"
        case .delete: return "cli/credentialDelete"
        }
    }
    var expectsConfigured: Bool? {
        switch self {
        case .status: return nil
        case .save: return true
        case .delete: return false
        }
    }
}
