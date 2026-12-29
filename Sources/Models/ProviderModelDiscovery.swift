import Foundation

enum ProviderModelProtocol: String, Equatable {
    case openAI, anthropic
}

enum ProviderModelDiscoveryError: Error {
    case invalidAddress
    case invalidResponse
    case http(Int)
    case tooLarge
}

enum ProviderModelDiscovery {
    static func endpoint(_ baseURL: String, mode: ProviderModelProtocol) -> URL? {
        let input = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: input),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              let base = components.url else { return nil }
        let path = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if mode == .anthropic && path.isEmpty {
            return base.appendingPathComponent("v1").appendingPathComponent("models")
        }
        return base.appendingPathComponent("models")
    }

    static func isCodexModel(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) ||
                [46, 95, 58, 47, 45].contains($0)
        }
    }

    static func isCodexAddress(_ address: String) -> Bool {
        guard endpoint(address, mode: .openAI) != nil,
              let components = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = components.host?.lowercased(),
              components.port == nil || components.port == 443,
              !host.hasSuffix(".local"),
              host.range(of: #"^[a-z0-9.-]+\.[a-z]{2,}$"#, options: .regularExpression) != nil else { return false }
        let path = components.percentEncodedPath
        return path.isEmpty || path.range(of: #"^/[A-Za-z0-9._/-]*$"#, options: .regularExpression) != nil
    }

    static func ids(in text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
            .map(String.init).filter { seen.insert($0).inserted }
    }

    static func append(_ model: String, to text: String, limit: Int?) -> String {
        var values = ids(in: text)
        guard !values.contains(model) else { return text }
        if limit == 1 { values = [model] }
        else {
            guard limit.map({ values.count < $0 }) ?? true else { return text }
            values.append(model)
        }
        return values.joined(separator: ", ") + ","
    }

    static func parse(_ data: Data, excludingSecret secret: String = "") throws -> [String] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["data"] as? [[String: Any]] else {
            throw ProviderModelDiscoveryError.invalidResponse
        }
        var seen = Set<String>()
        return rows.compactMap { $0["id"] as? String }.filter {
            !$0.isEmpty && $0.count <= 160 &&
                !$0.contains(where: { $0.isWhitespace || $0 == "," || $0 == ";" }) &&
                !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || $0.properties.generalCategory == .format }) &&
                (secret.isEmpty || !$0.contains(secret)) &&
                seen.insert($0).inserted
        }
    }
}
