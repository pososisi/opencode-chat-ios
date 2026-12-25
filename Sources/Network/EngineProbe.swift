import Foundation

enum EngineProbe {
    static func baseURL(_ credentials: EngineCredentials, kind: EngineKind) -> URL? {
        if kind.usesOpenCode { return OpenCodeClient.normalizeBaseURL(credentials.address) }
        guard let address = credentials.address.split(separator: "#", maxSplits: 1).first,
              let url = URL(string: String(address)), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil, url.query == nil else { return nil }
        return url
    }

    static func canCheckWithoutKnownProxy(_ credentials: EngineCredentials, kind: EngineKind) -> Bool {
        guard let host = baseURL(credentials, kind: kind)?.host?.lowercased() else { return false }
        return EngineProbePolicy.isDirectAddress(host)
    }

    static func check(_ credentials: EngineCredentials, kind: EngineKind, manual: Bool, profileID: UUID? = nil) async throws -> Int {
        guard let base = baseURL(credentials, kind: kind) else { throw URLError(.badURL) }
        let pin: String?
        if kind.usesOpenCode {
            pin = nil
        } else {
            let parts = credentials.address.components(separatedBy: "#")
            let fields = parts.count == 2 ? parts[1].components(separatedBy: ".") : []
            pin = fields.count == 3 && fields[1] != "system" ? fields[1] : nil
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 8
        let transport = URLSession(configuration: configuration, delegate: NoRedirect(pin: pin), delegateQueue: nil)
        defer { transport.invalidateAndCancel() }
        let start = Date()
        if kind.usesOpenCode {
            let client = OpenCodeClient(baseURL: base, password: credentials.secret, transport: transport, diagnosticsProfileID: profileID)
            _ = try await client.fetchInfo(timeout: 6)
        } else {
            func probe(_ path: String) async throws -> Int {
                var request = URLRequest(url: base.appendingPathComponent(path))
                request.timeoutInterval = 6
                request.cachePolicy = .reloadIgnoringLocalCacheData
                let diagnostic = DiagnosticsRequest(engine: DiagnosticsEngine(rawValue: kind.rawValue) ?? .codex, operation: path, profileID: profileID)
                var outcome = DiagnosticsOutcome.failure
                var httpStatus: Int?
                defer { diagnostic.finish(Task.isCancelled ? .cancelled : outcome, httpStatus: httpStatus) }
                let (data, response) = try await transport.data(for: request)
                guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                httpStatus = response.statusCode
                if response.statusCode == 200,
                   let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   payload["ok"] as? Bool == true { outcome = .success; return 200 }
                return response.statusCode == 200 ? -1 : response.statusCode
            }
            if manual {
                guard try await probe("health") == 200 else { throw URLError(.badServerResponse) }
            } else {
                let status = try await probe("presence")
                if [403, 404, 405].contains(status) { throw ProbeUnavailable.legacyGateway }
                guard status == 200 else { throw URLError(.badServerResponse) }
            }
        }
        try Task.checkCancellation()
        return max(0, Int(Date().timeIntervalSince(start) * 1000))
    }

    enum ProbeUnavailable: Error { case legacyGateway }
}
