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
        guard registry.activeProfile?.id == profile.id, registry.activeProfile?.kind == profile.kind,
              registry.wakeStatus == .idle, store.isNetworkActive,
              store.diagnosticsProfileID == profile.id, store.storageScope == profile.storageScope else { return false }
        if let api {
            return !profile.kind.usesOpenCode && api.engineID == profile.kind.rawValue &&
                api.diagnosticsProfileID == profile.id && api.profileScope == profile.storageScope &&
                api.isNetworkActive && api.ready && api.reachable
        }
        return profile.kind.usesOpenCode && store.isOpenCodeFree == (profile.kind == .openCodeFree) &&
            store.storageScope == profile.storageScope &&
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
    static func synchronize(store: AppStore, api: CodexGateway?, profile: EngineProfile,
                            allowIncompleteRestore: Bool = false) async throws -> Bool {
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
        var restored = true
        do {
            _ = try await restoreProviders(store: store, api: api, source: profile)
        } catch {
            // A missing/unsupported restore route must not prevent copying
            // projects when credential capture itself succeeded. Explicit
            // restore still reports errors; a failed capture never permits MEGA.
            guard allowIncompleteRestore, captured, !Task.isCancelled,
                  connected(store: store, api: api, profile: profile) else { throw error }
            restored = false
        }
        try Task.checkCancellation()
        guard connected(store: store, api: api, profile: profile) else { throw CancellationError() }
        _ = try EngineRegistry.shared.saveKeychainBackup()
        guard captured else { throw GatewayError("Server credentials could not be fully backed up.") }
        return restored
    }

    private struct SnapshotIdentity: Codable {
        let profileID: UUID
        let kind: EngineKind
        let providers: [String]
        let integrations: [String]
        let hasLocalAPIs: Bool
        let hasAliases: Bool
    }
    private static func snapshotScope(_ backupID: String) throws -> String {
        guard let id = UUID(uuidString: backupID) else { throw MemoryError.invalidFile }
        return "backup." + id.uuidString.lowercased()
    }
    private static func snapshotMarker(_ scope: String) -> String { "opened.backup.snapshot." + scope }

    /// Only Keychain receives secret values. The MEGA archive stores a boolean
    /// and an authenticated backup ID/profile identity, never any credentials.
    static func snapshot(backupID: String, profile: EngineProfile) throws {
        let scope = try snapshotScope(backupID)
        let source = profile.storageScope
        let records = ProviderKeyVault.records(scope: source)
        for record in records {
            guard ProviderKeyVault.save(scope: scope, record: record) else {
                throw GatewayError("Could not save provider snapshot to Keychain.")
            }
        }
        let localAPIs = "opencode.local.api.profiles"
        let sourceLocal = profile.storageKey(localAPIs)
        let destinationLocal = "engine." + scope + "." + localAPIs
        let aliases = "opened.agent.keys." + source
        let hasLocalAPIs = KeychainStore.read(sourceLocal) != nil
        let hasAliases = KeychainStore.read(aliases) != nil
        for (from, to) in [(sourceLocal, destinationLocal), (aliases, "opened.agent.keys." + scope)] {
            if let value = KeychainStore.read(from), !KeychainStore.save(value, for: to) {
                throw GatewayError("Could not save credential snapshot to Keychain.")
            }
        }
        var integrations: [String] = []
        for name in SharedIntegrationCredentials.allowed {
            if let key = SharedIntegrationCredentials.savedServerKey(name, sourceScope: source) {
                try SharedIntegrationCredentials.saveBackup(key, name: name, scope: scope,
                    account: SharedIntegrationCredentials.savedServerAccount(name, sourceScope: source), updateSharedDefault: false)
                integrations.append(name)
            }
        }
        let marker = try JSONEncoder().encode(SnapshotIdentity(profileID: profile.id, kind: profile.kind,
            providers: records.map(\.id), integrations: integrations, hasLocalAPIs: hasLocalAPIs, hasAliases: hasAliases))
        guard KeychainStore.save(String(decoding: marker, as: UTF8.self), for: snapshotMarker(scope)) else {
            throw GatewayError("Could not save Keychain snapshot identity.")
        }
    }

    /// Historical archives predate per-backup credential snapshots. They may
    /// use the saved credentials of their original profile, not the target.
    /// If a legacy scope cannot be proven, never guess or borrow another
    /// profile's credentials. Return nil for missing snapshot data.
    static func restoreArchiveCredentials(backupID: String, meta: PortableBackupInfo,
                                          store: AppStore, api: CodexGateway?, target: EngineProfile) async throws -> Int? {
        guard meta.kind == target.kind, connected(store: store, api: api, profile: target) else { throw CancellationError() }
        let scope = try snapshotScope(backupID)
        let sourceScope: String
        if meta.keychainSnapshot == true {
            guard let raw = KeychainStore.read(snapshotMarker(scope)),
                  let marker = try? JSONDecoder().decode(SnapshotIdentity.self, from: Data(raw.utf8)),
                  marker.profileID == meta.profileID, marker.kind == meta.kind,
                  Set(ProviderKeyVault.records(scope: scope).map(\.id)) == Set(marker.providers),
                  marker.integrations.allSatisfy({ SharedIntegrationCredentials.savedServerKey($0, sourceScope: scope) != nil }),
                  !marker.hasLocalAPIs || KeychainStore.read("engine." + scope + ".opencode.local.api.profiles") != nil,
                  !marker.hasAliases || KeychainStore.read("opened.agent.keys." + scope) != nil else { return nil }
            sourceScope = scope
        } else {
            let original = EngineRegistry.shared.entries.profiles.first { $0.id == meta.profileID && $0.kind == meta.kind }
            sourceScope = original?.storageScope ?? meta.profileID.uuidString
            let found = !ProviderKeyVault.records(scope: sourceScope).isEmpty ||
                KeychainStore.read("opened.agent.keys." + sourceScope) != nil ||
                KeychainStore.read(sourceScope.isEmpty ? "opencode.local.api.profiles" : "engine." + sourceScope + ".opencode.local.api.profiles") != nil ||
                SharedIntegrationCredentials.allowed.contains { SharedIntegrationCredentials.savedServerKey($0, sourceScope: sourceScope) != nil }
            guard found else { return nil }
        }
        // Refresh target credential inventory before adding anything, so
        // cached local labels cannot hide a pre-existing server credential.
        _ = try await save(store: store, api: api)
        try Task.checkCancellation()
        guard connected(store: store, api: api, profile: target) else { throw CancellationError() }
        let count = try await restoreProviders(store: store, api: api, source: target,
                                               credentialScope: sourceScope, archiveRestore: true)
        try Task.checkCancellation()
        guard connected(store: store, api: api, profile: target) else { throw CancellationError() }
        _ = try await save(store: store, api: api)
        return count
    }

    private static func restoreNativeMemberKeys(_ records: [SavedProviderKey], store: AppStore,
                                                api: CodexGateway, target: EngineProfile) async throws -> Int {
        func check() throws {
            try Task.checkCancellation()
            guard connected(store: store, api: api, profile: target) else { throw CancellationError() }
        }
        func call(_ method: String, _ params: CodexJSON = [:]) async throws -> CodexJSON {
            try check()
            let value = try await api.call(method, params, allowWakeRetry: false)
            try check()
            return value
        }
        var count = 0
        if target.kind == .claude,
           let record = records.first(where: { $0.id == "claude-api" && $0.baseURL == "https://api.anthropic.com" }) {
            let status = try await call("claude/auth/status")
            guard let configured = status["configured"] as? Bool else { throw GatewayError("Update the Claude Code server.") }
            if !configured {
                try await api.loginClaudeAPIKey(record.key, refresh: false)
                try check()
                count += 1
            }
        }
        if target.kind == .ensemble, !records.isEmpty {
            let capabilities = try await call("ensemble/memberCapabilities")
            guard capabilities["managed"] as? Bool == true, let members = capabilities["members"] as? [CodexJSON] else {
                throw GatewayError("Update the Ensemble server.")
            }
            func supports(_ program: String, _ feature: String) -> Bool {
                members.first(where: { $0["program"] as? String == program })?[feature] as? Bool == true
            }
            for record in records {
                try check()
                var restored = false
                switch record.runtime {
                case "ensemble-codex-responses":
                    guard record.id == "ensemble-codex-responses", let model = record.models.first,
                          record.models.count == 1, supports("codex", "customProvider") else { throw GatewayError("Codex provider restore unavailable.") }
                    let state = try await call("ensemble/codex/providerStatus")
                    guard let configured = state["configured"] as? Bool else { throw GatewayError("Unverified Codex provider.") }
                    if !configured {
                        let result = try await call("ensemble/codex/providerSave", ["baseURL": record.baseURL, "model": model, "key": record.key, "confirmed": true])
                        restored = result["configured"] as? Bool == true && result["baseURL"] as? String == record.baseURL && result["model"] as? String == model
                        guard restored else { throw GatewayError("Codex provider restore unconfirmed.") }
                    }
                case "ensemble-claude-api":
                    guard record.id == "ensemble-claude-api", record.baseURL == "https://api.anthropic.com",
                          supports("claude", "apiKey") else { throw GatewayError("Claude provider restore unavailable.") }
                    let state = try await call("ensemble/claude/apiStatus")
                    guard let configured = state["configured"] as? Bool else { throw GatewayError("Unverified Claude API status.") }
                    if !configured {
                        let result = try await call("ensemble/claude/apiSave", ["key": record.key, "confirmed": true])
                        restored = result["configured"] as? Bool == true
                        guard restored else { throw GatewayError("Claude provider restore unconfirmed.") }
                    }
                case "ensemble-opencode-native":
                    let prefix = "ensemble-native-opencode-"
                    guard record.id.hasPrefix(prefix), record.models.isEmpty, supports("opencode", "catalog"),
                          supports("opencode", "nativeProviderSave") else { throw GatewayError("Native OpenCode provider restore unavailable.") }
                    let id = String(record.id.dropFirst(prefix.count))
                    let catalog = try await call("ensemble/opencode/catalog")
                    guard let providers = catalog["providers"] as? [CodexJSON] else { throw GatewayError("Unverified OpenCode catalogue.") }
                    if !providers.contains(where: { $0["id"] as? String == id && $0["configured"] as? Bool == true }) {
                        guard let available = catalog["availableProviders"] as? [CodexJSON], available.contains(where: {
                            $0["id"] as? String == id && $0["native"] as? Bool == true && $0["connectable"] as? Bool == true && $0["baseURL"] as? String == record.baseURL
                        }) else { throw GatewayError("Native OpenCode endpoint has changed.") }
                        let result = try await call("ensemble/opencode/providerSave", ["providerID": id, "baseURL": record.baseURL,
                            "key": record.key, "native": true, "confirmed": true])
                        restored = result["configured"] as? Bool == true && result["native"] as? Bool == true &&
                            result["providerID"] as? String == id && result["baseURL"] as? String == record.baseURL
                        guard restored else { throw GatewayError("Native OpenCode provider restore unconfirmed.") }
                    }
                case "ensemble-opencode":
                    guard record.id.hasPrefix("ensemble-opencode-"), supports("opencode", "catalog"),
                          supports("opencode", "providerSave") else { throw GatewayError("OpenCode provider restore unavailable.") }
                    let id = String(record.id.dropFirst("ensemble-opencode-".count))
                    let catalog = try await call("ensemble/opencode/catalog")
                    guard let providers = catalog["providers"] as? [CodexJSON] else { throw GatewayError("Unverified OpenCode catalogue.") }
                    if !providers.contains(where: { $0["id"] as? String == id && $0["configured"] as? Bool == true }) {
                        let result = try await call("ensemble/opencode/providerSave", ["providerID": id, "name": record.name,
                            "baseURL": record.baseURL, "models": record.models, "key": record.key, "confirmed": true])
                        restored = result["configured"] as? Bool == true && result["providerID"] as? String == id &&
                            result["baseURL"] as? String == record.baseURL && result["models"] as? [String] == record.models
                        guard restored else { throw GatewayError("OpenCode provider restore unconfirmed.") }
                    }
                default: throw GatewayError("Unsupported saved Ensemble provider.")
                }
                if restored {
                    guard ProviderKeyVault.save(scope: target.storageScope, record: record) else { throw GatewayError("Could not save restored provider.") }
                    count += 1
                }
            }
        }
        return count
    }

    private static func restoreProviders(store: AppStore, api: CodexGateway?, source: EngineProfile,
                                         credentialScope: String? = nil, archiveRestore: Bool = false) async throws -> Int {
        let scope = credentialScope ?? source.storageScope
        func integrationKey(_ name: String) -> String? {
            archiveRestore ? SharedIntegrationCredentials.savedServerKey(name, sourceScope: scope) : SharedIntegrationCredentials.key(name)
        }
        func integrationAccount(_ name: String) -> String? {
            archiveRestore ? SharedIntegrationCredentials.savedServerAccount(name, sourceScope: scope) : (SharedIntegrationCredentials.account(name) ?? KeychainStore.read("cloudflare.account.id"))
        }
        try Task.checkCancellation()
        guard connected(store: store, api: api, profile: source) else { throw CancellationError() }
        if let api {
            var count = 0
            if archiveRestore {
                count = try await restoreNativeMemberKeys(ProviderKeyVault.records(scope: scope), store: store, api: api, target: source)
            }
            if api.engineID == "codex" {
                for record in ProviderKeyVault.records(scope: scope) {
                    guard connected(store: store, api: api, profile: source), !Task.isCancelled else { throw CancellationError() }
                    guard let model = record.models.first else { continue }
                    if !api.multiProviderSupported && !api.customProviders.isEmpty {
                        if archiveRestore && !api.customProviders.contains(where: { $0["baseURL"] as? String == record.baseURL && $0["model"] as? String == model }) {
                            throw GatewayError("Existing Codex provider preserved; additional provider cannot be restored.")
                        }
                        continue
                    }
                    if api.customProviders.contains(where: {
                        $0["baseURL"] as? String == record.baseURL && $0["model"] as? String == model
                    }) { continue }
                    try await api.saveProvider(name: record.name, model: model, baseURL: record.baseURL, key: record.key, refreshModels: false)
                    count += 1
                }
            }
            if archiveRestore, api.engineID == "hermes", !api.hermesProvidersSupported,
               !ProviderKeyVault.records(scope: scope).isEmpty { throw GatewayError("Update the Hermes server.") }
            if api.engineID == "hermes" && api.hermesProvidersSupported {
                try await api.loadHermesProviders()
                for record in ProviderKeyVault.records(scope: scope) {
                    guard connected(store: store, api: api, profile: source), !Task.isCancelled else { throw CancellationError() }
                    guard record.id.hasPrefix("openedchat-"), let model = record.models.first,
                          record.models.count <= 1 || api.hermesMultipleModelsSupported,
                          let mode = record.runtime, ["chat_completions", "codex_responses", "anthropic_messages"].contains(mode) else {
                        if archiveRestore { throw GatewayError("Saved Hermes provider is not supported by this server.") }
                        continue
                    }
                    if api.hermesProviders.contains(where: {
                        $0["baseURL"] as? String == record.baseURL && ($0["models"] as? [String] ?? [$0["model"] as? String ?? ""]) == record.models
                    }) { continue }
                    try await api.saveHermesProvider(id: nil, name: record.name, model: model, models: record.models, baseURL: record.baseURL,
                        key: record.key, apiMode: mode, activate: false, refreshModels: false)
                    count += 1
                }
                if count > 0 { try await api.loadModels() }
            }
            let configuration = try await api.call("integration/configuration", allowWakeRetry: false)
            for name in ["exa","juice","cloudflare","openai","brave","tavily","perplexity","firecrawl","steel","stability","recraft","gemini","openrouter-images"] {
                guard connected(store: store, api: api, profile: source), !Task.isCancelled else { throw CancellationError() }
                guard let configured = (configuration[name] as? CodexJSON)?["configured"] as? Bool, !configured,
                      !SharedIntegrationCredentials.isSyncSuppressed(name, scope: source.storageScope) else { continue }
                guard let key = integrationKey(name) else { continue }
                var params: CodexJSON = ["name": name, "key": key]
                if name == "cloudflare" {
                    guard let account = integrationAccount(name), !account.isEmpty else { continue }
                    params["account"] = account
                }
                let response = try await api.call("integration/save", params, allowWakeRetry: false)
                if response[name] as? Bool == true { count += 1 }
                else if archiveRestore { throw GatewayError("Integration key restore was not confirmed.") }
            }
            let slot = "opened.agent.keys." + scope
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
        var count = try await store.restoreProviderKeys(from: scope, archiveRestore: archiveRestore)
        try Task.checkCancellation()
        guard connected(store: store, api: nil, profile: source) else { throw CancellationError() }
        store.restoreSharedDeviceIntegrationCredentials(from: archiveRestore ? scope : nil)
        let existing = Set((try await store.openCodeMCPEntries()).map(\.name))
        let activation = try await store.catalogMCPActivations()
        func absent(_ name: String) -> Bool {
            !existing.contains(name) && activation[name]?.configured != true
        }
        if !SharedIntegrationCredentials.isSyncSuppressed("exa", scope: source.storageScope), absent("openedchat-exa"), store.activeAPI(for: "exa") == nil,
           let key = integrationKey("exa") {
            guard await store.connectExa(key: key) else { throw GatewayError("Exa credential could not be restored.") }
            count += 1
        }
        if (try? await store.integrationNodeAvailable()) == true {
            if !SharedIntegrationCredentials.isSyncSuppressed("openai", scope: source.storageScope), absent("opened_images"), let key = integrationKey("openai") {
                if try await store.configureOpenCodeImageTool(key: key) { count += 1 }
            }
            for name in ["brave","tavily","perplexity","firecrawl","steel"] {
                guard !SharedIntegrationCredentials.isSyncSuppressed(name, scope: source.storageScope), absent("opened_search_" + name), let key = integrationKey(name) else { continue }
                if try await store.configureOpenCodeResearch(provider: name, key: key) { count += 1 }
            }
            for name in ["stability","recraft","gemini","openrouter-images"] {
                guard !SharedIntegrationCredentials.isSyncSuppressed(name, scope: source.storageScope), absent("opened_image_" + name), let key = integrationKey(name) else { continue }
                if try await store.configureOpenCodeResearch(provider: name, key: key, image: true) { count += 1 }
            }
        }
        return count
    }
}
