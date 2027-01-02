import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The intersection of documented browser API-key handoffs and the existing
/// OmniRoute FREE allowlist. No dynamic registration or paid provider import.
enum OmniRouteOAuthAttempt {
    case openRouter(OpenRouterOAuth.Attempt)
    case bazaarLink(BazaarLinkOAuth.Attempt)

    var providerID: String {
        switch self { case .openRouter: return "openrouter"; case .bazaarLink: return "bazaarlink" }
    }
    var authorizationURL: URL {
        switch self {
        case .openRouter(let value): return value.authorizationURL
        case .bazaarLink(let value): return value.authorizationURL
        }
    }
    var expiresAt: Date {
        switch self {
        case .openRouter(let value): return value.expiresAt
        case .bazaarLink(let value): return value.expiresAt
        }
    }

    #if canImport(CryptoKit)
    static func fresh(provider: OmniRouteUpstream) throws -> Self {
        guard provider.oauthKeyHandoff else { throw CancellationError() }
        switch provider.id {
        case "openrouter": return .openRouter(try .fresh())
        case "bazaarlink": return .bazaarLink(try .fresh())
        default: throw CancellationError()
        }
    }
    #endif

    static func validKey(_ key: String, provider: OmniRouteUpstream) -> Bool {
        guard provider.oauthKeyHandoff else { return false }
        switch provider.id {
        case "openrouter": return OpenRouterOAuth.validKey(key)
        case "bazaarlink": return BazaarLinkOAuth.validKey(key)
        default: return false
        }
    }

    static func revokeWebsite(provider: OmniRouteUpstream) -> URL? {
        guard provider.oauthKeyHandoff else { return nil }
        switch provider.id {
        case "openrouter": return URL(string: "https://openrouter.ai/settings/keys")
        case "bazaarlink": return BazaarLinkOAuth.revokeWebsite
        default: return nil
        }
    }

    func exchange(code: String, provider: OmniRouteUpstream,
                  transport: ((URLRequest) async throws -> (Data, URLResponse))? = nil) async throws -> String {
        guard provider.oauthKeyHandoff, provider.id == providerID, !Task.isCancelled else { throw CancellationError() }
        switch self {
        case .openRouter(let value): return try await OpenRouterOAuth.exchange(value, code: code, transport: transport)
        case .bazaarLink(let value): return try await BazaarLinkOAuth.exchange(value, code: code, transport: transport)
        }
    }
}
