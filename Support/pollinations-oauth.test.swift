import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
struct PollinationsOAuthTest {
    static func check(_ condition: @autoclosure () -> Bool) {
        precondition(condition())
    }
    static func rejects(_ work: () throws -> Void) {
        do { try work(); preconditionFailure("Expected rejection") } catch {}
    }
    static func response(_ url: URL, _ code: Int = 200) -> URLResponse {
        HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
    }
    static func data(_ json: String) -> Data { Data(json.utf8) }
    static let fixture = """
    {"device_code":"generated_device_code_1234","user_code":"ABCD-1234","verification_uri":"https://enter.pollinations.ai/device","verification_uri_complete":"https://enter.pollinations.ai/device?user_code=ABCD-1234","expires_in":1800,"interval":5}
    """
    static func main() async throws {
        let device = try PollinationsOAuth.deviceRequest()
        let body = try JSONSerialization.jsonObject(with: device.httpBody!) as! [String: Any]
        check(device.url == PollinationsOAuth.deviceURL && device.httpMethod == "POST")
        check(body["models"] as? String == "text" && body["scope"] as? String == "")
        check(body["expiry"] as? Int == 7 && body["budget"] as? Int == 5 && body["client_id"] == nil)
        check(device.value(forHTTPHeaderField: "Authorization") == nil)
        let appKey = try PollinationsOAuth.deviceRequest(appKey: "pk_publickey_12345")
        let keyed = try JSONSerialization.jsonObject(with: appKey.httpBody!) as! [String: Any]
        check(keyed["client_id"] as? String == "pk_publickey_12345")
        rejects { _ = try PollinationsOAuth.deviceRequest(appKey: "sk_not_a_public_key") }

        let now = Date()
        let challenge = try PollinationsOAuth.parseChallenge(data(fixture), response: response(PollinationsOAuth.deviceURL), now: now)
        check(challenge.interval == 5 && challenge.expiresAt == now.addingTimeInterval(1800))
        check(challenge.userCode == "ABCD-1234" && challenge.verificationURL == PollinationsOAuth.verificationURL)
        check(challenge.verificationURL.query == nil && challenge.verificationURL.host == "enter.pollinations.ai")
        let token = try PollinationsOAuth.tokenRequest(challenge, now: now)
        let content = String(data: token.httpBody!, encoding: .utf8)!
        check(token.url == PollinationsOAuth.tokenURL && token.httpMethod == "POST")
        check(content == "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code&device_code=generated_device_code_1234")
        rejects { _ = try PollinationsOAuth.tokenRequest(challenge, now: now.addingTimeInterval(1800)) }
        rejects { _ = try PollinationsOAuth.parseChallenge(data(fixture.replacingOccurrences(of: "https://enter.pollinations.ai/device", with: "https://evil.example/device")), response: response(PollinationsOAuth.deviceURL)) }
        rejects { _ = try PollinationsOAuth.parseChallenge(data(fixture.replacingOccurrences(of: "1800", with: "1801")), response: response(PollinationsOAuth.deviceURL)) }
        rejects { _ = try PollinationsOAuth.parseChallenge(data(fixture), response: response(URL(string: "https://evil.example")!)) }

        func parse(_ raw: String, status: Int = 200) throws -> PollinationsOAuth.PollResult {
            try PollinationsOAuth.parseToken(data(raw), response: response(PollinationsOAuth.tokenURL, status), now: now)
        }
        let pending = try parse(#"{"error":"authorization_pending"}"#, status: 400)
        check(pending == .pending)
        let slow = try parse(#"{"error":"slow_down"}"#, status: 400)
        check(slow == .slowDown)
        let limited = try parse("", status: 429)
        check(limited == .slowDown)
        let denied = try parse(#"{"error":"access_denied"}"#, status: 400)
        check(denied == .denied)
        let expired = try parse(#"{"error":"expired_token"}"#, status: 400)
        check(expired == .expired)
        let success = try parse(#"{"access_token":"sk_valid_test12345","token_type":"bearer","expires_in":604800,"scope":""}"#)
        check(success == .authorized(.init(key: "sk_valid_test12345", expiresAt: now.addingTimeInterval(604800))))
        let noExpiry = try parse(#"{"access_token":"sk_valid_test12345","token_type":"Bearer"}"#)
        check(noExpiry == .authorized(.init(key: "sk_valid_test12345", expiresAt: nil)))
        rejects { _ = try parse(#"{"access_token":"pk_not_a_secret","token_type":"bearer"}"#) }
        rejects { _ = try parse(#"{"access_token":"sk_valid_test12345","token_type":"bearer","scope":"keys"}"#) }
        rejects { _ = try parse(#"{"access_token":"sk_valid_test12345","token_type":"bearer","refresh_token":"unsafe"}"#) }
        rejects { _ = try parse(#"{"access_token":"sk_valid_test12345","token_type":"bearer","expires_in":0}"#) }
        rejects { _ = try parse(#"{"access_token":"sk_valid_test12345","token_type":"bearer"}"#, status: 500) }
        rejects { _ = try parse(#"{"access_token":"sk_valid_test12345","token_type":"bearer","error":"authorization_pending"}"#, status: 400) }
        let early = try await PollinationsOAuth.poll(challenge, transport: { _ in preconditionFailure("Early poll reached wire") })
        check(early == .pending)
        // An older fixture lets us verify rate limiting without sleeping.
        let older = try PollinationsOAuth.parseChallenge(data(fixture), response: response(PollinationsOAuth.deviceURL), now: Date().addingTimeInterval(-10))
        let one = try await PollinationsOAuth.poll(older, transport: { request in
            check(request.url == PollinationsOAuth.tokenURL)
            return (data(#"{"error":"slow_down"}"#), response(PollinationsOAuth.tokenURL, 400))
        })
        check(one == .slowDown)
        let second = try await PollinationsOAuth.poll(older, transport: { _ in preconditionFailure("Slow_down retry reached wire") })
        check(second == .pending)
        await older.cancel()
        let cancelled = try await PollinationsOAuth.poll(older, transport: { _ in preconditionFailure("Cancelled attempt reached wire") })
        check(cancelled == .pending)
        print("Pollinations OAuth: device/token wire, scoped request, denied/expired states, validation, poll gating passed")
    }
}
