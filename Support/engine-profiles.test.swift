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
        let savedScope = gateway.storageScope
        precondition(state.rename(gateway.id, name: "  Home server  "))
        precondition(state.activeProfile?.name == "Home server")
        precondition(state.activeID == gateway.id)
        precondition(state.activeProfile?.storageScope == savedScope)
        precondition(!state.rename(gateway.id, name: "  "))
        precondition(!state.rename(UUID(), name: "Missing"))
        precondition(!state.rename(gateway.id, name: "Home server"))
        precondition(state.rename(first.id, name: "Laptop 2"))
        precondition(state.activeID == gateway.id)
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
        for host in ["localhost", "127.0.0.1", "10.3.4.5", "192.168.2.2", "172.19.0.3", "::1"] {
            precondition(EngineProbePolicy.isDirectAddress(host))
        }
        for host in ["8.8.8.8", "172.32.0.1", "10.1.2.256", "10.1.2", "localhost.evil.com",
                     "192.168.0.2.sbx.sandboxes-cloud.docker.com", "my-server.local", "abc.sbx.sandboxes-cloud.docker.com"] {
            precondition(!EngineProbePolicy.isDirectAddress(host))
        }
        print("engine profiles: OK")
    }
}
