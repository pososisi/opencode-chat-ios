import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct GitHubOAuthToken: Codable, Equatable {
    let accessToken: String
    let refreshToken: String?
    let scopes: [String]
    let scopeReported: Bool
    let expiresAt: Date?
    let refreshExpiresAt: Date?
}

struct GitHubCredential: Codable, Equatable {
    let token: String
    let kind: String
    let scopes: [String]
    let expiresAt: Date?
    let login: String?
    let accountID: Int?
    let clientID: String?
    let refreshToken: String?
    let refreshExpiresAt: Date?

    var expired: Bool { expiresAt.map { $0 <= Date() } ?? false }
    var needsRefresh: Bool { expiresAt.map { $0.timeIntervalSinceNow <= 120 } ?? false }
    var canRefresh: Bool {
        kind == "oauth" && clientID.map(GitHubDeviceOAuth.validClientID) == true
        && refreshToken.map(GitHubDeviceOAuth.validToken) == true
        && (refreshExpiresAt.map { $0 > Date() } ?? true)
    }
}

struct GitHubDeviceOAuth {
    static let browser = URL(string: "https://github.com/login/device")!
    static let requestedScopes = ["repo", "workflow", "project", "offline_access"]
    static let clientIDKey = "OpenedChatGitHubOAuthClientID"
    static var configuredClientID: String? {
        let bundled = Bundle.main.object(forInfoDictionaryKey: clientIDKey) as? String ?? ""
        return validClientID(bundled) ? bundled : nil
    }
    static func validClientID(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9_]{10,100}$", options: .regularExpression) != nil
    }
    static func validToken(_ value: String) -> Bool {
        (10...4096).contains(value.utf8.count) && value.utf8.allSatisfy { $0 > 32 && $0 < 127 }
    }
    static func normalizedScopes(_ value: String) -> [String] {
        let set = Set(value.split { $0 == "," || $0.isWhitespace }.map(String.init))
        return ["repo", "workflow", "project", "read:project", "public_repo"].filter(set.contains)
    }
    static func hasRequiredScopes(_ scopes: [String]) -> Bool {
        scopes.contains("repo") && scopes.contains("workflow") && scopes.contains("project")
    }
    struct Challenge {
        fileprivate let deviceCode: String
        let userCode: String
        let expiresAt: Date
        let interval: Int
    }
    enum Poll {
        case pending
        case slowDown(Int?)
        case granted(GitHubOAuthToken)
        case denied, expired
    }
    enum Failure: Error {
        case invalidClient, unsupported, malformed, unreachable, rejected, refreshRejected
    }
    struct Wire: Decodable {
        var device_code: String?
        var user_code: String?
        var verification_uri: String?
        var expires_in: Int?
        var interval: Int?
        var access_token: String?
        var token_type: String?
        var scope: String?
        var refresh_token: String?
        var refresh_token_expires_in: Int?
        var error: String?
    }
    let clientID: String
    func start() async throws -> Challenge {
        guard Self.validClientID(clientID) else { throw Failure.invalidClient }
        let result = try await post("device/code", fields: ["client_id": clientID, "scope": Self.requestedScopes.joined(separator: " ")])
        if let error = result.error { throw Self.mapError(error) }
        return try Self.challenge(result)
    }
    static func challenge(_ result: Wire, now: Date = Date()) throws -> Challenge {
        guard let device = result.device_code, Self.validToken(device),
              let code = result.user_code, code.range(of: "^[A-Z0-9]{4}-[A-Z0-9]{4}$", options: .regularExpression) != nil,
              result.verification_uri == Self.browser.absoluteString,
              let expires = result.expires_in, (1...3600).contains(expires),
              let interval = result.interval, (1...300).contains(interval) else { throw Failure.malformed }
        return Challenge(deviceCode: device, userCode: code, expiresAt: now.addingTimeInterval(Double(expires)), interval: interval)
    }
    func poll(_ challenge: Challenge) async throws -> Poll {
        if Date() >= challenge.expiresAt { return .expired }
        let result = try await post("oauth/access_token", fields: ["client_id": clientID, "device_code": challenge.deviceCode, "grant_type": "urn:ietf:params:oauth:grant-type:device_code"])
        return try Self.pollResult(result)
    }
    static func pollResult(_ result: Wire, now: Date = Date()) throws -> Poll {
        if let error = result.error {
            switch error {
            case "authorization_pending": return .pending
            case "slow_down": return .slowDown(result.interval)
            case "access_denied": return .denied
            case "expired_token", "incorrect_device_code": return .expired
            default: throw Self.mapError(error)
            }
        }
        return .granted(try Self.token(result, now: now))
    }
    func refresh(_ refreshToken: String) async throws -> GitHubOAuthToken {
        guard Self.validClientID(clientID), Self.validToken(refreshToken) else { throw Failure.refreshRejected }
        let result = try await post("oauth/access_token", fields: ["client_id": clientID, "refresh_token": refreshToken, "grant_type": "refresh_token"])
        if let error = result.error {
            switch error {
            case "bad_refresh_token", "expired_token", "incorrect_client_credentials", "incorrect_client_id", "device_flow_disabled", "unsupported_grant_type", "access_denied":
                throw Failure.refreshRejected
            default: throw Self.mapError(error)
            }
        }
        let token = try Self.token(result)
        guard token.refreshToken != nil, token.expiresAt != nil, token.refreshExpiresAt != nil else { throw Failure.refreshRejected }
        return token
    }
    static func token(_ result: Wire, now: Date = Date()) throws -> GitHubOAuthToken {
        guard let token = result.access_token, Self.validToken(token), result.token_type?.lowercased() == "bearer" else { throw Failure.malformed }
        func expiry(_ seconds: Int?) throws -> Date? {
            guard let seconds else { return nil }
            guard (1...63_072_000).contains(seconds) else { throw Failure.malformed }
            return now.addingTimeInterval(Double(seconds))
        }
        let expiresAt = try expiry(result.expires_in)
        let refreshExpiresAt = try expiry(result.refresh_token_expires_in)
        if let refresh = result.refresh_token {
            guard Self.validToken(refresh), expiresAt != nil else { throw Failure.malformed }
        } else if refreshExpiresAt != nil { throw Failure.malformed }
        return GitHubOAuthToken(accessToken: token, refreshToken: result.refresh_token, scopes: normalizedScopes(result.scope ?? ""), scopeReported: result.scope != nil, expiresAt: expiresAt, refreshExpiresAt: refreshExpiresAt)
    }
    private static func mapError(_ error: String) -> Failure {
        switch error {
        case "incorrect_client_credentials", "incorrect_client_id": return .invalidClient
        case "device_flow_disabled", "unsupported_grant_type": return .unsupported
        default: return .rejected
        }
    }
    private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private func post(_ path: String, fields: [String: String]) async throws -> Wire {
        let url = URL(string: "https://github.com/login/" + path)!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = fields.sorted(by: { $0.key < $1.key }).map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")
        }.joined(separator: "&").data(using: .utf8)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: RejectRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let data: Data; let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { try Task.checkCancellation(); throw Failure.unreachable }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url == url, data.count <= 65536 else { throw Failure.malformed }
        if (500...599).contains(http.statusCode) { throw Failure.unreachable }
        guard (200..<300).contains(http.statusCode) || [400, 401, 403, 429].contains(http.statusCode),
              let result = try? JSONDecoder().decode(Wire.self, from: data) else { throw Failure.rejected }
        return result
    }
}
