import Foundation

@MainActor
enum KeychainRecovery {
    static func save(store: AppStore, api: CodexGateway?) async throws -> Int {
        if let api {
            let response = try await api.call("backup/credentials", ["confirmed": true])
            for (name, item) in response["integrations"] as? [String: CodexJSON] ?? [:] {
                if let key = item["key"] as? String {
                    SharedIntegrationCredentials.save(key, name: name, account: item["account"] as? String)
                }
            }
            for item in response["providers"] as? [CodexJSON] ?? [] {
                guard let id = item["id"] as? String, let name = item["name"] as? String,
                      let model = item["model"] as? String, let url = item["baseURL"] as? String,
                      let key = item["key"] as? String else { continue }
                ProviderKeyVault.save(scope: api.profileScope, record: .init(id: id, name: name, baseURL: url, models: [model], key: key))
            }
            if let keys = response["customKeys"] as? CodexJSON,
               let data = try? JSONSerialization.data(withJSONObject: keys) {
                KeychainStore.save(String(decoding: data, as: UTF8.self), for: "opened.agent.keys." + api.profileScope)
            }
        } else {
            try await store.captureCurrentServerCredentials()
        }
        return try EngineRegistry.shared.saveKeychainBackup()
    }

    static func restoreProviders(store: AppStore, api: CodexGateway?, source: EngineProfile) async throws -> Int {
        if let api {
            var count = 0
            if api.engineID == "codex" {
                for record in ProviderKeyVault.records(scope: source.storageScope) {
                    guard let model = record.models.first else { continue }
                    if api.customProviders.contains(where: {
                        $0["baseURL"] as? String == record.baseURL && $0["model"] as? String == model
                    }) { continue }
                    try await api.saveProvider(name: record.name, model: model, baseURL: record.baseURL, key: record.key)
                    count += 1
                }
            }
            let configuration = try await api.call("integration/configuration")
            for name in ["exa","juice","cloudflare","openai","brave","tavily","perplexity","firecrawl","steel","stability","recraft","gemini","openrouter-images"] {
                if (configuration[name] as? CodexJSON)?["configured"] as? Bool == true { continue }
                guard let key = SharedIntegrationCredentials.key(name) else { continue }
                var params: CodexJSON = ["name": name, "key": key]
                if name == "cloudflare" {
                    guard let account = SharedIntegrationCredentials.account(name) ?? KeychainStore.read("cloudflare.account.id"), !account.isEmpty else { continue }
                    params["account"] = account
                }
                let response = try await api.call("integration/save", params)
                if response[name] as? Bool == true { count += 1 }
            }
            let slot = "opened.agent.keys." + source.storageScope
            if let raw = KeychainStore.read(slot), let data = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? CodexJSON {
                let inventory = try await api.call("custom/list")
                let existing = Set((inventory["keys"] as? [CodexJSON] ?? []).compactMap { $0["id"] as? String })
                for (id, item) in data {
                    guard !existing.contains(id), var params = item as? CodexJSON else { continue }
                    params["id"] = id; params["confirmed"] = true
                    _ = try await api.call("custom/key/save", params); count += 1
                }
            }
            return count
        }
        // Node-dependent tools still go through their individual installation
        // confirmation cards in Integrations. Never install a runtime here.
        return try await store.restoreProviderKeys(from: source.storageScope)
    }
}
