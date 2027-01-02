import Foundation

/// Obsidian settings acknowledge only the exact selected project and current
/// root-index protocol. An older nested-vault response is never "ready".
enum ProjectBookReceipt: Equatable {
    enum State: String { case ready, absent, conflict }
    case current(State)
    case legacy

    static let mode = "project-book-v1"
    static let indexName = "OPENED-PROJECT-BOOK.md"

    static func parse(project: String, response: [String: Any]) -> Self? {
        guard !project.isEmpty, response["project"] as? String == project,
              let state = (response["state"] as? String).flatMap(State.init(rawValue:)) else { return nil }
        if response["mode"] as? String == mode,
           response["path"] as? String == project,
           response["indexPath"] as? String == project + "/" + indexName {
            return .current(state)
        }
        // Older gateway has no mode/indexPath. Status remains read-only, but
        // do not send enable: it would create the obsolete nested directory.
        if response["mode"] == nil, response["indexPath"] == nil,
           response["path"] as? String == project + "/obsidian-vault" {
            return .legacy
        }
        return nil
    }

    static func parseNative(_ output: String) -> Self? {
        let prefix = mode + ":"
        guard output.hasPrefix(prefix),
              let state = State(rawValue: String(output.dropFirst(prefix.count))) else { return nil }
        return .current(state)
    }
}
