import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Pollinations Pay's documented RFC 8628 device flow. No registered public
/// client is required. An optional publishable client_id is not an API key.
/// Only text generation is requested; no account scopes or refresh tokens.
/// The user can review the spending cap, scope and expiry on its own website.
enum PollinationsOAuth {
    static let baseURL = "https://gen.pollinations.ai/v1"
    static let providerName = "Pollinations OAuth"
    static let defaultExpiryDays = 7
    static let deviceURL = URL(string: "https://enter.pollinations.ai/api/device/code")!
    static let tokenURL = URL(string: "https://enter.pollinations.ai/api/oauth/token")!
    static let verificationURL = URL(string: "https://enter.pollinations.ai/device")!
    static let revokeWebsite = URL(string: "https://enter.pollinations.ai/keys")!

    enum Failure: Error { case malformed, rejected, unavailable, expired }
    struct Credential: Equatable, Sendable {
        let key: String
        let expiresAt: Date?
    }
    enum PollResult: Equatable, Sendable {
        case pending, slowDown, authorized(Credential), denied, expired
    }

    /// Shared among copies of a single challenge. Prevents concurrent polling
    /// and enforces the server's interval and RFC 8628 slow_down backoff.
    fileprivate actor PollGate {
        private var next: Date
        private var interval: TimeInterval
        private var busy = false
        private var ended = false

        init(now: Date, interval: TimeInterval) {
            self.interval = interval
            self.next = now.addingTimeInterval(interval)
        }
        func enter(now: Date, expires: Date) -> Bool {
            guard !ended, !busy, now >= next, now < expires else { return false }
            busy = true
            return true
        }
        @discardableResult
        func finish(_ result: PollResult?, now: Date) -> Bool {
            busy = false
            guard !ended else { return false }
            switch result {
            case .slowDown: interval += 5
            case .authorized, .denied, .expired: ended = true
            case nil, .pending: break
            }
            next = now.addingTimeInterval(interval)
            return true
        }
        func cancel() { ended = true }
    }

    struct DeviceChallenge: Sendable {
        fileprivate let deviceCode: String
        fileprivate let clientID: String?
        fileprivate let gate: PollGate
        let userCode: String
        let verificationURL: URL
        let expiresAt: Date
        let interval: TimeInterval

        fileprivate init(deviceCode: String, clientID: String?, userCode: String, now: Date,
                         expiresIn: Int, interval: TimeInterval) {
            self.deviceCode = deviceCode; self.clientID = clientID
            self.userCode = userCode
            // Show the short code separately; don't open provider-supplied URLs.
            self.verificationURL = PollinationsOAuth.verificationURL
            self.expiresAt = now.addingTimeInterval(TimeInterval(expiresIn))
            self.interval = interval
            self.gate = PollGate(now: now, interval: interval)
        }
        func cancel() async { await gate.cancel() }
    }

    static func validAppKey(_ key: String) -> Bool {
        key.hasPrefix("pk_") && (8...1024).contains(key.utf8.count) && unreserved(key)
    }
    static func validKey(_ key: String) -> Bool {
        key.hasPrefix("sk_") && (12...4096).contains(key.utf8.count) && unreserved(key)
    }
    private static func unreserved(_ value: String) -> Bool {
        value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95, 126].contains($0) }
    }

    static func deviceRequest(appKey: String? = nil) throws -> URLRequest {
        if let appKey, !validAppKey(appKey) { throw Failure.malformed }
        var body: [String: Any] = ["models": "text", "scope": "", "expiry": defaultExpiryDays, "budget": 5]
        if let appKey { body["client_id"] = appKey }
        var request = URLRequest(url: deviceURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func formEncode(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    static func tokenRequest(_ challenge: DeviceChallenge, now: Date = Date()) throws -> URLRequest {
        guard now < challenge.expiresAt else { throw Failure.expired }
        var pairs = [("grant_type", "urn:ietf:params:oauth:grant-type:device_code"), ("device_code", challenge.deviceCode)]
        if let clientID = challenge.clientID { pairs.append(("client_id", clientID)) }
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(pairs.map { formEncode($0.0) + "=" + formEncode($0.1) }.joined(separator: "&").utf8)
        return request
    }

    private static func responseStatus(_ data: Data, _ response: URLResponse, exactURL: URL) throws -> Int {
        guard let http = response as? HTTPURLResponse, http.url == exactURL,
              data.count <= 65536 else { throw Failure.malformed }
        return http.statusCode
    }

    static func parseChallenge(_ data: Data, response: URLResponse, appKey: String? = nil,
                               now: Date = Date()) throws -> DeviceChallenge {
        let status = try responseStatus(data, response, exactURL: deviceURL)
        guard status == 200 else { throw Failure.rejected }
        if let appKey, !validAppKey(appKey) { throw Failure.malformed }
        struct Wire: Decodable {
            let device_code: String
            let user_code: String
            let verification_uri: String
            let verification_uri_complete: String?
            let expires_in: Int
            let interval: Int?
        }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data),
              (16...2048).contains(wire.device_code.utf8.count),
              wire.device_code.utf8.allSatisfy({ (33...126).contains($0) }),
              !wire.device_code.contains("://"),
              (4...32).contains(wire.user_code.utf8.count),
              wire.user_code.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }),
              wire.verification_uri == verificationURL.absoluteString || wire.verification_uri == "/device",
              (1...1800).contains(wire.expires_in),
              (1...60).contains(wire.interval ?? 5) else { throw Failure.malformed }
        // Never use verification_uri_complete as a navigation destination; it
        // contains a code in the URL and the short code is shown separately.
        return DeviceChallenge(deviceCode: wire.device_code, clientID: appKey, userCode: wire.user_code,
                               now: now, expiresIn: wire.expires_in, interval: TimeInterval(wire.interval ?? 5))
    }

    static func parseToken(_ data: Data, response: URLResponse, now: Date = Date()) throws -> PollResult {
        let status = try responseStatus(data, response, exactURL: tokenURL)
        struct Wire: Decodable {
            let error: String?
            let access_token: String?
            let token_type: String?
            let expires_in: Int?
            let scope: String?
            let refresh_token: String?
        }
        if status == 429 {
            return .slowDown
        }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { throw Failure.malformed }
        if let error = wire.error {
            guard wire.access_token == nil, status == 400 || status == 401 else { throw Failure.rejected }
            switch error {
            case "authorization_pending": return .pending
            case "slow_down": return .slowDown
            case "access_denied": return .denied
            case "expired_token", "invalid_grant": return .expired
            default: throw Failure.rejected
            }
        }
        guard status == 200, let key = wire.access_token, validKey(key),
              wire.token_type?.lowercased() == "bearer",
              wire.refresh_token == nil,
              (wire.scope ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              wire.expires_in.map({ (1...31_536_000).contains($0) }) ?? true else { throw Failure.malformed }
        // Omitted expires_in means unknown, not a fabricated seven-day expiry.
        return .authorized(.init(key: key, expiresAt: wire.expires_in.map { now.addingTimeInterval(TimeInterval($0)) }))
    }

    private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)
    private static func send(_ request: URLRequest, transport: Transport?) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        if let transport { return try await transport(request) }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config, delegate: RejectRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            #if canImport(FoundationNetworking)
            return try await session.data(for: request)
            #else
            let (bytes, response) = try await session.bytes(for: request)
            guard response.expectedContentLength <= 65536 else { throw Failure.malformed }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 65536 else { throw Failure.malformed }
                data.append(byte)
            }
            return (data, response)
            #endif
        } catch {
            try Task.checkCancellation()
            throw Failure.unavailable
        }
    }

    static func start(appKey: String? = nil, transport: Transport? = nil) async throws -> DeviceChallenge {
        let (data, response) = try await send(deviceRequest(appKey: appKey), transport: transport)
        try Task.checkCancellation()
        return try parseChallenge(data, response: response, appKey: appKey)
    }

    static func poll(_ challenge: DeviceChallenge, transport: Transport? = nil) async throws -> PollResult {
        try Task.checkCancellation()
        let now = Date()
        guard now < challenge.expiresAt else { await challenge.gate.cancel(); return .expired }
        guard await challenge.gate.enter(now: now, expires: challenge.expiresAt) else { return .pending }
        do {
            let (data, response) = try await send(tokenRequest(challenge), transport: transport)
            try Task.checkCancellation()
            guard Date() < challenge.expiresAt else {
                await challenge.gate.finish(.expired, now: Date())
                return .expired
            }
            let result = try parseToken(data, response: response)
            guard await challenge.gate.finish(result, now: Date()) else { throw CancellationError() }
            try Task.checkCancellation()
            return result
        } catch {
            await challenge.gate.finish(nil, now: Date())
            try Task.checkCancellation()
            if error is CancellationError { throw CancellationError() }
            if let failure = error as? Failure { throw failure }
            throw Failure.unavailable
        }
    }
}
