import Foundation

@main
struct ProviderOAuthCatalogTests {
    static func main() {
        precondition(OAuthCatalogPresentation(scope: "") == nil)
        let first = OAuthCatalogPresentation(scope: "profile-a|server-a")!
        let second = OAuthCatalogPresentation(scope: first.scope)!
        precondition(first.scope == second.scope && first.id != second.id)
        precondition(OAuthCatalogAccess.resolve(expectedScope: first.scope, activeScope: first.scope, online: true, foreground: true) == .ready)
        precondition(OAuthCatalogAccess.resolve(expectedScope: first.scope, activeScope: "profile-b|server-a", online: true, foreground: true) == .scopeChanged)
        precondition(OAuthCatalogAccess.resolve(expectedScope: first.scope, activeScope: first.scope, online: false, foreground: true) == .offline)
        precondition(OAuthCatalogAccess.resolve(expectedScope: first.scope, activeScope: first.scope, online: true, foreground: false) == .inactive)
        precondition(OAuthCatalogAccess.resolve(expectedScope: "", activeScope: "", online: true, foreground: true) == .scopeChanged)
        let entries = ProviderOAuthCatalog.entries
        precondition(entries.count >= 20 && Set(entries.map(\.id)).count == entries.count)
        precondition(!entries.contains { $0.name.lowercased().contains("vercel") })
        precondition(ProviderOAuthCatalog.entryID(for: "openai-codex") == "openai")
        precondition(ProviderOAuthCatalog.entryID(for: "kimi-code") == "kimi")
        let raw: [String: Any] = ["providerID": "openai", "name": "ChatGPT", "methodID": "native", "label": "Sign in", "connected": false]
        let method = OAuthProviderMethod.parse(raw)!
        precondition(ProviderOAuthCatalog.distinct([method, method]).count == 1)
        precondition(OAuthProviderMethod.parse(raw.merging(["providerID": "../outside"]) { _, new in new }) == nil)
        precondition(OAuthProviderMethod.parse(raw.merging(["methodID": "a/b"]) { _, new in new }) == nil)
        precondition(OAuthProviderMethod.parse(raw.merging(["label": "invalid\ntext"]) { _, new in new }) == nil)
        for url in ["http://auth.example.com", "https://localhost", "https://127.0.0.1", "https://auth.example.com@evil.com", "https://auth.example.com/#state", "https://auth.example.com:9999"] {
            precondition(!OAuthLoginState.validAuthorizationURL(URL(string: url)!))
        }
        precondition(OAuthLoginState.validAuthorizationURL(URL(string: "https://github.com/login/device")!))
        precondition(OAuthLoginState.validSubmission("http://localhost:1455/auth/callback?code=abc&state=def", paste: true))
        precondition(!OAuthLoginState.validSubmission("https://evil.com/?code=abc&state=def", paste: true))
        precondition(!OAuthLoginState.validSubmission("http://localhost/?code=abc", paste: true))
        precondition(!OAuthLoginState.validSubmission("http://localhost/?code=abc&code=def&state=ghi", paste: true))
        precondition(!OAuthLoginState.validSubmission("http://localhost/?code=abc&state=&state=def", paste: true))
        precondition(!OAuthLoginState.validSubmission("http://localhost/?code=abc&state=def#frag", paste: true))
        let state = OAuthLoginState(id: "attempt", stage: .pending, instructions: "Enter ABCD-1234 at https://example.com/path?secret=abc\naccess_token=secret-value")
        precondition(state.displayInstructions?.contains("ABCD-1234") == true)
        precondition(state.displayInstructions?.contains("secret") == false)
        precondition(OAuthLoginState.parse(["id": "test", "stage": "pending", "authorizationURL": "https://github.com/login/device", "needsCode": true]) != nil)
        precondition(OAuthLoginState.parse(["id": "test", "stage": "pending", "authorizationURL": "http://github.com/login/device"]) == nil)
        print("Provider OAuth catalogue policy: catalogue and screen lifecycle checks passed")
    }
}
