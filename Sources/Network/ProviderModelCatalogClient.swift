import Foundation

enum ProviderModelCatalogClient {
    static func fetch(baseURL: String, key: String, mode: ProviderModelProtocol) async throws -> [String] {
        guard let url = ProviderModelDiscovery.endpoint(baseURL, mode: mode) else {
            throw ProviderModelDiscoveryError.invalidAddress
        }
        guard key.count <= 4096, !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw ProviderModelDiscoveryError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if mode == .anthropic {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        } else if !key.isEmpty {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let transport = URLSession(configuration: configuration, delegate: NoRedirect(pin: nil), delegateQueue: nil)
        defer { transport.invalidateAndCancel() }
        let (bytes, response) = try await transport.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProviderModelDiscoveryError.invalidResponse }
        guard http.statusCode == 200 else { throw ProviderModelDiscoveryError.http(http.statusCode) }
        let limit = 2 * 1024 * 1024
        guard http.expectedContentLength <= Int64(limit) else { throw ProviderModelDiscoveryError.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw ProviderModelDiscoveryError.tooLarge }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try ProviderModelDiscovery.parse(data, excludingSecret: key)
    }
}
