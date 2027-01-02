import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Official NanoGPT browser key handoff. The user returns the complete
/// callback URL from the browser; this app never fetches that HTTP URL.
/// Only the official HTTPS token endpoint receives the one-time code/verifier.
enum NanoGPTOAuth {
    static let baseURL = "https://nano-gpt.com/api/v1"
    static let exchangeURL = URL(string: baseURL + "/auth/keys")!
    static let providerName = "NanoGPT OAuth"
    private static let scope = Set(["api.use", "models.read"])
    enum Failure: Error { case malformed, expired, rejected, unavailable, consumed }

    final class Attempt: @unchecked Sendable {
        private let verifier: String
        private let state: String
        let authorizationURL: URL
        let callbackURL: URL
        let expiresAt: Date
        private let lock = NSLock()
        private var consumed = false

        #if canImport(CryptoKit)
        static func fresh(now: Date = Date()) throws -> Attempt {
            var generator = SystemRandomNumberGenerator()
            func random() -> String {
                NanoGPTOAuth.base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
            }
            let verifier = random()
            let challenge = NanoGPTOAuth.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
            let state = random()
            let port = Int.random(in: 49152...65535, using: &generator)
            return try Attempt(verifier: verifier, challenge: challenge, state: state, port: port, now: now)
        }
        #endif

        init(verifier: String, challenge: String, state: String, port: Int, now: Date) throws {
            guard (43...128).contains(verifier.utf8.count), NanoGPTOAuth.unreserved(verifier),
                  challenge.utf8.count == 43, NanoGPTOAuth.unreserved(challenge),
                  state.utf8.count == 43, NanoGPTOAuth.unreserved(state),
                  (1024...65535).contains(port) else { throw Failure.malformed }
            let callbackURL = URL(string: "http://127.0.0.1:\(port)/callback")!
            var components = URLComponents(string: "https://nano-gpt.com/auth")!
            components.queryItems = [
                URLQueryItem(name: "callback_url", value: callbackURL.absoluteString),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "scope", value: "api.use models.read"),
                URLQueryItem(name: "state", value: state)
            ]
            guard let url = components.url else { throw Failure.malformed }
            self.verifier = verifier
            self.state = state
            self.callbackURL = callbackURL
            authorizationURL = url
            // Local safety window; provider may independently expire earlier.
            expiresAt = now.addingTimeInterval(600)
        }

        func request(callback: String, now: Date = Date()) throws -> URLRequest {
            guard now < expiresAt else { throw Failure.expired }
            let trimmed = callback.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.utf8.count <= 8192,
                  trimmed.hasPrefix(callbackURL.absoluteString + "?"),
                  trimmed.utf8.allSatisfy({ (33...126).contains($0) }),
                  let url = URLComponents(string: trimmed),
                  url.scheme == "http", url.host == "127.0.0.1", url.port == callbackURL.port,
                  url.percentEncodedPath == "/callback", url.user == nil, url.password == nil,
                  url.fragment == nil,
                  let items = url.queryItems, items.count == 2,
                  items.filter({ $0.name == "state" }).count == 1,
                  items.filter({ $0.name == "code" }).count == 1,
                  let returnedState = items.first(where: { $0.name == "state" })?.value,
                  returnedState == state,
                  let code = items.first(where: { $0.name == "code" })?.value,
                  (8...2048).contains(code.utf8.count),
                  NanoGPTOAuth.unreserved(code),
                  !code.hasPrefix("sk-nano-") else { throw Failure.malformed }
            var request = URLRequest(url: NanoGPTOAuth.exchangeURL)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "grant_type": "authorization_code", "code": code, "code_verifier": verifier
            ])
            return request
        }

        /// Never retry a code whose exchange may already have reached NanoGPT.
        fileprivate func claim() throws {
            lock.lock()
            defer { lock.unlock() }
            guard !consumed else { throw Failure.consumed }
            consumed = true
        }
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func unreserved(_ value: String) -> Bool {
        value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95, 126].contains($0) }
    }

    static func validKey(_ key: String) -> Bool {
        key.hasPrefix("sk-nano-") && (20...4096).contains(key.utf8.count) && unreserved(key)
    }

    static func responseKey(_ data: Data, response: URLResponse) throws -> String {
        guard let http = response as? HTTPURLResponse, http.url == exchangeURL,
              data.count <= 65536 else { throw Failure.malformed }
        guard http.statusCode == 200 else { throw Failure.rejected }
        struct Wire: Decodable {
            let key: String
            let access_token: String
            let token_type: String
            let scope: String
        }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data),
              validKey(wire.key), wire.access_token == wire.key,
              wire.token_type.lowercased() == "bearer",
              Set(wire.scope.split(separator: " ").map(String.init)) == scope else { throw Failure.malformed }
        return wire.key
    }

    private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func exchange(_ attempt: Attempt, callback: String,
                         transport: ((URLRequest) async throws -> (Data, URLResponse))? = nil) async throws -> String {
        let request = try attempt.request(callback: callback)
        try Task.checkCancellation()
        try attempt.claim()
        let data: Data
        let response: URLResponse
        if let transport {
            (data, response) = try await transport(request)
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 25
            let session = URLSession(configuration: configuration, delegate: RejectRedirect(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            do {
                #if canImport(FoundationNetworking)
                (data, response) = try await session.data(for: request)
                #else
                let (bytes, received) = try await session.bytes(for: request)
                guard received.expectedContentLength <= 65536 else { throw Failure.malformed }
                var body = Data()
                for try await byte in bytes {
                    guard body.count < 65536 else { throw Failure.malformed }
                    body.append(byte)
                }
                (data, response) = (body, received)
                #endif
            } catch {
                try Task.checkCancellation()
                throw Failure.unavailable
            }
        }
        try Task.checkCancellation()
        guard Date() < attempt.expiresAt else { throw Failure.expired }
        return try responseKey(data, response: response)
    }
}
