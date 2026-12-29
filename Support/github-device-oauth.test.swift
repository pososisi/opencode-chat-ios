import Foundation

@main struct GitHubDeviceOAuthFixtures {
    static func wire(_ json: String) throws -> GitHubDeviceOAuth.Wire {
        try JSONDecoder().decode(GitHubDeviceOAuth.Wire.self, from: Data(json.utf8))
    }
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1000)
        let challenge = try GitHubDeviceOAuth.challenge(wire(#"{"device_code":"synthetic-device-code-only","user_code":"ABCD-1234","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#), now: now)
        precondition(challenge.userCode == "ABCD-1234" && challenge.interval == 5 && challenge.expiresAt == now.addingTimeInterval(900))
        for invalid in ["https://example.test/login/device", "https://github.com/login/device?x=bad", "http://github.com/login/device"] {
            let response = try wire("{\"device_code\":\"synthetic-device-code-only\",\"user_code\":\"ABCD-1234\",\"verification_uri\":\"\(invalid)\",\"expires_in\":900,\"interval\":5}")
            do { _ = try GitHubDeviceOAuth.challenge(response); preconditionFailure("untrusted URL accepted") } catch GitHubDeviceOAuth.Failure.malformed {}
        }
        switch try GitHubDeviceOAuth.pollResult(wire(#"{"error":"authorization_pending"}"#)) { case .pending: break; default: preconditionFailure("wrong pending") }
        switch try GitHubDeviceOAuth.pollResult(wire(#"{"error":"slow_down","interval":10}"#)) { case .slowDown(let value): precondition(value == 10); default: preconditionFailure("wrong slow down") }
        switch try GitHubDeviceOAuth.pollResult(wire(#"{"error":"access_denied"}"#)) { case .denied: break; default: preconditionFailure("wrong denied") }
        switch try GitHubDeviceOAuth.pollResult(wire(#"{"error":"expired_token"}"#)) { case .expired: break; default: preconditionFailure("wrong expired") }
        let pair = try GitHubDeviceOAuth.token(wire(#"{"access_token":"synthetic-access-token","refresh_token":"synthetic-refresh-token","token_type":"bearer","scope":"repo,workflow,project","expires_in":28800,"refresh_token_expires_in":15897600}"#), now: now)
        precondition(pair.accessToken == "synthetic-access-token" && pair.refreshToken == "synthetic-refresh-token" && pair.expiresAt == now.addingTimeInterval(28800) && pair.refreshExpiresAt == now.addingTimeInterval(15897600))
        precondition(pair.scopeReported && Set(pair.scopes) == Set(["repo","workflow","project"]) && GitHubDeviceOAuth.hasRequiredScopes(pair.scopes))
        precondition(!GitHubDeviceOAuth.hasRequiredScopes(["repo","workflow"]))
        precondition(!GitHubDeviceOAuth.hasRequiredScopes(["repo","project"]))
        let omitted = try GitHubDeviceOAuth.token(wire(#"{"access_token":"synthetic-access-token","token_type":"bearer"}"#))
        precondition(!omitted.scopeReported)
        let empty = try GitHubDeviceOAuth.token(wire(#"{"access_token":"synthetic-access-token","token_type":"bearer","scope":""}"#))
        precondition(empty.scopeReported && empty.scopes.isEmpty)
        do { _ = try GitHubDeviceOAuth.token(wire(#"{"access_token":"bad token body","token_type":"bearer"}"#)); preconditionFailure("invalid token accepted") } catch GitHubDeviceOAuth.Failure.malformed {}
        print("GitHub OAuth transport fixtures passed")
    }
}
