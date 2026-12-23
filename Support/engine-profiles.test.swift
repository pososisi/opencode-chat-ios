import Foundation

@main
struct EngineProfileTests {
    static func main() throws {
        var state = EngineProfileList()
        let first = state.add(kind: .openCode, name: "Laptop")
        precondition(state.activeID == first.id)
        precondition(first.name == "Laptop")
        precondition(state.suggestedName(for: .openCode) == "OpenCode • 2")
        let second = state.add(kind: .openCode, name: "")
        precondition(second.name == "OpenCode • 2")
        precondition(first.id != second.id)
        precondition(first.storageKey("session-A") != second.storageKey("session-A"))
        precondition(state.activeProfile == second)
        let gateway = state.add(kind: .codex, name: "  ")
        precondition(gateway.name == "Codex")
        precondition(state.activeProfile == gateway)
        state.profiles[0].legacyStorage = true
        precondition(state.profiles[0].storageKey("session-A") == "session-A")
        let encoded = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(EngineProfileList.self, from: encoded)
        precondition(decoded == state)
        state.remove(first.id)
        precondition(state.activeID == gateway.id)
        state.remove(gateway.id)
        precondition(state.activeID == second.id)
        state.remove(second.id)
        precondition(state.activeID == nil)
        print("engine profiles: OK")
    }
}
