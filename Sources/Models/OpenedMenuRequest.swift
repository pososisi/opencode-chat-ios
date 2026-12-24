import Foundation

/// A narrowly scoped UI proposal, never an executable command.
struct OpenedMenuRequest: Hashable {
    let action: String
    let service: String?
    let repo: String?
    var plugin: String? = nil

    static func validPluginSlug(_ value: String) -> Bool {
        guard let match = value.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$", options: .regularExpression) else { return false }
        return match == (value.startIndex..<value.endIndex)
    }

    /// Return only a unique exact match. No fuzzy matching or private IDs.
    static func exactPluginMatchIndex(_ slug: String, candidates: [(name: String, title: String?)]) -> Int? {
        guard validPluginSlug(slug) else { return nil }
        let matches = candidates.indices.filter { candidates[$0].name == slug || candidates[$0].title == slug }
        return matches.count == 1 ? matches.first : nil
    }

    static let services = [
        "github", "codemagic", "xtool", "context-mode", "exa", "brave", "tavily", "perplexity",
        "firecrawl", "steel", "openai", "cloudflare", "stability", "recraft", "gemini",
        "openrouter-images", "juice", "open-ui", "openai-voice", "groq", "speechmatics", "deepgram"
    ]
    // Public capabilities only; mirrored by Gateway/agent-instructions.mjs. No account state.
    static let descriptions: [String: String] = [
        "github": "Browse repositories and GitHub Actions, associate an accessible repository with the current project, run configured CI and retrieve artifacts.",
        "codemagic": "Cloud CI for mobile applications; connect a project, launch configured workflows and retrieve build artifacts such as IPA.",
        "context-mode": "Optional local Context Mode plugin for reducing large tool outputs. Install through the owner-confirmed settings on supported engines; restart and check actual availability.",
        "xtool": "Install or verify Swift, xtool and an owner-supplied Apple SDK on the server; compile unsigned iOS apps with owner confirmation.",
        "exa": "Semantic web search and page text; good for finding conceptually related technical documentation and research.",
        "brave": "Independent web index; general web discovery, documentation links and current public information.",
        "tavily": "Agent-oriented web research with relevant page excerpts; useful for concise source-based answers.",
        "perplexity": "Ranked web search returning text and source URLs; useful for evidence-backed research.",
        "firecrawl": "Structured web search results and page content; useful for extracting public documentation into structured data.",
        "steel": "Real cloud browser for interactive sites, clicking, typing, scrolling and a live view of the agent working.",
        "openai": "Generate image assets in the project with OpenAI image API; not a text-model setting.",
        "cloudflare": "Generate image assets through Workers AI; useful for server-side image generation.",
        "stability": "Generate PNG raster images and illustrations with Stable Image Core.",
        "recraft": "Generate visual assets and project illustrations with Recraft.",
        "gemini": "Generate raster images using Google Gemini image generation.",
        "openrouter-images": "Generate image assets through OpenRouter's supported image model.",
        "open-ui": "Free public Open UI design references and recorded interactions; no account or API key. Search and inspect guides only when enabled.",
        "juice": "Generate UI and web-page designs as HTML; useful for layout, prototypes and visual design.",
        "openai-voice": "Speech input and spoken replies in the app; separate from image and chat model settings.",
        "groq": "Whisper speech recognition for voice input; useful for dictation and transcription.",
        "speechmatics": "Speech recognition and transcription in supported languages.",
        "deepgram": "Speech recognition and spoken output for voice conversations.",
    ]

    static var describedServices: String {
        services.map { "\($0): \(descriptions[$0] ?? "")" }.joined(separator: "\n")
    }

    static let settings = ["models", "integrations", "mcp", "plugins", "voice", "search", "images", "design", "development"]

    static func repoSlug(_ value: String) -> String? {
        let slug: String
        if value.hasPrefix("https://github.com/") {
            slug = String(value.dropFirst("https://github.com/".count))
        } else { slug = value }
        let components = slug.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2,
              components[0].range(of: "^[A-Za-z0-9][A-Za-z0-9-]{0,38}$", options: .regularExpression) != nil,
              components[1].range(of: "^[A-Za-z0-9_.-]{1,100}$", options: .regularExpression) != nil,
              ![".", ".."].contains(String(components[1])) else { return nil }
        return slug
    }

    static func parse(line: String) -> Self? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let prefix = "[[opened-menu: "
        guard trimmed.hasPrefix(prefix), trimmed.hasSuffix("]]"), trimmed.utf8.count <= 1024,
              let payload = String(trimmed.dropFirst(prefix.count).dropLast(2)).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: payload)) as? [String: String],
              let action = object["action"] else { return nil }
        switch action {
        case "list", "codemagic-bind":
            guard Set(object.keys) == ["action"] else { return nil }
            return Self(action: action, service: nil, repo: nil)
        case "github-bind":
            guard Set(object.keys) == ["action", "repo"],
                  let value = object["repo"], let repo = repoSlug(value) else { return nil }
            return Self(action: action, service: nil, repo: repo)
        case "connect", "settings":
            guard let service = object["service"] else { return nil }
            if let plugin = object["plugin"] {
                guard Set(object.keys) == ["action", "service", "plugin"],
                      service == "plugins", validPluginSlug(plugin) else { return nil }
                return Self(action: action, service: service, repo: nil, plugin: plugin)
            }
            guard Set(object.keys) == ["action", "service"],
                  services.contains(service) || service == "plugins" || (action == "settings" && settings.contains(service)) else { return nil }
            return Self(action: action, service: service, repo: nil)
        default: return nil
        }
    }

    /// Examples inside Markdown fences, quotations or other prose remain inert.
    static func extract(_ text: String) -> (text: String, requests: [Self]) {
        var fence: (marker: Character, length: Int)?
        var retained: [String] = []
        var requests: [Self] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = trimmed.first, marker == "`" || marker == "~",
               trimmed.prefix(while: { $0 == marker }).count >= 3 {
                let length = trimmed.prefix(while: { $0 == marker }).count
                if let active = fence {
                    if active.marker == marker && length >= active.length
                        && trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces).isEmpty {
                        fence = nil
                    }
                } else {
                    fence = (marker, length)
                }
                retained.append(line)
            } else if fence == nil, !line.hasPrefix("    "), !line.hasPrefix("\t"),
                      let request = parse(line: line) {
                if !requests.contains(request) { requests.append(request) }
            } else { retained.append(line) }
        }
        return (retained.joined(separator: "\n"), requests)
    }

    static func catalog(engine: String) -> String {
        let menuServices = settings.filter { ["codex", "opencode"].contains(engine) || $0 != "plugins" }
        let pluginNote: String
        switch engine {
        case "codex": pluginNote = "plugins: Installed GPT plugins and official web directory. Connect/settings can include a known public plugin slug for an exact live match."
        case "opencode": pluginNote = "plugins: Existing OpenCode MCP tools only. Connect/settings can include a known public tool slug for an exact live match."
        default: pluginNote = ""
        }
        return """
        Opened Chat menu proposals (standalone assistant response, owner must confirm):
        [[opened-menu: {"action":"list"}]]
        [[opened-menu: {"action":"connect","service":"github"}]]
        [[opened-menu: {"action":"settings","service":"models"}]]
        [[opened-menu: {"action":"github-bind","repo":"owner/repo"}]]
        [[opened-menu: {"action":"codemagic-bind"}]]
        Connect/settings services (capabilities, not connection status):
        \(describedServices)
        Settings-only menus: \(menuServices.joined(separator: ", ")).
        \(pluginNote)
        No keys are exposed. Proposals do not run commands, clone repositories, change remotes or start builds.
        """
    }
}
