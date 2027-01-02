import SwiftUI

/// The transient authorization code is exchanged only against OpenRouter.
/// The user chooses a real advertised model, then explicitly saves through
/// the engine's existing custom-key configuration path.
@MainActor
struct OpenRouterOAuthLoginView: View {
    let scope: String
    let currentScope: () -> String
    let canContinue: () -> Bool
    let save: @MainActor (String, String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var code = ""
    @State private var model = ""
    @State private var attempt: OpenRouterOAuth.Attempt?
    @State private var key = ""
    @State private var busy = false
    @State private var issue: String?
    @State private var work: Task<Void, Never>?
    @State private var generation = UUID()

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var current: Bool { DirectOAuthSheetPolicy.current(scope: scope, activeScope: currentScope()) }
    private var available: Bool { current && canContinue() }
    private var selected: String? {
        let ids = ProviderModelDiscovery.ids(in: model)
        guard ids.count == 1, let id = ids.first, ProviderModelDiscovery.isCodexModel(id),
              !id.contains(key), !key.isEmpty else { return nil }
        return id
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: t("Войдите на официальном сайте OpenRouter и подтвердите выдачу отдельного API-ключа. Запросы будут расходовать ваши кредиты OpenRouter. При желании задайте лимит на сайте.", "Sign in on OpenRouter's official site and approve a dedicated API key. Requests use your OpenRouter credits. You can set a spending limit on the site.", "Увійдіть на офіційному сайті OpenRouter і підтвердьте створення окремого API-ключа. Запити витрачатимуть ваші кредити OpenRouter. За бажанням встановіть ліміт на сайті."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if key.isEmpty {
                        WelcomeAction(title: attempt == nil ? t("Войти через OpenRouter", "Sign in with OpenRouter", "Увійти через OpenRouter") : t("Открыть страницу входа", "Open sign-in page", "Відкрити сторінку входу"), action: begin)
                            .disabled(!available || busy)
                        if attempt != nil {
                            CustomKeyField(t("Одноразовый код", "Single-use authorization code", "Одноразовий код")) {
                                SecureField(t("Вставьте код с сайта", "Paste the code shown on the site", "Вставте код із сайту"), text: $code)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .textContentType(.oneTimeCode)
                            }
                            WelcomeAction(title: t("Подтвердить код", "Confirm code", "Підтвердити код"), action: exchange)
                                .disabled(busy || !current || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button(t("Начать заново", "Start again", "Почати знову")) { clear(); begin() }
                                .disabled(busy || !current)
                        }
                    } else {
                        Label(t("Ключ получен. Выберите модель.", "Key received. Select a model.", "Ключ отримано. Виберіть модель."), systemImage: "checkmark.circle")
                            .foregroundStyle(AppTheme.accent)
                        CustomKeyField(t("Модель", "Model", "Модель")) {
                            TextField("provider/model", text: $model)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        ProviderModelSuggestions(baseURL: OpenRouterOAuth.baseURL, key: key, mode: .openAI,
                                                 models: $model, selectionLimit: 1, codexRules: true)
                        CustomKeySaveButton(enabled: !busy && available && selected != nil, busy: busy, action: finish)
                    }
                    if busy { ProgressView() }
                    if let issue { Text(verbatim: issue).font(.footnote).foregroundStyle(AppTheme.danger) }
                    Link(t("Управление и отзыв ключей OpenRouter", "Manage and revoke OpenRouter keys", "Керування та відкликання ключів OpenRouter"), destination: URL(string: "https://openrouter.ai/settings/keys")!)
                        .font(.footnote)
                }.listRowBackground(AppTheme.cardBackground)
            }
            .settingsSurface()
            .navigationTitle("OpenRouter OAuth")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("Отмена", "Cancel", "Скасувати")) { clear(); dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
        .onChange(of: currentScope()) { _ in
            if !current { clear(); dismiss() }
        }
        .onDisappear { clear() }
    }

    private func clear() {
        generation = UUID()
        work?.cancel(); work = nil
        key = ""; code = ""; model = ""
        attempt = nil; busy = false; issue = nil
    }
    private func begin() {
        guard available, !busy else { return }
        do {
            if let existing = attempt, existing.expiresAt > Date() {
                openURL(existing.authorizationURL)
                return
            }
            attempt = try .fresh()
            code = ""; issue = nil
            if let attempt { openURL(attempt.authorizationURL) }
        } catch { issue = t("Не удалось начать вход.", "Could not start sign-in.", "Не вдалося розпочати вхід.") }
    }
    private func exchange() {
        guard current, !busy, let attempt else { return }
        // Single use: never automatically retry an ambiguous code exchange.
        self.attempt = nil
        let value = code; code = ""
        let receipt = UUID(); generation = receipt; busy = true; issue = nil
        work = Task { @MainActor in
            defer { if generation == receipt { busy = false; work = nil } }
            do {
                let issued = try await OpenRouterOAuth.exchange(attempt, code: value)
                guard current, generation == receipt, !Task.isCancelled else { return }
                key = issued
            } catch {
                guard generation == receipt, !Task.isCancelled else { return }
                issue = t("Код не подтверждён. Проверьте страницу ключей OpenRouter и начните заново; повторной отправки не было.", "Code exchange was not confirmed. Check your OpenRouter keys and start again; no automatic retry.", "Код не підтверджено. Перевірте сторінку ключів OpenRouter і почніть заново; повторної спроби не було.")
            }
        }
    }
    private func finish() {
        guard available, !busy, OpenRouterOAuth.validKey(key), let selected else { return }
        let issued = key
        let receipt = UUID(); generation = receipt; busy = true; issue = nil
        // No automatic retries or inference requests. Existing Custom Key save
        // paths must confirm the exact provider configuration.
        work = Task { @MainActor in
            let saved = await save(selected, issued)
            guard generation == receipt, current, !Task.isCancelled else { return }
            key = ""; code = ""; attempt = nil; busy = false; work = nil
            if saved { dismiss() }
            else {
                issue = t("Сохранение не подтверждено. Проверьте список провайдеров и ключи OpenRouter перед повторной попыткой.", "Save was not confirmed. Check the provider list and OpenRouter keys before retrying.", "Збереження не підтверджено. Перевірте список провайдерів і ключі OpenRouter перед повторною спробою.")
            }
        }
    }
}

/// Safe discovery and saving through existing Custom Key paths. Free keeps
/// the existing OmniRoute-only restriction; Claude requires Anthropic native
/// credentials. Ensemble OpenCode uses its separately scoped save form.
@MainActor
enum OpenRouterOAuthConnector {
    static func canConnect(store: AppStore, api: CodexGateway?, member: String?) -> Bool {
        if let api {
            guard api.isNetworkActive, !api.busy else { return false }
            if api.engineID == "codex" { return api.multiProviderSupported }
            if api.engineID == "hermes" { return api.hermesProvidersSupported }
            // Ensemble member paths need an exact team/role and live capability
            // receipt; no unscoped write from this global connector.
            return false
        }
        return store.isNetworkActive && !store.isOpenCodeFree && store.busySessions.isEmpty && !store.menuReceiptScope.isEmpty
    }

    /// Ensemble's OpenCode member stores native custom providers under a
    /// unique ID; the server atomically rejects collisions and confirms
    /// readback. Codex member's single custom provider would overwrite.
    static func saveEnsembleOpenCode(api: CodexGateway, target: EnsembleMemberConnectionTarget,
                                     model: String, key: String, provider: DirectOAuthProvider = .openRouter, isCurrent: @MainActor () -> Bool) async -> Bool {
        let scope = api.nativeAuthScope
        func current() -> Bool {
            guard isCurrent(), !Task.isCancelled,
                  api.engineID == "ensemble", api.isNetworkActive, !api.busy, !api.profileScope.isEmpty,
                  api.nativeAuthScope == scope, target.scope == api.profileScope + "|" + api.menuReceiptScope,
                  target.team == api.model, ["main", "reviewer"].contains(target.role), target.program == "opencode",
                  target.providerID == nil,
                  let team = api.catalog(for: api.engineID).first(where: { ($0["model"] as? String) == target.team }),
                  let members = team["openedEnsembleMembers"] as? [String], members.count == 2 else { return false }
            return members[target.role == "main" ? 0 : 1] == target.program
        }
        guard current(), provider.validKey(key), ProviderModelDiscovery.isCodexModel(model),
              !model.contains(key) else { return false }
        let address = provider.baseURL
        let suffix = UUID().uuidString.lowercased()
        let name = provider.providerName + " " + String(suffix.prefix(8))
        let id = "opened-" + provider.id + "-" + suffix
        do {
            let capability = try await api.call("ensemble/memberCapabilities", allowWakeRetry: false)
            guard current(), capability["managed"] as? Bool == true,
                  let members = capability["members"] as? [CodexJSON],
                  members.contains(where: { $0["program"] as? String == "opencode" && $0["providerSave"] as? Bool == true }) else { return false }
            let result = try await api.call("ensemble/opencode/providerSave",
                ["providerID": id, "name": name, "baseURL": address, "models": [model], "key": key, "confirmed": true],
                allowWakeRetry: false)
            guard current(), result["configured"] as? Bool == true,
                  result["providerID"] as? String == id, result["name"] as? String == name,
                  result["baseURL"] as? String == address, result["models"] as? [String] == [model] else { return false }
            return ProviderKeyVault.save(scope: api.profileScope, record:
                .init(id: "ensemble-opencode-" + id, name: name, baseURL: address, models: [model],
                      key: key, runtime: "ensemble-opencode"))
        } catch { return false }
    }

    static func save(store: AppStore, api: CodexGateway?, member: String?, model: String, key: String, provider: DirectOAuthProvider = .openRouter,
                     isCurrent: @MainActor () -> Bool) async -> Bool {
        guard isCurrent(), canConnect(store: store, api: api, member: member),
              provider.validKey(key), ProviderModelDiscovery.isCodexModel(model),
              !model.contains(key), !Task.isCancelled else { return false }
        let address = provider.baseURL
        let name = provider.providerName + " " + String(UUID().uuidString.lowercased().prefix(8))
        if let api {
            let scope = api.nativeAuthScope
            do {
                if api.engineID == "codex" {
                    guard provider.supportsResponses else { return false }
                    try await api.saveProvider(name: name, model: model, baseURL: address, key: key, expectedScope: scope)
                    guard isCurrent(), api.nativeAuthScope == scope, !Task.isCancelled else { return false }
                    guard let row = api.customProviders.first(where: { $0["name"] as? String == name && $0["baseURL"] as? String == address && $0["model"] as? String == model }),
                          let id = row["id"] as? String else { return false }
                    return ProviderKeyVault.records(scope: api.profileScope).contains { $0.id == id && $0.baseURL == address && $0.models == [model] && $0.key == key }
                }
                if api.engineID == "hermes" {
                    try await api.saveHermesProvider(id: nil, name: name, model: model, baseURL: address, key: key,
                                                     apiMode: "chat_completions", expectedScope: scope)
                    guard isCurrent(), api.nativeAuthScope == scope, !Task.isCancelled else { return false }
                    guard let row = api.hermesProviders.first(where: { $0["name"] as? String == name && $0["baseURL"] as? String == address && $0["model"] as? String == model }),
                          let id = row["id"] as? String else { return false }
                    return ProviderKeyVault.records(scope: api.profileScope).contains { $0.id == id && $0.baseURL == address && $0.models == [model] && $0.key == key }
                }
            } catch { return false }
            return false
        }
        let scope = store.menuReceiptScope
        let id = CustomProviderIdentifier.unique(name: name, occupied: Set(store.providers.map(\.id)).union([OmniRoutePriority.providerID]))
        let result = await store.createCustomProvider(.init(name: name, providerID: id, baseURL: address,
                                                            modelIDs: [model], apiKey: key, runtime: .chatCompletions),
                                                      expectedScope: scope)
        guard result, isCurrent(), scope == store.menuReceiptScope, !Task.isCancelled else { return false }
        return store.providers.contains { $0.id == id } && store.models.contains { $0.providerID == id && $0.id == model }
            && ProviderKeyVault.records(scope: store.storageScope).contains { $0.id == id && $0.baseURL == address && $0.models == [model] && $0.key == key }
    }
}
