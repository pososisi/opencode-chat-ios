import Foundation

/// Free-tier entries from OmniRoute 3.8.56’s audited catalog, intersected
/// with the shipped API-key registry. Provider eligibility can change.
struct OmniRouteUpstream: Identifiable {
    let id: String
    let name: String
    let website: String
    let creditOnly: Bool
    static let catalog: [Self] = [
        .init(id: "groq", name: "Groq", website: "https://groq.com", creditOnly: false),
        .init(id: "dreamprompting", name: "DreamPrompting", website: "https://dreamprompting.com", creditOnly: false),
        .init(id: "xkiro", name: "xKiro", website: "https://xkiro.com", creditOnly: false),
        .init(id: "plugsky", name: "Plugsky", website: "https://plugsky.com", creditOnly: false),
        .init(id: "zylo-api", name: "Zylo API", website: "https://zyloai.net", creditOnly: false),
        .init(id: "requesty", name: "Requesty", website: "https://requesty.ai", creditOnly: false),
        .init(id: "routeway", name: "Routeway", website: "https://routeway.ai", creditOnly: false),
        .init(id: "jamaibase", name: "JamAI Base", website: "https://www.jamaibase.com", creditOnly: false),
        .init(id: "meldport", name: "Meldport", website: "https://meldport.com", creditOnly: false),
        .init(id: "dgrid", name: "DGrid", website: "https://dgrid.ai", creditOnly: false),
        .init(id: "naga-ac", name: "Naga.ac", website: "https://naga.ac", creditOnly: false),
        .init(id: "bee-heossi", name: "Bee by HEOSSI", website: "https://bee.heossi.com", creditOnly: false),
        .init(id: "lucidity", name: "Lucidity Composite", website: "https://composite.lucidity.sh", creditOnly: false),
        .init(id: "synap", name: "Synap402", website: "https://synap402.com", creditOnly: false),
        .init(id: "bazaarlink", name: "BazaarLink", website: "https://bazaarlink.ai", creditOnly: false),
        .init(id: "inferbase", name: "Inferbase", website: "https://inferbase.ai", creditOnly: false),
        .init(id: "kenari", name: "Kenari", website: "https://kenari.id", creditOnly: false),
        .init(id: "kiosapi", name: "Kiosapi", website: "https://kiosapi.id", creditOnly: false),
        .init(id: "meganova-ai", name: "MegaNova AI", website: "https://meganova.ai", creditOnly: false),
        .init(id: "openrouter", name: "OpenRouter", website: "https://openrouter.ai", creditOnly: false),
        .init(id: "septor", name: "Septor Labs", website: "https://septorlabs.com", creditOnly: false),
        .init(id: "cohere", name: "Cohere", website: "https://cohere.com", creditOnly: false),
        .init(id: "free-ai", name: "Free.ai", website: "https://free.ai", creditOnly: false),
        .init(id: "sambanova", name: "SambaNova", website: "https://sambanova.ai", creditOnly: false),
        .init(id: "morph", name: "Morph", website: "https://morphllm.com", creditOnly: false),
        .init(id: "rewind", name: "Rewind.ai", website: "https://rewind.ai", creditOnly: false),
        .init(id: "miapi", name: "MIAPI", website: "https://miapi.uk", creditOnly: false),
        .init(id: "aihubmix", name: "AIHubMix", website: "https://aihubmix.com", creditOnly: false),
        .init(id: "anyapi", name: "AnyAPI AI", website: "https://anyapi.ai", creditOnly: false),
        .init(id: "empiriolabs", name: "EmpirioLabs AI", website: "https://empiriolabs.ai", creditOnly: false),
        .init(id: "gemini", name: "Gemini (Google AI Studio)", website: "https://aistudio.google.com", creditOnly: false),
        .init(id: "infron", name: "Infron", website: "https://infron.ai", creditOnly: false),
        .init(id: "kilo-gateway", name: "Kilo Gateway", website: "https://kilo.ai", creditOnly: false),
        .init(id: "llm-kiwi", name: "LLM.Kiwi", website: "https://llm.kiwi", creditOnly: false),
        .init(id: "merkium", name: "Merkium", website: "https://www.merkium.nl", creditOnly: false),
        .init(id: "mixlayer", name: "Mixlayer", website: "https://www.mixlayer.com", creditOnly: false),
        .init(id: "opper", name: "Opper", website: "https://opper.ai", creditOnly: false),
        .init(id: "sealion", name: "SEA-LION", website: "https://sea-lion.ai", creditOnly: false),
        .init(id: "tokenharbor", name: "Token Harbor", website: "https://tokenharbor.ai", creditOnly: false),
        .init(id: "typhoon", name: "Typhoon", website: "https://docs.opentyphoon.ai", creditOnly: false),
        .init(id: "zai", name: "Z.AI", website: "https://z.ai/model-api", creditOnly: false),
        .init(id: "zro", name: "Zro by MoonMath", website: "https://zro.moonmath.ai", creditOnly: false),
        .init(id: "bytez", name: "Bytez", website: "https://bytez.com", creditOnly: false),
        .init(id: "dahl", name: "Dahl", website: "https://inference.dahl.global", creditOnly: true),
        .init(id: "regolo", name: "Regolo AI", website: "https://regolo.ai", creditOnly: true),
        .init(id: "crazyrouter", name: "Crazyrouter", website: "https://crazyrouter.com", creditOnly: true),
    ]
    // OAuth handoffs issue regular API keys for these exact IDs; no separate
    // native OAuth provider may enter the FREE provider allowlist implicitly.
    var oauthKeyHandoff: Bool { ["openrouter", "bazaarlink"].contains(id) && !creditOnly }
    static func contains(_ id: String) -> Bool { catalog.contains { $0.id == id } }
}

struct OmniRouteConnection: Codable, Identifiable {
    let id: String
    let provider: String
    let name: String
    let active: Bool
    let status: String?

    func matchesAddedAccount(provider expectedProvider: String, requestID: String) -> Bool {
        OmniRouteUpstream.contains(expectedProvider) && provider == expectedProvider &&
        name == "Opened Chat " + String(requestID.prefix(8)) && !id.isEmpty
    }
}

struct OmniRouteSavedAccount: Codable, Identifiable {
    let id: String
    let provider: String
    let name: String
    let key: String
}
