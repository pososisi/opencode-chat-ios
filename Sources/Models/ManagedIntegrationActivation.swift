import Foundation

enum ManagedIntegrationActivation {
    case graphify
    case telegram
    case browser(BrowserDevelopmentCLI)
    case cli(CLIHubTool)
    case reference(String, engine: String)

    var identity: String {
        switch self {
        case .graphify: return "graphify"
        case .telegram: return "telegram"
        case .browser(let tool): return tool.rawValue
        case .cli(let tool): return "cli-hub:" + tool.id
        case .reference(let name, let engine): return engine + "/" + name
        }
    }

    static let manager = #"/usr/bin/python3 -I "$HOME/.local/share/openedchat/integration-isolator.py""#
    static let engines = ["opencode", "opencode-free", "codex", "claude", "hermes", "ensemble"]

    static func commandPrefix(engine: String, service: String) -> String? {
        guard engines.contains(engine),
              !service.isEmpty, service.utf8.count < 100,
              service.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || [45, 58].contains($0) }) else { return nil }
        return manager + " "
    }

    func command(enabled: Bool?, engine: String) -> String? {
        let service: String
        switch self {
        case .graphify, .browser, .telegram: service = identity
        case .cli(let tool):
            guard CLIHubCatalog.tool(tool.id) == tool, tool.canInstall else { return nil }
            service = identity
        case let .reference(name, scope):
            guard engine == scope, name == "xtool" else { return nil }
            service = name
        }
        guard let prefix = Self.commandPrefix(engine: engine, service: service) else { return nil }
        return prefix + (enabled.map { $0 ? "enable" : "disable" } ?? "status") + " " + engine + " " + service
    }

    struct Observation {
        let enabled: Bool?
        let isolation: String
        let installed: Bool
    }

    static func parse(_ output: String) -> Observation? {
        let lines = output.components(separatedBy: .newlines)
        func field(_ key: String) -> String? {
            let matches = lines.filter { $0.hasPrefix(key + "=") }
            guard matches.count == 1, let first = matches.first else { return nil }
            return String(first.dropFirst(key.count + 1))
        }
        guard let isolation = field("OPENED_ISOLATION"), ["ready", "network-shared", "unavailable", "managed-reference", "native-lifecycle"].contains(isolation),
              let installed = field("OPENED_INTEGRATION_INSTALLED"), ["0", "1"].contains(installed) else { return nil }
        let rawEnabled = field("OPENED_INTEGRATION_ENABLED")
        guard installed == "0" || rawEnabled == "0" || rawEnabled == "1" else { return nil }
        return Observation(enabled: installed == "1" ? rawEnabled == "1" : nil, isolation: isolation, installed: installed == "1")
    }
}
