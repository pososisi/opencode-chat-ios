import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
enum OmniRouteOAuthTests {
    static func main() async throws {
        let eligible = OmniRouteUpstream.catalog.filter(\.oauthKeyHandoff)
        precondition(Set(eligible.map(\.id)) == ["openrouter", "bazaarlink"])
        precondition(OmniRouteUpstream.contains("openrouter") && !OmniRouteUpstream.contains("kilocode"))
        precondition(OmniRouteUpstream.catalog.first { $0.id == "kilo-gateway" }?.oauthKeyHandoff == false)
        let provider = eligible.first { $0.id == "openrouter" }!
        let bazaar = eligible.first { $0.id == "bazaarlink" }!
        let attempt = OmniRouteOAuthAttempt.openRouter(try OpenRouterOAuth.Attempt(
            verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk",
            challenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", now: Date()))
        let key = "sk-or-v1-" + String(repeating: "a", count: 64)
        let data = try JSONSerialization.data(withJSONObject: ["key": key])
        let savedKey = try await attempt.exchange(code: "oneUseCode_123", provider: provider) { request in
            precondition(request.url == OpenRouterOAuth.exchangeURL)
            return (data, HTTPURLResponse(url: OpenRouterOAuth.exchangeURL, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        precondition(savedKey == key && OmniRouteOAuthAttempt.validKey(savedKey, provider: provider))
        precondition(!OmniRouteOAuthAttempt.validKey(savedKey, provider: bazaar))
        do {
            _ = try await attempt.exchange(code: "oneUseCode_123", provider: bazaar) { _ in
                preconditionFailure("mismatched provider reached transport")
            }
            preconditionFailure("cross-provider exchange accepted")
        } catch is CancellationError {}
        let bazaarAttempt = OmniRouteOAuthAttempt.bazaarLink(try BazaarLinkOAuth.Attempt(
            verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk",
            challenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", now: Date()))
        let bazaarKey = "sk-bl-" + String(repeating: "b", count: 64)
        let bazaarData = try JSONSerialization.data(withJSONObject: ["key": bazaarKey])
        let bazaarResult = try await bazaarAttempt.exchange(code: "anotherCode_123", provider: bazaar) { request in
            precondition(request.url == BazaarLinkOAuth.exchangeURL)
            return (bazaarData, HTTPURLResponse(url: BazaarLinkOAuth.exchangeURL, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        precondition(bazaarResult == bazaarKey && OmniRouteOAuthAttempt.validKey(bazaarResult, provider: bazaar))
        precondition(!OmniRouteOAuthAttempt.validKey(bazaarResult, provider: provider))
        let requestID = "12345678-abcd-1234-1234-123456789abc"
        let receipt = OmniRouteConnection(id: "new-account", provider: provider.id,
                                          name: "Opened Chat 12345678", active: false, status: nil)
        precondition(receipt.matchesAddedAccount(provider: provider.id, requestID: requestID))
        precondition(!receipt.matchesAddedAccount(provider: "groq", requestID: requestID))
        precondition(!receipt.matchesAddedAccount(provider: provider.id, requestID: "different"))
        precondition(!OmniRouteConnection(id: "", provider: provider.id, name: receipt.name, active: false, status: nil)
            .matchesAddedAccount(provider: provider.id, requestID: requestID))
        // A receipt proves configuration, not that provider inference works.
        precondition(!receipt.active)
        print("OmniRoute FREE OAuth eligibility, official mocked exchange, exact native account receipt passed")
    }
}
