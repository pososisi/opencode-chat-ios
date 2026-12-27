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
        precondition(EngineKind.allCases.count == 6)
        precondition(Set(EngineKind.allCases.filter(\.isUntested)) == Set([.claude, .hermes, .ensemble]))
        precondition(!EngineKind.openCode.isUntested && !EngineKind.openCodeFree.isUntested && !EngineKind.codex.isUntested)
        let scripts = ["opencode", "opencode-free", "codex", "claude", "hermes", "ensemble"]
        for (kind, script) in zip(EngineKind.allCases, scripts) {
            precondition(kind.lifecycleCommand(.start).contains("/" + script + "-setup.sh)"))
            precondition(kind.lifecycleCommand(.start).hasSuffix(" -- start"))
            precondition(kind.lifecycleCommand(.stop).hasSuffix(" -- stop"))
        }
        precondition(EngineKind.openCode.usesOpenCode && EngineKind.openCodeFree.usesOpenCode)
        precondition(!EngineKind.codex.usesOpenCode)
        var freeState = EngineProfileList()
        let normal = freeState.add(kind: .openCode, name: "")
        let free = freeState.add(kind: .openCodeFree, name: "")
        precondition(free.name == "OpenCode FREE" && normal.storageScope != free.storageScope)
        precondition(OmniRoutePriority.allCases.count == 5)
        precondition(OmniRoutePriority.defaultMode == .freeCoding)
        precondition(OmniRoutePriority.fillFirst.rawValue == "opened-free-fill")
        for priority in OmniRoutePriority.allCases {
            precondition(OmniRoutePriority.accepts(provider: OmniRoutePriority.providerID, model: priority.rawValue))
            precondition(!OmniRoutePriority.accepts(provider: "openai", model: priority.rawValue))
        }
        precondition(!OmniRoutePriority.accepts(provider: OmniRoutePriority.providerID, model: "paid-model"))
        precondition(OmniRoutePriority.normalizedEndpoint("http://127.0.0.1:20128") == "http://127.0.0.1:20128/v1")
        precondition(OmniRoutePriority.normalizedEndpoint("https://router.example/v1/") == "https://router.example/v1")
        precondition(OmniRoutePriority.normalizedEndpoint("http://remote.example/v1") == nil)
        precondition(OmniRoutePriority.normalizedEndpoint("https://user:password@router.example/v1") == nil)
        precondition(OmniRoutePriority.normalizedEndpoint("https://router.example/v1/chat/completions") == nil)
        // Moving only inactive servers preserves active profile (including its slot),
        // credentials identity and persisted order in both drag directions.
        var order = EngineProfileList()
        let a = order.add(kind: .openCode, name: "A")
        let b = order.add(kind: .codex, name: "B")
        let c = order.add(kind: .claude, name: "C")
        let d = order.add(kind: .hermes, name: "D")
        order.activeID = b.id
        precondition(order.moveInactive(a.id, to: d.id))
        precondition(order.profiles.map(\.id) == [c.id, b.id, d.id, a.id])
        precondition(order.moveInactive(a.id, to: c.id))
        precondition(order.profiles.map(\.id) == [a.id, b.id, c.id, d.id])
        precondition(!order.moveInactive(a.id, to: b.id))
        precondition(!order.moveInactive(b.id, to: c.id))
        precondition(!order.moveInactive(a.id, to: a.id))
        precondition(!order.moveInactive(UUID(), to: d.id))
        precondition(order.activeID == b.id)
        precondition(try! JSONDecoder().decode(EngineProfileList.self, from: JSONEncoder().encode(order)) == order)
        print("engine profiles: OK")
    }
}
