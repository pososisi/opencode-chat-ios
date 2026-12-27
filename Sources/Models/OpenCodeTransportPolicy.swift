import Foundation

/// All phone-to-OpenCode requests, including pairing and LAN addresses,
/// require authenticated TLS. The upstream may still use HTTP on loopback
/// behind the owner's HTTPS proxy; the phone never sends credentials there.
enum OpenCodeTransportPolicy {
    static func isSecureURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        return true
    }

    static func normalizeBaseURL(_ value: String) -> URL? {
        var trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") { trimmed = "https://" + trimmed }
        guard var components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else { return nil }
        components.scheme = "https"
        components.query = nil
        components.fragment = nil
        if components.path == "/" {
            components.path = ""
        } else if components.path.hasSuffix("/") {
            components.path = String(components.path.dropLast())
        }
        guard let url = components.url, isSecureURL(url) else { return nil }
        return url
    }

    static func explicitlyInsecure(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasPrefix("http://")
    }

    /// Defense in depth: a constructed API path must still point to the same
    /// HTTPS origin as the selected server. Redirects are blocked separately.
    static func sameSecureOrigin(_ candidate: URL, _ base: URL) -> Bool {
        isSecureURL(candidate) && isSecureURL(base) &&
            candidate.host?.lowercased() == base.host?.lowercased() &&
            (candidate.port ?? 443) == (base.port ?? 443)
    }
}
