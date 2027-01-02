import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
enum OpenRouterOAuthTests {
    static func main() async throws {
        let now = Date()
        #if canImport(CryptoKit)
        let freshA = try OpenRouterOAuth.Attempt.fresh(now: now)
        let freshB = try OpenRouterOAuth.Attempt.fresh(now: now)
        precondition(freshA.authorizationURL != freshB.authorizationURL)
        let aBody = try JSONSerialization.jsonObject(with: freshA.request(code: "oneUseCode_123", now: now).httpBody!) as! [String: String]
        precondition(aBody["code_verifier"]!.count == 43)
        precondition(!freshA.authorizationURL.absoluteString.contains(aBody["code_verifier"]!))
        #endif
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let challenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        let attempt = try OpenRouterOAuth.Attempt(verifier: verifier, challenge: challenge, now: now)
        precondition(attempt.authorizationURL.scheme == "https" && attempt.authorizationURL.host == "openrouter.ai")
        let fields = URLComponents(url: attempt.authorizationURL, resolvingAgainstBaseURL: false)!.queryItems!
        let query = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.value ?? "") })
        precondition(query["code_challenge"] == challenge && query["code_challenge_method"] == "S256")
        precondition(query["callback_url"] == nil && !attempt.authorizationURL.absoluteString.contains(verifier))
        precondition(attempt.expiresAt.timeIntervalSince(now) == 600)
        let wire = try attempt.request(code: "oneUseCode_123", now: now)
        precondition(wire.url == OpenRouterOAuth.exchangeURL && wire.httpMethod == "POST" && wire.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try JSONSerialization.jsonObject(with: wire.httpBody!) as! [String: String]
        precondition(body == ["code": "oneUseCode_123", "code_verifier": verifier, "code_challenge_method": "S256"])
        precondition((try? attempt.request(code: "https://wrong.example/", now: now)) == nil)
        precondition((try? attempt.request(code: "sk-or-v1-not-a-code", now: now)) == nil)
        precondition((try? attempt.request(code: "valid_code", now: now.addingTimeInterval(601))) == nil)
        precondition((try? OpenRouterOAuth.Attempt(verifier: "short", challenge: challenge, now: now)) == nil)
        let key = "sk-or-v1-" + String(repeating: "a", count: 64)
        let data = try JSONSerialization.data(withJSONObject: ["key": key])
        func response(_ status: Int, url: URL = OpenRouterOAuth.exchangeURL) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        }
        let issued = try await OpenRouterOAuth.exchange(attempt, code: "oneUseCode_123") { req in
            precondition(req == wire)
            return (data, response(200))
        }
        precondition(issued == key)
        let unauthorized = try? OpenRouterOAuth.responseKey(data, response: response(401))
        precondition(unauthorized == nil)
        precondition((try? OpenRouterOAuth.responseKey(data, response: response(200, url: URL(string:"https://example.com/")!))) == nil)
        precondition((try? OpenRouterOAuth.responseKey(Data(repeating: 32, count: 65_537), response: response(200))) == nil)
        precondition(!OpenRouterOAuth.validKey("sk-ant-api-key") && !OpenRouterOAuth.validKey("sk-or-v1-bad\nkey"))
        do {
            _ = try await OpenRouterOAuth.exchange(attempt, code: "oneUseCode_123") { _ in
                preconditionFailure("replay sent to transport")
            }
            preconditionFailure("replay returned a key")
        } catch OpenRouterOAuth.Failure.consumed {}
        let cancellable = try OpenRouterOAuth.Attempt(verifier: verifier, challenge: challenge, now: now)
        let task = Task { try await OpenRouterOAuth.exchange(cancellable, code: "oneUseCode_123") { _ in
            // Simulate a transport that returns even after cancellation.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return (data, response(200))
        } }
        task.cancel()
        do { _ = try await task.value; preconditionFailure("cancelled exchange returned key") }
        catch is CancellationError {}
        print("OpenRouter OAuth fixed-endpoint PKCE, receipt validation, expiry and cancellation passed")
    }
}
