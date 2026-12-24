import Foundation

enum ServerWorkspaceAccess {
    static func contains(_ candidate: String, root: String) -> Bool {
        guard let target = absolutePath(candidate), let base = absolutePath(root) else { return false }
        return target == base || target.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    static func absolutePath(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.contains("\0"), !trimmed.contains("\n") else { return nil }
        var components: [String] = []
        for component in trimmed.split(separator: "/") {
            switch component {
            case ".": continue
            case "..": if !components.isEmpty { components.removeLast() }
            default: components.append(String(component))
            }
        }
        return "/" + components.joined(separator: "/")
    }

    static func restartCommand(engine: String) -> String {
        let name = ["codex", "claude", "hermes", "ensemble"].contains(engine) ? engine : "codex"
        return #"bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/"# + name + #"-setup.sh)" -- restart"#
    }
}
