import Foundation

/// Credentials and recorded voice must stay with the explicitly selected
/// provider. In particular, a 307/308 must not replay a request body to a
/// redirect target. Apply the delegate on every task, including test-injected
/// URLSessions, rather than relying on URLSession.shared's redirect behavior.
enum VoiceProviderHTTPS {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 120
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    enum TransportError: Error { case untrustedURL, invalidResponse }

    static func data(for request: URLRequest, allowedHosts: Set<String>, session: URLSession) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        guard trusted(request.url, allowedHosts: allowedHosts) else { throw TransportError.untrustedURL }

        let (data, response) = try await session.data(for: request, delegate: RejectRedirects())
        try Task.checkCancellation()
        guard response is HTTPURLResponse, trusted(response.url, allowedHosts: allowedHosts) else {
            throw TransportError.invalidResponse
        }
        return (data, response)
    }

    private static func trusted(_ url: URL?, allowedHosts: Set<String>) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), allowedHosts.contains(host),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              url.fragment == nil else { return false }
        return true
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
