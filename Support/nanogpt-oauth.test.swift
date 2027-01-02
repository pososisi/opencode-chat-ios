import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
enum NanoGPTOAuthTests {
    static func main() async throws {
        let now = Date()
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let challenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        let state = String(repeating: "S", count: 43)
        func fresh() throws -> NanoGPTOAuth.Attempt {
            try .init(verifier: verifier, challenge: challenge, state: state, port: 52211, now: now)
        }
        let attempt = try fresh()
        let callback = "http://127.0.0.1:52211/callback?code=unique_code-123&state=" + state
        let auth = URLComponents(url: attempt.authorizationURL, resolvingAgainstBaseURL: false)!
        let fields = Dictionary(uniqueKeysWithValues: auth.queryItems!.map { ($0.name, $0.value ?? "") })
        precondition(auth.scheme == "https" && auth.host == "nano-gpt.com" && auth.path == "/auth")
        precondition(fields == ["callback_url": attempt.callbackURL.absoluteString, "code_challenge": challenge,
                                  "code_challenge_method": "S256", "scope": "api.use models.read", "state": state])
        precondition(!attempt.authorizationURL.absoluteString.contains(verifier))
        #if canImport(CryptoKit)
        let a = try NanoGPTOAuth.Attempt.fresh(now: now)
        let b = try NanoGPTOAuth.Attempt.fresh(now: now)
        precondition(a.authorizationURL != b.authorizationURL)
        #endif

        let request = try attempt.request(callback: callback)
        precondition(request.url == NanoGPTOAuth.exchangeURL && request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
        precondition(body == ["grant_type": "authorization_code", "code": "unique_code-123", "code_verifier": verifier])
        for bad in [
            "unique_code-123", "https://127.0.0.1:52211/callback?code=unique_code-123&state=" + state,
            callback.replacingOccurrences(of: ":52211", with: ":52212"),
            callback.replacingOccurrences(of: "/callback", with: "/callback/"),
            callback.replacingOccurrences(of: "127.0.0.1", with: "localhost"),
            callback.replacingOccurrences(of: "127.0.0.1", with: "user@127.0.0.1"),
            callback.replacingOccurrences(of: state, with: "wrong-state"),
            callback + "&state=" + state,
            callback + "&code=other_code",
            callback + "&extra=unverified",
            callback + "#fragment",
            callback.replacingOccurrences(of: "unique_code-123", with: "sk-nano-" + String(repeating: "a", count: 64)),
            "http://127.0.0.1:52211/callback?state=" + state + "&error=access_denied"
        ] { precondition((try? attempt.request(callback: bad)) == nil) }
        precondition((try? attempt.request(callback: callback, now: now.addingTimeInterval(601))) == nil)

        let key = "sk-nano-" + String(repeating: "a", count: 64)
        func receipt(key: String = key, token: String? = nil, scope: String = "models.read api.use") throws -> Data {
            try JSONSerialization.data(withJSONObject: ["key": key, "access_token": token ?? key,
                                                         "token_type": "Bearer", "scope": scope, "user_id": "redacted"])
        }
        func response(_ status: Int = 200, url: URL = NanoGPTOAuth.exchangeURL) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        }
        let data = try receipt()
        let issued = try await NanoGPTOAuth.exchange(attempt, callback: callback) { req in
            precondition(req.url == request.url && req.httpMethod == request.httpMethod)
            return (data, response())
        }
        precondition(issued == key)
        do {
            _ = try await NanoGPTOAuth.exchange(attempt, callback: callback) { _ in
                preconditionFailure("replayed attempt reached transport")
            }
            preconditionFailure("replayed attempt accepted")
        } catch NanoGPTOAuth.Failure.consumed {}
        precondition((try? NanoGPTOAuth.responseKey(data, response: response(401))) == nil)
        precondition((try? NanoGPTOAuth.responseKey(data, response: response(url: URL(string: "https://other.example/")!))) == nil)
        precondition((try? NanoGPTOAuth.responseKey(receipt(token: "different"), response: response())) == nil)
        precondition((try? NanoGPTOAuth.responseKey(receipt(scope: "models.read api.use admin"), response: response())) == nil)
        precondition((try? NanoGPTOAuth.responseKey(receipt(key: "sk-or-not-nanogpt"), response: response())) == nil)
        precondition((try? NanoGPTOAuth.responseKey(Data(repeating: 32, count: 65_537), response: response())) == nil)

        let denied = try fresh()
        do {
            _ = try await NanoGPTOAuth.exchange(denied, callback: callback) { _ in
                (Data(), response(403))
            }
            preconditionFailure("denial accepted")
        } catch NanoGPTOAuth.Failure.rejected {}
        do {
            _ = try await NanoGPTOAuth.exchange(denied, callback: callback) { _ in preconditionFailure("ambiguous exchange retried") }
            preconditionFailure("replay accepted")
        } catch NanoGPTOAuth.Failure.consumed {}

        let cancelled = try fresh()
        let task = Task { try await NanoGPTOAuth.exchange(cancelled, callback: callback) { _ in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return (data, response())
        } }
        task.cancel()
        do { _ = try await task.value; preconditionFailure("cancelled exchange returned key") }
        catch is CancellationError {}
        print("NanoGPT OAuth callback/state PKCE, fixed exchange, exact receipt, denial, one-use replay and cancellation passed")
    }
}
