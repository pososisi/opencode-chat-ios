import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main struct ThaiRouterOAuthTest {
    static func main() async throws {
        typealias API = ThaiRouterOAuth
        let now = Date()
        let clientID = "mcp_mock123"
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let challenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        let state = String(repeating: "s", count: 43)
        func response(_ status: Int, _ url: URL) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        }
        let registrationData = try JSONSerialization.data(withJSONObject: [
            "client_id": clientID, "redirect_uris": [API.redirectURI], "token_endpoint_auth_method": "none"
        ])
        let actualID = try await API.register { request in
            precondition(request.url == API.registrationURL && request.httpMethod == "POST")
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            precondition(Set(body.keys) == ["client_name", "redirect_uris"])
            precondition(body["client_name"] as? String == "Opened Chat" && body["redirect_uris"] as? [String] == [API.redirectURI])
            return (registrationData, response(201, API.registrationURL))
        }
        precondition(actualID == clientID)
        precondition((try? API.registeredClientID(registrationData, response: response(302, API.registrationURL))) == nil)
        precondition((try? API.registeredClientID(registrationData, response: response(201, URL(string:"https://example.com")!))) == nil)

        let attempt = try API.Attempt(clientID: clientID, verifier: verifier, challenge: challenge, state: state, now: now)
        let components = URLComponents(url: attempt.authorizationURL, resolvingAgainstBaseURL: false)!
        precondition(components.scheme == "https" && components.host == "thairouter.ai" && components.path == "/oauth/authorize")
        let query = Dictionary(uniqueKeysWithValues: components.queryItems!.map { ($0.name, $0.value ?? "") })
        precondition(query == [
            "response_type": "code", "client_id": clientID, "redirect_uri": API.redirectURI, "scope":"chat",
            "state":state, "code_challenge":challenge, "code_challenge_method":"S256"
        ])
        precondition(!attempt.authorizationURL.absoluteString.contains(verifier))
        #if canImport(CryptoKit)
        let freshA = try API.Attempt.fresh(clientID: clientID), freshB = try API.Attempt.fresh(clientID: clientID)
        precondition(freshA.authorizationURL != freshB.authorizationURL)
        #endif

        let callback = API.redirectURI + "?code=one%2Buse%26code&state=" + state
        let wire = try attempt.request(callback: callback, now: now)
        precondition(wire.url == API.tokenURL && wire.httpMethod == "POST")
        precondition(wire.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        let body = String(data: wire.httpBody!, encoding: .utf8)!
        precondition(body.contains("code=one%2Buse%26code&"))
        precondition(body.contains("client_id=" + clientID))
        precondition(body.contains("code_verifier=" + verifier))
        precondition(body.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A48173%2Fopened-chat%2Fthairouter%2Foauth"))
        precondition((try? attempt.request(callback: callback, now: now.addingTimeInterval(601))) == nil)
        for wrong in [
            callback.replacingOccurrences(of: state, with: "incorrect"),
            callback.replacingOccurrences(of: "127.0.0.1", with: "localhost"),
            callback.replacingOccurrences(of: "48173", with: "48172"),
            callback.replacingOccurrences(of: "/opened-chat/", with: "/other/"),
            callback + "&state=" + state, callback + "&code=duplicate",
            callback + "#fragment",
            API.redirectURI + "?error=access_denied&state=" + state,
            API.redirectURI + "?code=sk-tr-abc&state=" + state,
            "https://example.com?code=abc&state=" + state
        ] {
            precondition((try? attempt.request(callback: wrong, now: now)) == nil)
        }

        let key = "sk-tr-" + String(repeating: "a", count: 48)
        let result = try JSONSerialization.data(withJSONObject: ["access_token":key, "token_type":"Bearer", "scope":"chat", "expires_in": 3600])
        let issued = try await API.exchange(attempt, callback: callback) { request in
            precondition(request == wire)
            return (result, response(200, API.tokenURL))
        }
        precondition(issued == key)
        let expiryAttempt = try API.Attempt(clientID: clientID, verifier: verifier, challenge: challenge, state: state, now: now)
        let issuedCredential = try await API.exchangeCredential(expiryAttempt, callback: callback) { request in
            precondition(request == wire)
            return (result, response(200, API.tokenURL))
        }
        precondition(issuedCredential.key == key)
        precondition(abs(issuedCredential.expiresAt!.timeIntervalSinceNow - 3600) < 2)
        do {
            _ = try await API.exchange(attempt, callback: callback) { _ in
                preconditionFailure("Replayed exchange sent another request")
            }
            preconditionFailure("Replayed exchange was accepted")
        } catch API.Failure.alreadyUsed {}
        let concurrentAttempt = try API.Attempt(clientID: clientID, verifier: verifier, challenge: challenge, state: state, now: now)
        actor Counter {
            var calls = 0
            func bump() { calls += 1 }
        }
        let counter = Counter()
        let a = Task {
            try await API.exchange(concurrentAttempt, callback: callback) { _ in
                await counter.bump()
                try await Task.sleep(nanoseconds: 100_000_000)
                return (result, response(200, API.tokenURL))
            }
        }
        let b = Task {
            try await API.exchange(concurrentAttempt, callback: callback) { _ in
                await counter.bump()
                try await Task.sleep(nanoseconds: 100_000_000)
                return (result, response(200, API.tokenURL))
            }
        }
        let outcomes = [await a.result, await b.result]
        let calls = await counter.calls
        precondition(calls == 1)
        precondition(outcomes.filter { if case .success = $0 { return true }; return false }.count == 1)
        precondition(outcomes.filter { if case .failure(API.Failure.alreadyUsed) = $0 { return true }; return false }.count == 1)
        let deterministicCredential = try API.responseCredential(result, response: response(200, API.tokenURL), now: now)
        precondition(deterministicCredential.expiresAt == now.addingTimeInterval(3600))
        for invalid in [0, -1, Int.max] {
            let bad = try JSONSerialization.data(withJSONObject: ["access_token":key, "token_type":"Bearer", "scope":"chat", "expires_in":invalid])
            precondition((try? API.responseCredential(bad, response: response(200, API.tokenURL), now: now)) == nil)
        }
        precondition((try? API.responseKey(result, response: response(401, API.tokenURL))) == nil)
        precondition((try? API.responseKey(result, response: response(200, URL(string:"https://wrong.example")!))) == nil)
        precondition((try? API.responseKey(Data(repeating: 1, count: 65_537), response: response(200, API.tokenURL))) == nil)
        let extraScope = try JSONSerialization.data(withJSONObject: ["access_token":key, "token_type":"Bearer", "scope":"chat speech"])
        precondition((try? API.responseKey(extraScope, response: response(200, API.tokenURL))) == nil)
        let forever = try JSONSerialization.data(withJSONObject: ["access_token":key, "token_type":"Bearer", "scope":"chat"])
        precondition((try? API.responseKey(forever, response: response(200, API.tokenURL))) == key)
        let noExpiration = try API.responseCredential(forever, response: response(200, API.tokenURL), now: now)
        precondition(noExpiration.expiresAt == nil)
        precondition(!API.validKey("sk-other-abc") && !API.validKey("sk-tr-bad\nkey"))
        for unexpected: Any in ["refresh", NSNull()] {
            let unexpectedRefresh = try JSONSerialization.data(withJSONObject: [
                "access_token": key, "token_type":"Bearer", "scope":"chat", "refresh_token": unexpected
            ])
            precondition((try? API.responseCredential(unexpectedRefresh, response: response(200, API.tokenURL))) == nil)
        }
        let cancelAttempt = try API.Attempt(clientID: clientID, verifier: verifier, challenge: challenge, state: state, now: now)
        let task = Task {
            try await API.exchange(cancelAttempt, callback: callback) { _ in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                return (result, response(200, API.tokenURL))
            }
        }
        task.cancel()
        do { _ = try await task.value; preconditionFailure("Cancelled exchange returned key") }
        catch is CancellationError {}
        print("ThaiRouter OAuth DCR, exact chat-only PKCE request, callback state/URI, fixed endpoints, expiry, cancellation passed")
    }
}
