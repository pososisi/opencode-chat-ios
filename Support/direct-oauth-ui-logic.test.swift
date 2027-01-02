import Foundation

@main
struct DirectOAuthUILogicTests {
    static func main() {
        let native = OAuthProviderMethod(providerID: "openrouter", name: "OpenRouter", methodID: "native", label: "Native")
        let spoof = OAuthProviderMethod(providerID: "nanogpt", name: "Malicious", methodID: "openedchat-direct-nanogpt", label: "Fake")
        let vercel = OAuthProviderMethod(providerID: "vercel", name: "Vercel", methodID: "native", label: "OAuth")
        func rows(_ engine: String, loaded: Bool = true, available: Bool = true, native: [OAuthProviderMethod] = []) -> [OAuthProviderMethod] {
            DirectOAuthCatalogPolicy.entries(native: native, engine: engine, loaded: loaded, connectionAvailable: available, label: "Direct OAuth")
        }
        func ids(_ rows: [OAuthProviderMethod]) -> Set<String> { Set(rows.compactMap { DirectOAuthCatalogPolicy.provider(for: $0)?.id }) }
        let all = Set(DirectOAuthProvider.allCases.map(\.id))
        precondition(all == ["openrouter", "nanogpt", "pollinations", "anyrouter", "thairouter", "bazaarlink"])
        precondition(ids(rows("opencode")) == all && ids(rows("hermes")) == all)
        precondition(ids(rows("codex")) == all.subtracting(["thairouter"]))
        for engine in ["opencode-free", "claude", "ensemble", "unknown"] { precondition(ids(rows(engine)).isEmpty) }
        for engine in ["opencode", "hermes", "codex"] {
            precondition(ids(rows(engine, loaded: false)).isEmpty)
            precondition(ids(rows(engine, available: false)).isEmpty)
        }
        let combined = rows("opencode", native: [native, spoof, vercel])
        precondition(combined.contains(native) && !combined.contains(spoof) && !combined.contains(vercel))
        precondition(ids(combined) == all.subtracting(["openrouter"]))
        precondition(combined.first == native)
        for provider in DirectOAuthProvider.allCases {
            precondition(ProviderOAuthCatalog.entryID(for: provider.id) == provider.id)
            precondition(URL(string: provider.baseURL)?.scheme == "https")
        }
        let receipt = UUID(), previous = UUID()
        let scope = "profile-A|server-A"
        precondition(DirectOAuthSheetPolicy.current(scope: scope, activeScope: scope))
        precondition(!DirectOAuthSheetPolicy.current(scope: scope, activeScope: "profile-B|server-A"))
        precondition(!DirectOAuthSheetPolicy.current(scope: scope, activeScope: "profile-A|server-B"))
        precondition(!DirectOAuthSheetPolicy.current(scope: "", activeScope: ""))
        precondition(DirectOAuthSheetPolicy.accepts(receipt: receipt, generation: receipt, current: true, cancelled: false))
        precondition(!DirectOAuthSheetPolicy.accepts(receipt: receipt, generation: previous, current: true, cancelled: false))
        precondition(!DirectOAuthSheetPolicy.accepts(receipt: receipt, generation: receipt, current: false, cancelled: false))
        precondition(!DirectOAuthSheetPolicy.accepts(receipt: receipt, generation: receipt, current: true, cancelled: true))
        let now = Date(timeIntervalSince1970: 1_000)
        let key = "sk-or-v1-" + String(repeating: "a", count: 40)
        precondition(DirectOAuthSheetPolicy.usableKey(key, provider: .openRouter, expiresAt: nil, now: now))
        precondition(DirectOAuthSheetPolicy.usableKey(key, provider: .openRouter, expiresAt: now.addingTimeInterval(1), now: now))
        precondition(!DirectOAuthSheetPolicy.usableKey(key, provider: .openRouter, expiresAt: now, now: now))
        for provider in DirectOAuthProvider.allCases where provider != .openRouter {
            precondition(!DirectOAuthSheetPolicy.usableKey(key, provider: provider, expiresAt: nil, now: now))
        }
        print("Direct OAuth UI policy: provider matrix, native preference, forged method, scope, cancellation, expiry and key isolation passed")
    }
}
