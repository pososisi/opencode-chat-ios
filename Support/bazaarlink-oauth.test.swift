import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
enum BazaarLinkOAuthTests {
    static func main() async throws {
        let now = Date()
        #if canImport(CryptoKit)
        let freshA = try BazaarLinkOAuth.Attempt.fresh(now: now)
        let freshB = try BazaarLinkOAuth.Attempt.fresh(now: now)
        precondition(freshA.authorizationURL != freshB.authorizationURL)
        let aBody = try JSONSerialization.jsonObject(with: freshA.request(code: "oneUseCode_123", now: now).httpBody!) as! [String: String]
        precondition(aBody["code_verifier"]!.count == 43)
        precondition(!freshA.authorizationURL.absoluteString.contains(aBody["code_verifier"]!))
        #endif
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let challenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        let attempt = try BazaarLinkOAuth.Attempt(verifier: verifier, challenge: challenge, now: now)
        precondition(attempt.authorizationURL.scheme == "https" && attempt.authorizationURL.host == "bazaarlink.ai")
        let fields = URLComponents(url: attempt.authorizationURL, resolvingAgainstBaseURL: false)!.queryItems!
        let query = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.value ?? "") })
        precondition(query["code_challenge"] == challenge && query["code_challenge_method"] == "S256")
        precondition(query["callback_url"] == nil && !attempt.authorizationURL.absoluteString.contains(verifier))
        precondition(attempt.expiresAt.timeIntervalSince(now) == 300)
        let wire = try attempt.request(code: "oneUseCode_123", now: now)
        precondition(wire.url == BazaarLinkOAuth.exchangeURL && wire.httpMethod == "POST" && wire.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try JSONSerialization.jsonObject(with: wire.httpBody!) as! [String: String]
        precondition(body == ["code": "oneUseCode_123", "code_verifier": verifier, "code_challenge_method": "S256"])
        precondition((try? attempt.request(code: "https://wrong.example/", now: now)) == nil)
        precondition((try? attempt.request(code: "sk-bl-not-a-code", now: now)) == nil)
        precondition((try? attempt.request(code: "valid_code", now: now.addingTimeInterval(301))) == nil)
        precondition((try? BazaarLinkOAuth.Attempt(verifier: "short", challenge: challenge, now: now)) == nil)
        let key = "sk-bl-" + String(repeating: "a", count: 64)
        let data = try JSONSerialization.data(withJSONObject: ["key": key])
        func response(_ status: Int, url: URL = BazaarLinkOAuth.exchangeURL) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        }
        let issued = try await BazaarLinkOAuth.exchange(attempt, code: "oneUseCode_123") { req in
            precondition(req == wire)
            return (data, response(200))
        }
        precondition(issued == key)
        let unauthorized = try? BazaarLinkOAuth.responseKey(data, response: response(401))
        precondition(unauthorized == nil)
        precondition((try? BazaarLinkOAuth.responseKey(data, response: response(200, url: URL(string:"https://example.com/")!))) == nil)
        precondition((try? BazaarLinkOAuth.responseKey(Data(repeating: 32, count: 65_537), response: response(200))) == nil)
        precondition(!BazaarLinkOAuth.validKey("sk-ant-api-key") && !BazaarLinkOAuth.validKey("sk-bl-bad\nkey"))
        precondition(BazaarLinkOAuth.baseURL == "https://api.bazaarlink.ai/v1")
        precondition(BazaarLinkOAuth.exchangeURL.absoluteString == "https://bazaarlink.ai/api/v1/auth/keys")
        precondition(BazaarLinkOAuth.revokeWebsite.absoluteString == "https://bazaarlink.ai/keys")
        let repeated = try? await BazaarLinkOAuth.exchange(attempt, code: "retryAnotherCode") { _ in
            preconditionFailure("Consumed attempt entered transport")
        }
        precondition(repeated == nil)
        let pending = try BazaarLinkOAuth.Attempt(verifier: verifier, challenge: challenge, now: now)
        let task = Task { try await BazaarLinkOAuth.exchange(pending, code: "oneUseCode_123") { _ in
            // Simulate a transport that returns even after cancellation.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return (data, response(200))
        } }
        try? await Task.sleep(nanoseconds: 20_000_000)
        task.cancel()
        do { _ = try await task.value; preconditionFailure("cancelled exchange returned key") }
        catch is CancellationError {}
        print("BazaarLink OAuth fixed-endpoint PKCE, receipt validation, expiry and cancellation passed")
    }
}
