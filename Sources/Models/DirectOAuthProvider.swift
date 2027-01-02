import Foundation

/// Only documented direct key issuers are permitted; engine-provided catalog
/// entries cannot set an arbitrary key destination.
enum DirectOAuthProvider: String, Identifiable, CaseIterable {
    case openRouter = "openrouter", nanoGPT = "nanogpt", pollinations, thaiRouter = "thairouter", anyRouter = "anyrouter", bazaarLink = "bazaarlink"
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .nanoGPT: return "NanoGPT"
        case .pollinations: return "Pollinations"
        case .thaiRouter: return "ThaiRouter"
        case .anyRouter: return "AnyRouter.dev"
        case .bazaarLink: return "BazaarLink"
        }
    }
    var providerName: String { displayName + " OAuth" }
    var baseURL: String {
        switch self {
        case .openRouter: return OpenRouterOAuth.baseURL
        case .nanoGPT: return NanoGPTOAuth.baseURL
        case .pollinations: return PollinationsOAuth.baseURL
        case .thaiRouter: return ThaiRouterOAuth.baseURL
        case .anyRouter: return AnyRouterOAuth.baseURL
        case .bazaarLink: return BazaarLinkOAuth.baseURL
        }
    }
    // ThaiRouter documents Chat Completions only. Never treat it as a Responses endpoint.
    var supportsResponses: Bool { self != .thaiRouter }
    func validKey(_ key: String) -> Bool {
        switch self {
        case .openRouter: return OpenRouterOAuth.validKey(key)
        case .nanoGPT: return NanoGPTOAuth.validKey(key)
        case .pollinations: return PollinationsOAuth.validKey(key)
        case .thaiRouter: return ThaiRouterOAuth.validKey(key)
        case .anyRouter: return AnyRouterOAuth.validKey(key)
        case .bazaarLink: return BazaarLinkOAuth.validKey(key)
        }
    }
}

/// Pure policy shared by the menu and the connector tests. A direct key is
/// never placed on the FREE router or a single-provider native Claude/Codex member.
enum DirectOAuthCatalogPolicy {
    static let methodPrefix = "openedchat-direct-"
    static func provider(for method: OAuthProviderMethod) -> DirectOAuthProvider? {
        guard let provider = DirectOAuthProvider(rawValue: method.providerID),
              method.methodID == methodPrefix + provider.id else { return nil }
        return provider
    }
    static func entries(native: [OAuthProviderMethod], engine: String, loaded: Bool, connectionAvailable: Bool,
                        label: String) -> [OAuthProviderMethod] {
        var rows = native.filter { !$0.methodID.hasPrefix(methodPrefix) && !["vercel", "vercel-ai-gateway", "v0"].contains($0.providerID.lowercased()) }
        if loaded && connectionAvailable && ["opencode", "codex", "hermes"].contains(engine) {
            for provider in DirectOAuthProvider.allCases {
                if engine == "codex" && !provider.supportsResponses { continue }
                if provider == .openRouter && rows.contains(where: { ProviderOAuthCatalog.entryID(for: $0.providerID) == provider.id }) { continue }
                rows.append(.init(providerID: provider.id, name: provider.displayName, methodID: methodPrefix + provider.id, label: label))
            }
        }
        return ProviderOAuthCatalog.distinct(rows)
    }
}

/// Any callback or save completion must still belong to exactly the captured
/// screen, server and active task. The same predicate gates user actions.
enum DirectOAuthSheetPolicy {
    static func current(scope: String, activeScope: String) -> Bool {
        !scope.isEmpty && scope == activeScope
    }
    static func accepts(receipt: UUID, generation: UUID, current: Bool, cancelled: Bool) -> Bool {
        receipt == generation && current && !cancelled
    }
    static func usableKey(_ key: String, provider: DirectOAuthProvider, expiresAt: Date?, now: Date = Date()) -> Bool {
        provider.validKey(key) && (expiresAt.map { $0 > now } ?? true)
    }
}
