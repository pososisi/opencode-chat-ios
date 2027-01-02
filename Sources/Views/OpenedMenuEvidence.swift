import Foundation

@MainActor
enum OpenedMenuEvidence {
    typealias State = OpenedMenuReceipt.State
    struct Result {
        let state: State
        var count: Int? = nil
        var enabledCount: Int? = nil
    }

    private static func local(_ configured: Bool, _ enabled: Bool) -> Result {
        Result(state: !configured ? .notConfigured : enabled ? .enabled : .disabled)
    }

    static func localSnapshot(service: String, project: Project?, api: CodexGateway?, store: AppStore) -> Result? {
        func voice(_ configured: Bool, _ agent: SpeechProvider?, _ client: ClientVoiceProvider?) -> Result {
            let agentSelected = agent.map { store.effectiveAgentVoiceProvider == $0 } ?? false
            let clientSelected = client.map { ClientVoiceProvider.current == $0 } ?? false
            return Result(state: !configured ? .notConfigured : (agentSelected || clientSelected) ? .enabled : .configured)
        }
        switch service {
        case "github":
            let github = GitHubStore.shared
            return local(github.isConnected, github.integrationEnabled)
        case "codemagic":
            let codemagic = CodemagicStore.shared
            return local(codemagic.isConnected, codemagic.integrationEnabled)
        case "codemagic-bind":
            let codemagic = CodemagicStore.shared
            guard project != nil else { return Result(state: .unverified) }
            guard codemagic.isProjectConnected(project) else { return Result(state: .notConfigured) }
            return Result(state: codemagic.isAvailable ? .configured : .disabled)
        case "openai-voice": return voice(store.openAIVoiceKeyPresent, .openAI, nil)
        case "groq": return voice(store.groqKeyPresent, .groq, nil)
        case "speechmatics": return voice(store.speechmaticsKeyPresent, .speechmatics, nil)
        case "deepgram": return voice(store.deepgramKeyPresent, .deepgram, nil)
        case "tinyasr": return Result(state: TinyASRVoiceSettings.modelsAvailable ? .enabled : .notConfigured)
        case "apple-voice": return voice(true, .system, nil)
        case "elevenlabs": return voice(store.elevenLabsKeyPresent, .elevenLabs, nil)
        case "supertonic": return voice(SupertonicVoiceClient.isInstalled, .supertonic, nil)
        case "azure-speech": return voice(store.azureSpeechKeyPresent, .azureSpeech, nil)
        case "assemblyai": return Result(state: .unsupported)
        case "voicestudio":
            guard let snapshot = VoiceStudioPreferences.snapshot else { return Result(state: .notConfigured) }
            let enabled = snapshot.ttsReady && snapshot.ttsAuthorized && store.effectiveAgentVoiceProvider == .voiceStudio
            return Result(state: enabled ? .enabled : snapshot.ttsReady ? .configured : .unverified)
        case "cloudflare" where api == nil:
            return local(store.cloudflareConnected, store.cloudflareIntegrationEnabled)
        case "juice" where api == nil:
            return local(store.juiceConnected, store.juiceIntegrationEnabled)
        case "models", "integrations", "mcp", "voice", "search", "images", "design", "development", "builds", "accounts", "agent-skills":
            return Result(state: .reviewed)
        default: return nil
        }
    }

    static func snapshot(service: String, project: Project?, api: CodexGateway?, store: AppStore,
                         xtoolObserved: State?) async -> Result {
        if let local = localSnapshot(service: service, project: project, api: api, store: store) { return local }
        switch service {
        case "open-ui" where api == nil:
            guard let enabled = try? await store.openCodeOpenUIEnabled() else { return Result(state: .unverified) }
            return Result(state: enabled ? .enabled : .disabled)
        case "egm-review": return Result(state: .unverified) // Opening the screen never proves a review ran.
        case "context-mode", "graphify", "obsidian", "context7", "playwright-cli", "chrome-devtools", "cli-hub", "telegram": return Result(state: xtoolObserved ?? .unverified)
        case "xtool":
            if let api {
                guard api.supportsXtool, api.supportsToolSetup else { return Result(state: .unsupported) }
                guard let data = try? await api.call("xtool/setupStatus"),
                      let state = data["state"] as? String else { return Result(state: .unverified) }
                return Result(state: xtoolState(state))
            }
            // The actual read-only check performed by XtoolSettingsView supplies
            // evidence. Never run another remote shell just because it closed.
            return Result(state: xtoolObserved ?? .unverified)
        case "plugins": return await plugins(api: api, store: store)
        default: break
        }
        if let api {
            guard let data = try? await api.call("integration/configuration"),
                  let state = data[service] as? CodexJSON,
                  let configured = state["configured"] as? Bool,
                  let enabled = state["enabled"] as? Bool else { return Result(state: .unverified) }
            return local(configured, enabled)
        }
        let name = service == "exa" ? "openedchat-exa" : service == "openai" ? "opened_images" :
            (["stability", "recraft", "gemini", "openrouter-images"].contains(service) ? "opened_image_" : "opened_search_") + service
        guard let states = try? await store.catalogMCPActivations() else { return Result(state: .unverified) }
        if let state = states[name] {
            if state.configured && !state.enabled { return Result(state: .disabled) }
            if state.connected == true { return Result(state: .verified) }
            return local(state.configured, state.enabled)
        }
        // Config documents can be missing or unreadable; absence is not proof
        // that the user has no key. Check actual runtime separately.
        if let entries = try? await store.openCodeMCPEntries(), entries.contains(where: { $0.name == name && $0.isConnected }) {
            return Result(state: .verified)
        }
        return Result(state: .unverified)
    }

    static func xtoolState(_ state: String) -> State {
        switch state {
        case "ready": return .verified
        case "idle", "missing", "notReady": return .notConfigured
        default: return .unverified
        }
    }

    private static func plugins(api: CodexGateway?, store: AppStore) async -> Result {
        if let api {
            guard api.engineID == "codex", api.supportsPluginCatalog else { return Result(state: .unsupported) }
            guard let response = try? await api.call("plugin/catalog"),
                  let local = response["local"] as? CodexJSON,
                  let remote = response["remote"] as? CodexJSON else { return Result(state: .unverified) }
            // The settings surface already refreshes the catalog. Cached failed
            // or loading data cannot verify absence or current installation.
            guard local["state"] as? String == "ready", remote["state"] as? String == "ready",
                  local["warning"] as? Bool != true, remote["warning"] as? Bool != true else {
                return Result(state: .unverified)
            }
            let entries = (local["entries"] as? [CodexJSON] ?? []) + (remote["entries"] as? [CodexJSON] ?? [])
            let installed = entries.filter { $0["installed"] as? Bool == true }
            let enabled = installed.filter { $0["enabled"] as? Bool == true }
            return Result(state: installed.isEmpty ? .notConfigured : .installed, count: installed.count, enabledCount: enabled.count)
        }
        guard let entries = try? await store.openCodeMCPEntries(),
              let activations = try? await store.catalogMCPActivations() else { return Result(state: .unverified) }
        func isGeneralPlugin(_ name: String) -> Bool {
            let value = name.lowercased()
            return value != "openedchat-exa" && value != "exa" && value != "opened_images" &&
                !value.hasPrefix("opened_image_") && !value.hasPrefix("opened_search_")
        }
        let configured = Set(activations.filter { $0.value.configured && isGeneralPlugin($0.key) }.map(\.key))
        let runtime = entries.filter { isGeneralPlugin($0.name) && !($0.integrationID.map { !isGeneralPlugin($0) } ?? false) }
        let names = configured.union(runtime.map(\.name))
        let enabled = Set(runtime.filter(\.isConnected).map(\.name))
        // Report observed MCP tools, not a claim that every one is functioning.
        return Result(state: names.isEmpty ? .notConfigured : .installed, count: names.count, enabledCount: enabled.count)
    }
}
