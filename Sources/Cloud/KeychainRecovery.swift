import Foundation

@MainActor
enum KeychainRecovery {
    private static func captureGateway(_ api: CodexGateway) async throws {
        let response = try await api.call("backup/credentials", ["confirmed": true], allowWakeRetry: false)
        guard let integrations = response["integrations"] as? [String: CodexJSON],
              let providers = response["providers"] as? [CodexJSON],
              let customKeys = response["customKeys"] as? CodexJSON else {
            throw GatewayError("The server credential inventory could not be verified.")
        }
        // Scope every server copy separately so two profiles using different
        // keys cannot overwrite each other or change the shared default.
        for (name, item) in integrations {
            if let key = item["key"] as? String {
                try SharedIntegrationCredentials.saveBackup(key, name: name, scope: api.profileScope, account: item["account"] as? String)
            }
        }
        for item in providers {
            guard let id = item["id"] as? String, let name = item["name"] as? String,
                  let model = item["model"] as? String, let url = item["baseURL"] as? String,
                  let key = item["key"] as? String else { continue }
            guard ProviderKeyVault.save(scope: api.profileScope, record: .init(id: id, name: name, baseURL: url, models: [model], key: key)) else {
                throw GatewayError("Could not save provider key to Keychain.")
            }
        }
        let slot = "opened.agent.keys." + api.profileScope
        var merged: CodexJSON = [:]
        if let previous = KeychainStore.read(slot),
           let existing = try? JSONSerialization.jsonObject(with: Data(previous.utf8)) as? CodexJSON { merged = existing }
        merged.merge(customKeys) { _, current in current }
        let data = try JSONSerialization.data(withJSONObject: merged)
        guard KeychainStore.save(String(decoding: data, as: UTF8.self), for: slot) else {
            throw GatewayError("Could not save agent keys to Keychain.")
        }
    }

    /// Never create a transport or wake a different profile for Keychain.
    static func connected(store: AppStore, api: CodexGateway?, profile: EngineProfile) -> Bool {
        let registry = EngineRegistry.shared
        guard registry.activeProfile?.id == profile.id, registry.wakeStatus == .idle,
              store.isNetworkActive else { return false }
        if let api {
            return api.profileScope == profile.storageScope && api.isNetworkActive && api.ready && api.reachable
        }
        return profile.kind.usesOpenCode && store.storageScope == profile.storageScope &&
            store.didLoadInitialWorkspace && ![.unknown, .offline].contains(store.connectionQuality)
    }

    static func save(store: AppStore, api: CodexGateway?) async throws -> Int {
        let local = try EngineRegistry.shared.saveKeychainBackup()
        guard let profile = EngineRegistry.shared.activeProfile,
              connected(store: store, api: api, profile: profile) else { return local }
        if let api { try await captureGateway(api) }
        else { try await store.captureCurrentServerCredentials() }
        try Task.checkCancellation()
        return try EngineRegistry.shared.saveKeychainBackup()
    }

    /// Every locally stored profile is already in Keychain. Refresh only
    /// the selected, verified online profile; all others are left untouched.
    static func saveAll(store: AppStore, api: CodexGateway?) async throws -> Int {
        try await save(store: store, api: api)
    }

    /// On a normal successful connection, restore only the selected server's
    /// own provider records and the fixed shared service credentials.
    /// Never overwrite existing configurations or install missing runtimes.
    static func synchronize(store: AppStore, api: CodexGateway?, profile: EngineProfile) async throws {
        guard connected(store: store, api: api, profile: profile) else { throw CancellationError() }
        _ = try EngineRegistry.shared.saveKeychainBackup()
        // Refresh before restoring so newer server credentials are preserved.
        var captured = true
        do {
            if let api { try await captureGateway(api) }
            else { try await store.captureCurrentServerCredentials() }
        } catch {
            if Task.isCancelled || !connected(store: store, api: api, profile: profile) { throw CancellationError() }
            captured = false
            // Older servers may not support inventory export. The existing
            // local Keychain remains intact; only verified missing slots are restored.
        }
        try Task.checkCancellation()
        guard connected(store: store, api: api, profile: profile) else { throw CancellationError() }
        _ = try await restoreProviders(store: store, api: api, source: profile)
        _ = try EngineRegistry.shared.saveKeychainBackup()
        guard captured else { throw GatewayError("Server credentials could not be fully backed up.") }
    }

    private static func restoreProviders(store: AppStore, api: CodexGateway?, source: EngineProfile) async throws -> Int {
        try Task.checkCancellation()
        guard connected(store: store, api: api, profile: source) else { throw CancellationError() }
        if let api {
            var count = 0
            if api.engineID == "codex" {
                for record in ProviderKeyVault.records(scope: source.storageScope) {
                    guard connected(store: store, api: api, profile: source), !Task.isCancelled else { throw CancellationError() }
                    guard api.multiProviderSupported || api.customProviders.isEmpty else { continue }
                    guard let model = record.models.first else { continue }
                    if api.customProviders.contains(where: {
                        $0["baseURL"] as? String == record.baseURL && $0["model"] as? String == model
                    }) { continue }
                    try await api.saveProvider(name: record.name, model: model, baseURL: record.baseURL, key: record.key, refreshModels: false)
                    count += 1
                }
            }
            if api.engineID == "hermes" && api.hermesProvidersSupported {
                try await api.loadHermesProviders()
                for record in ProviderKeyVault.records(scope: source.storageScope) {
                    guard connected(store: store, api: api, profile: source), !Task.isCancelled else { throw CancellationError() }
                    guard record.id.hasPrefix("openedchat-"), let model = record.models.first,
                          record.models.count <= 1 || api.hermesMultipleModelsSupported,
                          let mode = record.runtime, ["chat_completions", "codex_responses", "anthropic_messages"].contains(mode) else { continue }
                    if api.hermesProviders.contains(where: {
                        $0["baseURL"] as? String == record.baseURL && ($0["models"] as? [String] ?? [$0["model"] as? String ?? ""]) == record.models
                    }) { continue }
                    try await api.saveHermesProvider(id: nil, name: record.name, model: model, models: record.models, baseURL: record.baseURL,
                        key: record.key, apiMode: mode, activate: false, refreshModels: false)
                    ProviderKeyVault.remove(scope: source.storageScope, id: record.id)
                    count += 1
                }
                if count > 0 { try await api.loadModels() }
            }
            let configuration = try await api.call("integration/configuration", allowWakeRetry: false)
            for name in ["exa","juice","cloudflare","openai","brave","tavily","perplexity","firecrawl","steel","stability","recraft","gemini","openrouter-images"] {
                guard connected(store: store, api: api, profile: source), !Task.isCancelled else { throw CancellationError() }
                guard let configured = (configuration[name] as? CodexJSON)?["configured"] as? Bool, !configured,
                      !SharedIntegrationCredentials.isSyncSuppressed(name, scope: source.storageScope) else { continue }
                guard let key = SharedIntegrationCredentials.key(name) else { continue }
                var params: CodexJSON = ["name": name, "key": key]
                if name == "cloudflare" {
                    guard let account = SharedIntegrationCredentials.account(name) ?? KeychainStore.read("cloudflare.account.id"), !account.isEmpty else { continue }
                    params["account"] = account
                }
                let response = try await api.call("integration/save", params, allowWakeRetry: false)
                if response[name] as? Bool == true { count += 1 }
            }
            let slot = "opened.agent.keys." + source.storageScope
            if let raw = KeychainStore.read(slot), let data = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? CodexJSON {
                let inventory = try await api.call("custom/list", allowWakeRetry: false)
                let existing = Set((inventory["keys"] as? [CodexJSON] ?? []).compactMap { $0["id"] as? String })
                for (id, item) in data {
                    guard connected(store: store, api: api, profile: source), !Task.isCancelled else { throw CancellationError() }
                    guard !existing.contains(id), var params = item as? CodexJSON else { continue }
                    params["id"] = id; params["confirmed"] = true
                    _ = try await api.call("custom/key/save", params); count += 1
                }
            }
            return count
        }
        // Restore explicitly selected server keys to missing integrations
        // only. An existing MCP definition is never overwritten. Local
        // Node-dependent tools require an already compatible runtime;
        // installing Node still belongs to its explicit approval card.
        var count = try await store.restoreProviderKeys(from: source.storageScope)
        try Task.checkCancellation()
        guard connected(store: store, api: nil, profile: source) else { throw CancellationError() }
        store.restoreSharedDeviceIntegrationCredentials()
        let existing = Set((try await store.openCodeMCPEntries()).map(\.name))
        let activation = try await store.catalogMCPActivations()
        func absent(_ name: String) -> Bool {
            !existing.contains(name) && activation[name]?.configured != true
        }
        if !SharedIntegrationCredentials.isSyncSuppressed("exa", scope: source.storageScope), absent("openedchat-exa"), store.activeAPI(for: "exa") == nil,
           let key = SharedIntegrationCredentials.key("exa") {
            guard await store.connectExa(key: key) else { throw GatewayError("Exa credential could not be restored.") }
            count += 1
        }
        if (try? await store.integrationNodeAvailable()) == true {
            if !SharedIntegrationCredentials.isSyncSuppressed("openai", scope: source.storageScope), absent("opened_images"), let key = SharedIntegrationCredentials.key("openai") {
                if try await store.configureOpenCodeImageTool(key: key) { count += 1 }
            }
            for name in ["brave","tavily","perplexity","firecrawl","steel"] {
                guard !SharedIntegrationCredentials.isSyncSuppressed(name, scope: source.storageScope), absent("opened_search_" + name), let key = SharedIntegrationCredentials.key(name) else { continue }
                if try await store.configureOpenCodeResearch(provider: name, key: key) { count += 1 }
            }
            for name in ["stability","recraft","gemini","openrouter-images"] {
                guard !SharedIntegrationCredentials.isSyncSuppressed(name, scope: source.storageScope), absent("opened_image_" + name), let key = SharedIntegrationCredentials.key(name) else { continue }
                if try await store.configureOpenCodeResearch(provider: name, key: key, image: true) { count += 1 }
            }
        }
        return count
    }
}
