import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
struct AnyRouterOAuthTest {
    static func check(_ condition: @autoclosure () -> Bool) { precondition(condition()) }
    static func rejects(_ work: () throws -> Void) {
        do { try work(); preconditionFailure("Expected rejection") } catch {}
    }
    static func response(_ url: URL, _ code: Int = 200) -> URLResponse {
        HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
    }
    static func data(_ json: String) -> Data { Data(json.utf8) }
    static let fixture = """
    {"device_code":"generated_device_code_1234","user_code":"K4RT-9WPZ","verification_uri":"https://anyrouter.dev/cli/device","verification_uri_complete":"https://anyrouter.dev/cli/device?code=K4RT-9WPZ","expires_in":600,"interval":5}
    """
    static let key = "sk-ar-v1-fixed_fixture_key_123456789"
    static func main() async throws {
        let device = try AnyRouterOAuth.deviceRequest()
        let body = try JSONSerialization.jsonObject(with: device.httpBody!) as! [String: String]
        check(device.url == AnyRouterOAuth.deviceURL && device.httpMethod == "POST")
        check(body == ["client_name": "Opened Chat", "scope": "inference", "key_label": "Opened Chat"])
        check(device.value(forHTTPHeaderField: "Authorization") == nil)
        check(AnyRouterOAuth.baseURL == "https://anyrouter.dev/api/v1")
        let started = try await AnyRouterOAuth.start(transport: { request in
            check(request.url == AnyRouterOAuth.deviceURL)
            return (data(fixture), response(AnyRouterOAuth.deviceURL))
        })
        check(started.userCode == "K4RT-9WPZ")
        let now = Date()
        let challenge = try AnyRouterOAuth.parseChallenge(data(fixture), response: response(AnyRouterOAuth.deviceURL), now: now)
        check(challenge.interval == 5 && challenge.expiresAt == now.addingTimeInterval(600))
        check(challenge.userCode == "K4RT-9WPZ" && challenge.verificationURL == AnyRouterOAuth.verificationURL)
        check(challenge.verificationURL.query == nil && challenge.verificationURL.host == "anyrouter.dev")
        let token = try AnyRouterOAuth.tokenRequest(challenge, now: now)
        check(token.url == AnyRouterOAuth.tokenURL && token.httpMethod == "POST")
        check(token.value(forHTTPHeaderField: "Authorization") == nil)
        check(token.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        check(String(data: token.httpBody!, encoding: .utf8)! == "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code&device_code=generated_device_code_1234")
        rejects { _ = try AnyRouterOAuth.tokenRequest(challenge, now: now.addingTimeInterval(600)) }
        for (old, new) in [("https://anyrouter.dev/cli/device", "https://anyrouter.top/cli/device"),
                           ("?code=K4RT-9WPZ", "?code=K4RT-9WPZ&evil=1"),
                           ("?code=K4RT-9WPZ", "?code=AAAA-BBBB"),
                           ("600", "601"), ("interval\":5", "interval\":1"),
                           ("generated_device_code_1234", "sk-ar-v1-pretend-key_123456")] {
            rejects { _ = try AnyRouterOAuth.parseChallenge(data(fixture.replacingOccurrences(of: old, with: new)), response: response(AnyRouterOAuth.deviceURL)) }
        }
        rejects { _ = try AnyRouterOAuth.parseChallenge(data(fixture), response: response(URL(string: "https://anyrouter.top")!)) }
        rejects { _ = try AnyRouterOAuth.parseChallenge(Data(repeating: 0, count: 65537), response: response(AnyRouterOAuth.deviceURL)) }

        func parse(_ raw: String, status: Int = 200) throws -> AnyRouterOAuth.PollResult {
            try AnyRouterOAuth.parseToken(data(raw), response: response(AnyRouterOAuth.tokenURL, status), now: now)
        }
        for (error, expected) in [("authorization_pending", AnyRouterOAuth.PollResult.pending),
                                   ("slow_down", .slowDown), ("access_denied", .denied), ("expired_token", .expired)] {
            let parsed = try parse("{\"error\":\"\(error)\"}", status: 400)
            check(parsed == expected)
        }
        let limited = try parse("", status: 429)
        check(limited == .slowDown)
        let success = try parse(#"{"access_token":"sk-ar-v1-fixed_fixture_key_123456789","token_type":"bearer","expires_in":604800,"scope":"inference"}"#)
        check(success == .authorized(.init(key: key, expiresAt: now.addingTimeInterval(604800))))
        let noExpiry = try parse(#"{"access_token":"sk-ar-v1-fixed_fixture_key_123456789","token_type":"Bearer","scope":"inference"}"#)
        check(noExpiry == .authorized(.init(key: key, expiresAt: nil)))
        rejects { _ = try parse(#"{"access_token":"sk-or-v1-fixture_key_123456789","token_type":"bearer","scope":"inference"}"#) }
        rejects { _ = try parse(#"{"access_token":"sk-ar-v1-fixed_fixture_key_123456789","token_type":"bearer","scope":"inference write:llm-keys"}"#) }
        rejects { _ = try parse(#"{"access_token":"sk-ar-v1-fixed_fixture_key_123456789","token_type":"bearer"}"#) }
        rejects { _ = try parse(#"{"access_token":"sk-ar-v1-fixed_fixture_key_123456789","token_type":"bearer","scope":"inference","refresh_token":"unsafe"}"#) }
        rejects { _ = try parse(#"{"access_token":"sk-ar-v1-fixed_fixture_key_123456789","token_type":"bearer","scope":"inference","expires_in":0}"#) }
        rejects { _ = try parse(#"{"access_token":"sk-ar-v1-fixed_fixture_key_123456789","token_type":"bearer","scope":"inference"}"#, status: 500) }
        rejects { _ = try parse(#"{"access_token":"sk-ar-v1-fixed_fixture_key_123456789","token_type":"bearer","scope":"inference","error":"authorization_pending"}"#, status: 400) }

        let early = try await AnyRouterOAuth.poll(challenge, transport: { _ in preconditionFailure("Early poll reached wire") })
        check(early == .pending)
        let older = try AnyRouterOAuth.parseChallenge(data(fixture), response: response(AnyRouterOAuth.deviceURL), now: Date().addingTimeInterval(-10))
        let one = try await AnyRouterOAuth.poll(older, transport: { request in
            check(request.url == AnyRouterOAuth.tokenURL)
            return (data(#"{"error":"slow_down"}"#), response(AnyRouterOAuth.tokenURL, 400))
        })
        check(one == .slowDown)
        let second = try await AnyRouterOAuth.poll(older, transport: { _ in preconditionFailure("Slow-down retry reached wire") })
        check(second == .pending)
        await older.cancel()
        let cancelled = try await AnyRouterOAuth.poll(older, transport: { _ in preconditionFailure("Cancelled attempt reached wire") })
        check(cancelled == .pending)
        let expiredChallenge = try AnyRouterOAuth.parseChallenge(data(fixture), response: response(AnyRouterOAuth.deviceURL), now: Date().addingTimeInterval(-601))
        let expired = try await AnyRouterOAuth.poll(expiredChallenge, transport: { _ in preconditionFailure("Expired attempt reached wire") })
        check(expired == .expired)
        let concurrent = try AnyRouterOAuth.parseChallenge(data(fixture), response: response(AnyRouterOAuth.deviceURL), now: Date().addingTimeInterval(-10))
        let work = Task {
            try await AnyRouterOAuth.poll(concurrent, transport: { _ in
                try? await Task.sleep(nanoseconds: 300_000_000)
                return (data(#"{"access_token":"sk-ar-v1-fixed_fixture_key_123456789","token_type":"bearer","scope":"inference"}"#), response(AnyRouterOAuth.tokenURL))
            })
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let overlapping = try await AnyRouterOAuth.poll(concurrent, transport: { _ in preconditionFailure("Concurrent poll reached wire") })
        check(overlapping == .pending)
        await concurrent.cancel()
        do {
            _ = try await work.value
            preconditionFailure("Cancelled in-flight attempt returned credentials")
        } catch is CancellationError {}
        print("AnyRouter.dev OAuth device wire, exact origin, inference-only scope, expiry, polling/backoff/cancel passed")
    }
}
