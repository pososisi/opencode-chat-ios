import Foundation

@main struct OpenedConfigTest {
    static func main() throws {
        let path = "/home/agent/.config/opencode/opencode.json"
        precondition(OpenCodeConfigSnapshot.isMissing(status: 404, tag: "FileNotFoundError", reportedPath: path, message: nil, expectedPath: path))
        precondition(OpenCodeConfigSnapshot.isMissing(status: 404, tag: nil, reportedPath: nil, message: "File not found: " + path, expectedPath: path))
        for status in [401, 403, 500] {
            precondition(!OpenCodeConfigSnapshot.isMissing(status: status, tag: "FileNotFoundError", reportedPath: path, message: nil, expectedPath: path))
        }
        precondition(!OpenCodeConfigSnapshot.isMissing(status: 404, tag: "LocationNotFoundError", reportedPath: path, message: "File not found: " + path, expectedPath: path))
        precondition(!OpenCodeConfigSnapshot.isMissing(status: 404, tag: "FileNotFoundError", reportedPath: "/other/opencode.json", message: nil, expectedPath: path))
        let missing = try OpenCodeConfigSnapshot(path: path, text: nil)
        precondition(missing.originalText == nil && missing.root.isEmpty)
        let original = #"{"mcp":{"servers":{"mine":{"type":"remote"}}},"providers":{"mine":{"name":"Mine"}}}"#
        let found = try OpenCodeConfigSnapshot(path: path, text: original)
        precondition(found.originalText == original && found.root["mcp"] != nil && found.root["providers"] != nil)
        precondition((try? OpenCodeConfigSnapshot(path: path, text: "")) == nil)
        precondition((try? OpenCodeConfigSnapshot(path: path, text: "broken")) == nil)
        precondition(OpenCodeConfigSnapshot.createMissingCommand(path: path)?.contains("set -C") == true)
        precondition(OpenCodeConfigSnapshot.createMissingCommand(path: "/tmp/secret.txt") == nil)
        precondition(OpenCodeConfigSnapshot.createMissingCommand(path: "/home/../opencode.json") == nil)
        precondition(OpenCodeConfigSnapshot.existenceCommand(path: path)?.contains("OPENED_CONFIG_PRESENT") == true)
        precondition(OpenCodeConfigSnapshot.fallbackReadCommand(path: path)?.contains("1048576") == true)
        precondition(OpenCodeConfigSnapshot.fallbackReadCommand(path: "/home/agent/private.key") == nil)
        print("OpenCode config snapshot guards passed")
    }
}
