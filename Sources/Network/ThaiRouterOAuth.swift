import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Official ThaiRouter public OAuth 2.1 client. The browser redirects to a
/// fixed loopback URI; the owner pastes that URL back into the app. No service
/// listens there, and the callback is never fetched or opened by the app.
enum ThaiRouterOAuth {
    static let baseURL = "https://api.thairouter.ai/v1"
    static let providerName = "ThaiRouter OAuth"
    static let registrationURL = URL(string: "https://api.thairouter.ai/oauth/register")!
    static let tokenURL = URL(string: "https://api.thairouter.ai/oauth/token")!
    static let redirectURI = "http://127.0.0.1:48173/opened-chat/thairouter/oauth"
    private static let clientIDKey = "opened.oauth.thairouter.registration.v1"

    enum Failure: Error { case malformed, expired, denied, rejected, unavailable, alreadyUsed }
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    private actor ExchangeGate {
        private var consumed = false
        func consume() throws {
            guard !consumed else { throw Failure.alreadyUsed }
            consumed = true
        }
    }

    struct Attempt {
        private let gate = ExchangeGate()
        fileprivate func consume() async throws { try await gate.consume() }
        fileprivate let verifier: String
        fileprivate let state: String
        fileprivate let clientID: String
        let authorizationURL: URL
        let expiresAt: Date

        init(clientID: String, verifier: String, challenge: String, state: String, now: Date) throws {
            guard ThaiRouterOAuth.validClientID(clientID), (43...128).contains(verifier.utf8.count),
                  ThaiRouterOAuth.unreserved(verifier), challenge.utf8.count == 43,
                  ThaiRouterOAuth.unreserved(challenge), (32...128).contains(state.utf8.count),
                  ThaiRouterOAuth.unreserved(state) else { throw Failure.malformed }
            var url = URLComponents(string: "https://thairouter.ai/oauth/authorize")!
            url.queryItems = [
                .init(name: "response_type", value: "code"),
                .init(name: "client_id", value: clientID),
                .init(name: "redirect_uri", value: ThaiRouterOAuth.redirectURI),
                .init(name: "scope", value: "chat"),
                .init(name: "state", value: state),
                .init(name: "code_challenge", value: challenge),
                .init(name: "code_challenge_method", value: "S256")
            ]
            guard let authorizationURL = url.url else { throw Failure.malformed }
            self.clientID = clientID
            self.verifier = verifier
            self.state = state
            self.authorizationURL = authorizationURL
            self.expiresAt = now.addingTimeInterval(600)
        }

        #if canImport(CryptoKit)
        static func fresh(clientID: String, now: Date = Date()) throws -> Self {
            var rng = SystemRandomNumberGenerator()
            let verifier = ThaiRouterOAuth.base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &rng) }))
            let state = ThaiRouterOAuth.base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &rng) }))
            let challenge = ThaiRouterOAuth.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
            return try .init(clientID: clientID, verifier: verifier, challenge: challenge, state: state, now: now)
        }
        #endif

        func request(callback: String, now: Date = Date()) throws -> URLRequest {
            guard now < expiresAt else { throw Failure.expired }
            guard callback.utf8.count <= 8192,
                  !callback.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  let actual = URLComponents(string: callback), let expected = URLComponents(string: ThaiRouterOAuth.redirectURI),
                  actual.scheme == expected.scheme, actual.host == expected.host,
                  actual.port == expected.port, actual.percentEncodedPath == expected.percentEncodedPath,
                  actual.user == nil, actual.password == nil, actual.fragment == nil,
                  let query = actual.queryItems else { throw Failure.malformed }
            let states = query.filter { $0.name == "state" }
            guard states.count == 1, states[0].value == state else { throw Failure.malformed }
            if query.contains(where: { $0.name == "error" }) { throw Failure.denied }
            let codes = query.filter { $0.name == "code" }
            guard codes.count == 1, let code = codes[0].value, (1...4096).contains(code.utf8.count),
                  code.utf8.allSatisfy({ (33...126).contains($0) }), !code.hasPrefix("sk-tr-") else { throw Failure.malformed }
            var request = URLRequest(url: ThaiRouterOAuth.tokenURL)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = ThaiRouterOAuth.formBody([
                ("grant_type", "authorization_code"), ("client_id", clientID), ("redirect_uri", ThaiRouterOAuth.redirectURI),
                ("code", code), ("code_verifier", verifier)
            ])
            return request
        }
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    static func unreserved(_ value: String) -> Bool {
        value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95, 126].contains($0) }
    }
    static func validKey(_ key: String) -> Bool {
        key.hasPrefix("sk-tr-") && (20...4096).contains(key.utf8.count) && unreserved(key)
    }
    static func validClientID(_ id: String) -> Bool {
        id.hasPrefix("mcp_") && (8...256).contains(id.utf8.count) && unreserved(id)
    }
    static func formBody(_ fields: [(String, String)]) -> Data {
        func encode(_ s: String) -> String {
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        return Data(fields.map { encode($0.0) + "=" + encode($0.1) }.joined(separator: "&").utf8)
    }

    static func registrationRequest() throws -> URLRequest {
        var request = URLRequest(url: registrationURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "client_name": "Opened Chat", "redirect_uris": [redirectURI]
        ])
        return request
    }

    private static func verifyResponse(_ data: Data, _ response: URLResponse, endpoint: URL, statuses: Set<Int>) throws {
        guard let http = response as? HTTPURLResponse, http.url == endpoint, data.count <= 65_536 else { throw Failure.malformed }
        guard statuses.contains(http.statusCode) else { throw Failure.rejected }
    }

    static func registeredClientID(_ data: Data, response: URLResponse) throws -> String {
        try verifyResponse(data, response, endpoint: registrationURL, statuses: [200, 201])
        struct Wire: Decodable { let client_id: String; let redirect_uris: [String]?; let token_endpoint_auth_method: String? }
        guard let reply = try? JSONDecoder().decode(Wire.self, from: data),
              validClientID(reply.client_id), reply.redirect_uris.map({ $0 == [redirectURI] }) ?? true,
              reply.token_endpoint_auth_method.map({ $0 == "none" }) ?? true else { throw Failure.malformed }
        return reply.client_id
    }

    struct Credential {
        let key: String
        /// nil means the owner selected no expiration, not an invented TTL.
        let expiresAt: Date?
    }

    static func responseCredential(_ data: Data, response: URLResponse, now: Date = Date()) throws -> Credential {
        try verifyResponse(data, response, endpoint: tokenURL, statuses: [200])
        struct Wire: Decodable {
            let access_token: String
            let token_type: String
            let scope: String
            let expires_in: Int?
            enum CodingKeys: String, CodingKey { case access_token, token_type, scope, expires_in, refresh_token }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                // The documented public flow has no refresh token. Do not
                // accept a changed credential type (including explicit null).
                guard !c.contains(.refresh_token) else { throw Failure.malformed }
                access_token = try c.decode(String.self, forKey: .access_token)
                token_type = try c.decode(String.self, forKey: .token_type)
                scope = try c.decode(String.self, forKey: .scope)
                expires_in = try c.decodeIfPresent(Int.self, forKey: .expires_in)
            }
        }
        guard let result = try? JSONDecoder().decode(Wire.self, from: data),
              validKey(result.access_token), result.token_type.caseInsensitiveCompare("Bearer") == .orderedSame,
              result.scope.split(whereSeparator: \.isWhitespace).map(String.init) == ["chat"],
              result.expires_in.map({ (1...3_153_600_000).contains($0) }) ?? true else { throw Failure.malformed }
        // No refresh token. A bounded optional lifetime reflects ThaiRouter's
        // receipt; the server also enforces expiry and the owner's spend limit.
        let expiry = result.expires_in.map { now.addingTimeInterval(TimeInterval($0)) }
        return Credential(key: result.access_token, expiresAt: expiry)
    }

    static func responseKey(_ data: Data, response: URLResponse) throws -> String {
        try responseCredential(data, response: response).key
    }

    private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func send(_ request: URLRequest, transport: Transport? = nil) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        if let transport {
            let result = try await transport(request)
            try Task.checkCancellation()
            return result
        }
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
            let (body, response) = try await session.data(for: request)
            guard body.count <= 65_536 else { throw Failure.malformed }
            #else
            let (bytes, response) = try await session.bytes(for: request)
            guard response.expectedContentLength <= 65_536 else { throw Failure.malformed }
            var body = Data()
            for try await byte in bytes {
                guard body.count < 65_536 else { throw Failure.malformed }
                body.append(byte)
            }
            #endif
            try Task.checkCancellation()
            return (body, response)
        } catch {
            try Task.checkCancellation()
            throw Failure.unavailable
        }
    }

    static func register(transport: Transport? = nil) async throws -> String {
        let (body, response) = try await send(registrationRequest(), transport: transport)
        try Task.checkCancellation()
        return try registeredClientID(body, response: response)
    }

    // DCR creates only a public client registration. Cache its nonsecret ID
    // on this installation to avoid repeated registrations for different users.
    // Actor prevents additional writes while a registration is in flight.
    private actor Registration {
        private var registering = false
        func clientID() async throws -> String {
            if let saved = UserDefaults.standard.string(forKey: clientIDKey), validClientID(saved) { return saved }
            guard !registering else { throw Failure.unavailable }
            registering = true
            defer { registering = false }
            let clientID = try await register()
            try Task.checkCancellation()
            UserDefaults.standard.set(clientID, forKey: clientIDKey)
            return clientID
        }
    }
    private static let registration = Registration()

    /// Called only by an explicit owner-selected OAuth start action.
    static func start() async throws -> Attempt {
        #if canImport(CryptoKit)
        let clientID = try await registration.clientID()
        try Task.checkCancellation()
        return try Attempt.fresh(clientID: clientID)
        #else
        throw Failure.unavailable
        #endif
    }

    static func exchangeCredential(_ attempt: Attempt, callback: String, transport: Transport? = nil) async throws -> Credential {
        let started = Date()
        let request = try attempt.request(callback: callback, now: started)
        try Task.checkCancellation()
        // All copies of an Attempt share this gate. Once submission starts,
        // even an uncertain transport failure requires a new OAuth attempt.
        try await attempt.consume()
        let (body, response) = try await send(request, transport: transport)
        try Task.checkCancellation()
        guard Date() < attempt.expiresAt else { throw Failure.expired }
        // Use the earlier request time, not the receipt time: a slow network
        // must never lengthen the lifetime advertised by the provider.
        let credential = try responseCredential(body, response: response, now: started)
        if let expiry = credential.expiresAt, expiry <= Date() { throw Failure.expired }
        return credential
    }

    static func exchange(_ attempt: Attempt, callback: String, transport: Transport? = nil) async throws -> String {
        try await exchangeCredential(attempt, callback: callback, transport: transport).key
    }
}
