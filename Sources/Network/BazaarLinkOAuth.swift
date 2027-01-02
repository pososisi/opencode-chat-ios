import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// BazaarLink's documented headless PKCE flow. No hosted callback, cookie
/// extraction, provider account token import, or callback URL registration.
/// The browser displays a one-use authorization code; only this attempt
/// holds the random verifier required to exchange it.
enum BazaarLinkOAuth {
    static let baseURL = "https://api.bazaarlink.ai/v1"
    // Authorization and key exchange use the main site, not the API subdomain.
    static let exchangeURL = URL(string: "https://bazaarlink.ai/api/v1/auth/keys")!
    static let revokeWebsite = URL(string: "https://bazaarlink.ai/keys")!
    static let providerName = "BazaarLink OAuth"
    enum Failure: Error { case malformed, expired, rejected, unavailable }

    fileprivate actor ExchangeGate {
        private var used = false
        func claim() -> Bool {
            guard !used else { return false }
            used = true
            return true
        }
    }

    struct Attempt: Sendable {
        fileprivate let gate = ExchangeGate()
        fileprivate let verifier: String
        let authorizationURL: URL
        let expiresAt: Date

        #if canImport(CryptoKit)
        static func fresh(now: Date = Date()) throws -> Self {
            var generator = SystemRandomNumberGenerator()
            let random = Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            let verifier = BazaarLinkOAuth.base64URL(random)
            let challenge = BazaarLinkOAuth.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
            return try Self(verifier: verifier, challenge: challenge, now: now)
        }
        #endif

        // Also tests the exact request contract with the RFC 7636 test vector.
        init(verifier: String, challenge: String, now: Date) throws {
            guard (43...128).contains(verifier.utf8.count), BazaarLinkOAuth.unreserved(verifier),
                  challenge.utf8.count == 43, BazaarLinkOAuth.unreserved(challenge) else { throw Failure.malformed }
            var components = URLComponents(string: "https://bazaarlink.ai/auth")!
            components.queryItems = [
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "key_label", value: "Opened Chat")
            ]
            guard let url = components.url else { throw Failure.malformed }
            self.verifier = verifier
            authorizationURL = url
            expiresAt = now.addingTimeInterval(300)
        }

        func request(code: String, now: Date = Date()) throws -> URLRequest {
            guard now < expiresAt else { throw Failure.expired }
            let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (8...2048).contains(trimmed.utf8.count), trimmed.utf8.allSatisfy({ (33...126).contains($0) }),
                  !trimmed.contains("://"), !trimmed.hasPrefix("sk-"), !trimmed.hasPrefix("sk_") else { throw Failure.malformed }
            var request = URLRequest(url: BazaarLinkOAuth.exchangeURL)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "code": trimmed, "code_verifier": verifier, "code_challenge_method": "S256"
            ])
            return request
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
        key.hasPrefix("sk-bl-") && (20...4096).contains(key.utf8.count) && unreserved(key)
    }

    static func responseKey(_ data: Data, response: URLResponse) throws -> String {
        guard let http = response as? HTTPURLResponse, http.url == exchangeURL,
              data.count <= 65536 else { throw Failure.malformed }
        guard http.statusCode == 200 else { throw Failure.rejected }
        struct Wire: Decodable { let key: String }
        guard let key = (try? JSONDecoder().decode(Wire.self, from: data))?.key, validKey(key) else { throw Failure.malformed }
        return key
    }

    private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func exchange(_ attempt: Attempt, code: String,
                         transport: ((URLRequest) async throws -> (Data, URLResponse))? = nil) async throws -> String {
        let request = try attempt.request(code: code)
        try Task.checkCancellation()
        // Any exchange may burn the one-use code. Never retry against the
        // same verifier automatically, nor run two exchanges concurrently.
        guard await attempt.gate.claim() else { throw Failure.rejected }
        try Task.checkCancellation()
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
                guard received.expectedContentLength <= 65_536 else { throw Failure.malformed }
                var body = Data()
                for try await byte in bytes {
                    guard body.count < 65_536 else { throw Failure.malformed }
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
