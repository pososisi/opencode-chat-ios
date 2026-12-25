import Foundation

/// Stable transcript identity for a browser session and all of its steps.
/// Retries/new sessions in the same request update that request's card.
/// Follow-up commands carrying an existing session retain its original card.
struct SteelBrowserGrouping {
    private var byTurn: [String: String] = [:]
    private var bySession: [String: String] = [:]

    mutating func group(for turn: String, session: String?) -> String {
        let validated = session.flatMap { UUID(uuidString: $0) == nil ? nil : $0 }
        let result = byTurn[turn] ?? validated.flatMap { bySession[$0] } ?? "steel-" + turn
        byTurn[turn] = result
        if let validated { bySession[validated] = result }
        return result
    }
}
