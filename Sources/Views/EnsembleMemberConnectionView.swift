import SwiftUI
import UIKit

struct EnsembleMemberConnectionTarget: Identifiable {
    let program: String
    let scope: String
    let team: String
    let role: String
    var id: String { scope + "|" + team + "|" + role + "|" + program }
}

@MainActor
struct EnsembleMemberConnectionView: View {
    @ObservedObject var api: CodexGateway
    let target: EnsembleMemberConnectionTarget
    let title: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private struct Capability {
        let deviceAuth: Bool
        let customProvider: Bool
        let apiKey: Bool
        let accountLogin: Bool
        let catalog: Bool
        let providerSave: Bool
        let modelSelect: Bool
    }

    private struct LoginAttempt: Equatable {
        let id: String
        let code: String
    }

    private struct Provider: Identifiable {
        struct Model: Identifiable {
            let id: String
            let name: String
        }
        let id: String
        let name: String
        let configured: Bool?
        let models: [Model]
    }

    @State private var capability: Capability?
    @State private var capabilityChecked = false
    @State private var memberState = "unverified"
    @State private var busy = false
    @State private var errorText: String?
    @State private var notice: String?
    @State private var actionTask: Task<Void, Never>?
    @State private var attempt: LoginAttempt?
    @State private var abandonPrompt = false
    private enum CodexConnectionChoice: String { case chatgpt, custom }
    @State private var codexChoice: CodexConnectionChoice = .chatgpt
    @State private var codexProviderMode: String?
    @State private var codexCustomConfigured = false
    @State private var codexCustomURL = ""
    @State private var codexCustomModel = ""
    @State private var codexCustomKey = ""
    @State private var switchToChatGPT = false
    @State private var claudeConfigured: Bool?
    @State private var claudeKey = ""
    @State private var removeClaudeKey = false
    @State private var showClaudeAccountLogin = false
    @State private var providers: [Provider] = []
    @State private var selectedModel = ""
    @State private var search = ""
    @State private var showProviderEditor = false
    @State private var providerID = ""
    @State private var providerName = ""
    @State private var baseURL = ""
    @State private var providerModels = ""
    @State private var providerKey = ""

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var sameMemberScope: Bool {
        guard api.engineID == "ensemble", target.scope == api.profileScope + "|" + api.menuReceiptScope,
              target.team == api.model, ["main", "reviewer"].contains(target.role),
              let team = api.catalog(for: api.engineID).first(where: { ($0["model"] as? String) == target.team }),
              let members = team["openedEnsembleMembers"] as? [String], members.count == 2 else { return false }
        return members[target.role == "main" ? 0 : 1] == target.program
    }
    private var current: Bool { sameMemberScope && api.isNetworkActive && scenePhase == .active }
    private var loginPollKey: String { (attempt?.id ?? "") + "|" + String(scenePhase == .active) + "|" + String(api.isNetworkActive) }

    private var capabilityAvailable: Bool {
        guard let capability else { return false }
        switch target.program {
        case "codex": return capability.deviceAuth || capability.customProvider
        case "claude": return capability.apiKey || capability.accountLogin
        case "opencode": return capability.catalog || capability.providerSave
        default: return false
        }
    }
    private var stateTitle: String {
        switch memberState {
        case "authenticated": return t("Вход подтверждён", "Signed in", "Вхід підтверджено")
        case "apiConfigured": return t("API-ключ настроен", "API key configured", "API-ключ налаштовано")
        case "loginRequired": return t("Требуется вход", "Sign-in required", "Потрібен вхід")
        case "missingCLI": return t("Установка повреждена. Проверьте сервер.", "Installation needs repair. Check the server.", "Встановлення пошкоджено. Перевірте сервер.")
        case "notConfigured": return t("Не настроен", "Not configured", "Не налаштовано")
        default: return t("Вход не проверен", "Sign-in not verified", "Вхід не перевірено")
        }
    }
    private var requestIssue: String {
        t("Не удалось подтвердить результат. Проверьте состояние перед повтором.", "Could not confirm the result. Check the state before retrying.", "Не вдалося підтвердити результат. Перевірте стан перед повтором.")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: t("Только на этом сервере Ensemble", "Only on this Ensemble server", "Лише на цьому сервері Ensemble"))
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(verbatim: stateTitle).font(.subheadline).foregroundStyle(.secondary)
                    if busy { ProgressView() }
                }.listRowBackground(AppTheme.cardBackground)
                if capabilityAvailable, memberState != "missingCLI" {
                    if target.program == "codex" { codexContent }
                    else if target.program == "claude" { claudeContent }
                    else if target.program == "opencode" { openCodeContent }
                } else if capabilityChecked { fallbackContent }
                if let errorText {
                    Text(verbatim: errorText).font(.footnote).foregroundStyle(AppTheme.danger).listRowBackground(Color.clear)
                }
                if let notice {
                    Text(verbatim: notice).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
                if attempt != nil, errorText != nil {
                    Button(role: .destructive) { abandonPrompt = true } label: {
                        Text(verbatim: t("Закрыть без подтверждения отмены", "Close without confirming cancellation", "Закрити без підтвердження скасування"))
                    }.disabled(busy)
                }
                if attempt == nil {
                    Button { startAction { try await refresh() } } label: {
                        Label(t("Обновить состояние", "Refresh status", "Оновити стан"), systemImage: "arrow.clockwise")
                    }.disabled(busy || !current).listRowBackground(AppTheme.cardBackground)
                }
            }
            .settingsSurface()
            .navigationTitle(Text(verbatim: title)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("Закрыть", "Close", "Закрити")) {
                        if attempt == nil { dismiss() }
                        else if current { startAction { try await cancelLogin(); if attempt == nil { dismiss() } } }
                        else { abandonPrompt = true }
                    }.disabled(busy)
                }
            }
            .confirmationDialog(t("Удалить API-ключ Claude?", "Remove Claude API key?", "Видалити API-ключ Claude?"), isPresented: $removeClaudeKey, titleVisibility: .visible) {
                Button(t("Удалить", "Remove", "Видалити"), role: .destructive) { startAction { try await removeClaudeAPIKey() } }
                Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
            }
            .confirmationDialog(t("Отмену входа не удалось подтвердить. Код может оставаться действительным до истечения срока.", "Cancellation was not confirmed. The code may remain valid until expiry.", "Скасування входу не підтверджено. Код може залишатися дійсним до закінчення строку."), isPresented: $abandonPrompt, titleVisibility: .visible) {
                Button(t("Закрыть", "Close", "Закрити"), role: .destructive) { attempt = nil; dismiss() }
                Button(t("Остаться", "Stay", "Залишитися"), role: .cancel) {}
            }
        }
        .sheet(isPresented: $showClaudeAccountLogin, onDismiss: {
            if sameMemberScope && current { startAction { try await refresh() } }
        }) {
            ClaudeAccountLoginView(api: api, route: .ensemble) {
                try await refresh()
            }
        }
        .interactiveDismissDisabled(busy || attempt != nil)
        .task(id: String(scenePhase == .active) + "|" + String(api.isNetworkActive)) {
            guard sameMemberScope else { dismiss(); return }
            guard current, !capabilityChecked, attempt == nil, !busy else { return }
            busy = true
            defer { busy = false }
            do { try await refresh() }
            catch { if current && !Task.isCancelled { capabilityChecked = true; errorText = requestIssue } }
        }
        .task(id: loginPollKey) {
            guard scenePhase == .active, let id = attempt?.id else { return }
            for _ in 0..<300 {
                do { try await Task.sleep(nanoseconds: 2_000_000_000) }
                catch { return }
                guard sameMemberScope, scenePhase == .active, !Task.isCancelled, attempt?.id == id else { return }
                if busy || !api.isNetworkActive { continue }
                do {
                    let result = try await scopedCall("ensemble/codex/loginStatus", ["loginId": id])
                    guard attempt?.id == id, !busy else { continue }
                    try applyLoginResult(result, existingID: id)
                    if attempt == nil { return }
                } catch {
                    guard sameMemberScope, scenePhase == .active, !Task.isCancelled, attempt?.id == id else { return }
                    errorText = requestIssue
                    continue
                }
            }
        }
        .onChange(of: sameMemberScope) { active in
            if !active { actionTask?.cancel(); attempt = nil; claudeKey = ""; providerKey = ""; codexCustomKey = ""; dismiss() }
        }
        .onDisappear {
            actionTask?.cancel(); actionTask = nil; attempt = nil; claudeKey = ""; providerKey = ""; codexCustomKey = ""
        }
    }

    @ViewBuilder private var codexContent: some View {
        if capability?.customProvider == true {
            if let mode = codexProviderMode {
                Section {
                    LabeledContent(t("Активный способ", "Active mode", "Активний спосіб"),
                        value: mode == "custom" ? "Custom API" : "ChatGPT")
                    Picker(t("Способ подключения", "Connection method", "Спосіб підключення"), selection: $codexChoice) {
                        if capability?.deviceAuth == true { Text("ChatGPT").tag(CodexConnectionChoice.chatgpt) }
                        Text("Custom API").tag(CodexConnectionChoice.custom)
                    }
                    .pickerStyle(.segmented).disabled(busy || attempt != nil)
                }.listRowBackground(AppTheme.cardBackground)
                if codexChoice == .chatgpt {
                    if mode == "custom" {
                        Section {
                            Button(t("Переключиться на ChatGPT", "Switch to ChatGPT", "Перемкнутися на ChatGPT")) { switchToChatGPT = true }
                                .disabled(busy || !current)
                                .confirmationDialog(t("Переключить на ChatGPT? Сохранённый Custom API-ключ будет удалён. Вход ChatGPT сохранится.", "Switch to ChatGPT? The saved Custom API key will be removed. Existing ChatGPT sign-in is preserved.", "Перемкнутися на ChatGPT? Збережений Custom API-ключ буде видалено. Вхід ChatGPT збережеться."), isPresented: $switchToChatGPT, titleVisibility: .visible) {
                                    Button(t("Переключить", "Switch", "Перемкнути"), role: .destructive) { startAction { try await useCodexChatGPT() } }
                                    Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
                                }
                        }.listRowBackground(AppTheme.cardBackground)
                    } else if capability?.deviceAuth == true { codexDeviceContent }
                } else {
                    codexCustomContent
                }
            } else {
                Text(verbatim: t("Режим подключения не подтверждён. Обновите состояние.", "Connection mode not confirmed. Refresh status.", "Режим підключення не підтверджено. Оновіть стан."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else if capability?.deviceAuth == true { codexDeviceContent }
    }

    private var codexCustomContent: some View {
        Section {
            if codexProviderMode == "custom" && codexCustomConfigured {
                Text(verbatim: t("Custom API настроен. Доступность модели не проверялась.", "Custom API configured. Model availability has not been verified.", "Custom API налаштовано. Доступність моделі не перевірялась."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            TextField(t("HTTPS-адрес API", "HTTPS API address", "HTTPS-адреса API"), text: $codexCustomURL)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField(t("ID модели", "Model ID", "ID моделі"), text: $codexCustomModel)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField(t("API-ключ", "API key", "API-ключ"), text: $codexCustomKey)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            ProviderModelSuggestions(baseURL: codexCustomURL, key: codexCustomKey, mode: .openAI,
                models: $codexCustomModel, selectionLimit: 1, codexRules: true)
            Button(t("Сохранить и использовать", "Save and use", "Зберегти й використовувати")) { submitCodexCustom() }
                .disabled(!codexCustomCanSave)
        } header: { Text("Custom API") }
        footer: {
            Text(verbatim: t("Требуется Responses API. Запросы оплачиваются отдельно. Сохранение не выполняет пробный запрос к модели.", "Requires the Responses API. Requests are billed separately. Saving does not send a trial model request.", "Потрібен Responses API. Запити оплачуються окремо. Збереження не виконує пробний запит до моделі."))
        }.listRowBackground(AppTheme.cardBackground)
    }

    private var codexDeviceContent: some View {
        Section {
            if let attempt {
                Text(verbatim: attempt.code).font(.title.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity)
                Button { UIPasteboard.general.string = attempt.code } label: {
                    Label(t("Скопировать код", "Copy code", "Скопіювати код"), systemImage: "doc.on.doc")
                }
                Link(t("Ввести код в ChatGPT", "Enter code in ChatGPT", "Ввести код у ChatGPT"), destination: URL(string: "https://auth.openai.com/codex/device")!)
                Button(t("Проверить вход", "Check sign-in", "Перевірити вхід")) {
                    let id = attempt.id
                    startAction {
                        let result = try await scopedCall("ensemble/codex/loginStatus", ["loginId": id])
                        try applyLoginResult(result, existingID: id)
                    }
                }.disabled(busy || !current)
                Button(t("Отменить вход", "Cancel sign-in", "Скасувати вхід"), role: .destructive) {
                    startAction { try await cancelLogin() }
                }.disabled(busy || !current)
            } else if memberState != "authenticated" {
                Button {
                    startAction {
                        guard capability?.deviceAuth == true, capability?.customProvider != true || codexProviderMode == "chatgpt" else {
                            throw GatewayError("Unsupported login or wrong provider mode")
                        }
                        let result = try await scopedCall("ensemble/codex/loginStart", ["confirmed": true])
                        try applyLoginResult(result)
                    }
                } label: {
                    Label(t("Войти через ChatGPT", "Sign in with ChatGPT", "Увійти через ChatGPT"), systemImage: "person.crop.circle")
                }.disabled(busy || !current)
            } else {
                Text(verbatim: t("Аккаунт подключён на сервере Ensemble.", "Account connected on the Ensemble server.", "Акаунт підключено на сервері Ensemble."))
            }
        } header: { Text("ChatGPT") }
        .listRowBackground(AppTheme.cardBackground)
    }

    @ViewBuilder private var claudeContent: some View {
        if capability?.accountLogin == true {
            Section {
                Button {
                    showClaudeAccountLogin = true
                } label: {
                    Label(t("Войти через аккаунт Claude", "Sign in with Claude account", "Увійти через акаунт Claude"), systemImage: "person.crop.circle")
                }.disabled(busy || !current)
            } header: { Text("Claude") }
            .listRowBackground(AppTheme.cardBackground)
        }
        if capability?.apiKey == true {
        Section {
            if claudeConfigured == true {
                Text(verbatim: t("API-ключ настроен", "API key configured", "API-ключ налаштовано"))
            }
            ClaudeAPIKeyField(key: $claudeKey)
            Button(claudeConfigured == true ? t("Заменить API-ключ", "Replace API key", "Замінити API-ключ") : ClaudeAPIKeyField.loginTitle) {
                let key = claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
                claudeKey = ""
                startAction {
                    guard capability?.apiKey == true else { throw GatewayError("Unsupported login") }
                    let result = try await scopedCall("ensemble/claude/apiSave", ["key": key, "confirmed": true])
                    guard result["configured"] as? Bool == true else { throw GatewayError("Unconfirmed API key") }
                    claudeConfigured = true
                    notice = t("API-ключ подтверждён сервером.", "API key confirmed by the server.", "API-ключ підтверджено сервером.")
                    saveLocalKey(id: "ensemble-claude-api", name: "Anthropic", url: "https://api.anthropic.com", models: ["default"], key: key, runtime: "ensemble-claude-api")
                    await refreshMemberState()
                }
            }.disabled(busy || !current || !claudeKey.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("sk-ant-api") || claudeKey.count > 522)
            if claudeConfigured == true {
                Button(t("Удалить API-ключ", "Remove API key", "Видалити API-ключ"), role: .destructive) { removeClaudeKey = true }.disabled(busy)
            }
        } header: { Text("Anthropic API") }
        footer: {
            Text(verbatim: t("API оплачивается по тарифу Anthropic.", "API usage is billed by Anthropic.", "API оплачується за тарифом Anthropic."))
        }.listRowBackground(AppTheme.cardBackground)
        }
    }

    @ViewBuilder private var openCodeContent: some View {
        if capability?.catalog == true {
            let query = CatalogQuery(search)
            Section {
                CatalogSearchField(text: $search, placeholder: t("Поиск модели или провайдера", "Search model or provider", "Пошук моделі або провайдера"))
                if !selectedModel.isEmpty {
                    LabeledContent(t("Выбранная модель", "Selected model", "Вибрана модель"), value: selectedModel).font(.subheadline)
                }
                let matchingProviders = providers.filter { provider in
                    query.matches([provider.id, provider.name]) ||
                        provider.models.contains { query.matches([provider.id, provider.name, $0.id, $0.name]) }
                }
                ForEach(matchingProviders) { provider in
                    let matchesProvider = query.matches([provider.id, provider.name])
                    let models = provider.models.filter { matchesProvider || query.matches([provider.id, provider.name, $0.id, $0.name]) }
                    if query.isEmpty {
                        DisclosureGroup {
                            openCodeModelRows(models)
                        } label: { openCodeProviderLabel(provider) }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            openCodeProviderLabel(provider)
                            openCodeModelRows(models)
                        }
                    }
                }
                if !providers.isEmpty && matchingProviders.isEmpty {
                    Text(verbatim: t("Ничего не найдено", "No results", "Нічого не знайдено"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if providers.isEmpty { Text(verbatim: t("Сервер не вернул провайдеров.", "The server returned no providers.", "Сервер не повернув провайдерів.")).foregroundStyle(.secondary) }
            } header: { Text(verbatim: t("Модели OpenCode", "OpenCode models", "Моделі OpenCode")) }
            .listRowBackground(AppTheme.cardBackground)
        }
        if capability?.providerSave == true {
            Section {
                if showProviderEditor {
                    TextField(t("ID провайдера", "Provider ID", "ID провайдера"), text: $providerID).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField(t("Название", "Name", "Назва"), text: $providerName)
                    TextField(t("Публичный HTTPS-адрес API", "Public HTTPS API address", "Публічна HTTPS-адреса API"), text: $baseURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField(t("ID моделей через запятую", "Comma-separated model IDs", "ID моделей через кому"), text: $providerModels)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(t("API-ключ", "API key", "API-ключ"), text: $providerKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    ProviderModelSuggestions(baseURL: baseURL, key: providerKey, mode: .openAI, models: $providerModels, selectionLimit: 32)
                    Button(t("Сохранить провайдера", "Save provider", "Зберегти провайдера")) { submitProvider() }.disabled(!providerCanSave)
                    Button(t("Отмена", "Cancel", "Скасувати")) { clearProviderEditor() }.disabled(busy)
                } else {
                    Button { showProviderEditor = true } label: { Label(t("Добавить провайдера", "Add provider", "Додати провайдера"), systemImage: "plus.circle") }.disabled(busy || !current)
                }
            }.listRowBackground(AppTheme.cardBackground)
        } else {
            Text(verbatim: t("Добавление провайдеров пока доступно через CLI на этом сервере.", "Adding providers is currently available through the CLI on this server.", "Додавання провайдерів поки доступне через CLI на цьому сервері."))
                .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
        }
    }

    private func openCodeProviderLabel(_ provider: Provider) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: provider.name).font(.body.weight(.medium))
            Text(verbatim: provider.configured == true
                 ? t("Учётные данные сохранены", "Credentials saved", "Облікові дані збережено")
                 : provider.configured == false ? t("Учётные данные не сохранены", "No saved credentials", "Облікові дані не збережено")
                 : t("Статус не подтверждён", "Configuration not verified", "Стан не підтверджено"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func openCodeModelRows(_ models: [Provider.Model]) -> some View {
        ForEach(models) { model in
            Button {
                guard capability?.modelSelect == true else { return }
                startAction {
                    let result = try await scopedCall("ensemble/opencode/modelSelect", ["model": model.id, "confirmed": true])
                    guard result["selectedModel"] as? String == model.id else { throw GatewayError("Unconfirmed model") }
                    selectedModel = model.id
                }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: model.name).foregroundStyle(.primary)
                        if model.id != model.name { Text(verbatim: model.id).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 8)
                    if selectedModel == model.id { Image(systemName: "checkmark").foregroundStyle(.primary) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(busy || !current || capability?.modelSelect != true)
        }
        if models.isEmpty { Text(verbatim: t("Модели не найдены", "No models found", "Моделі не знайдено")).font(.caption).foregroundStyle(.secondary) }
    }

    private var fallbackContent: some View {
        Section {
            Text(verbatim: memberState == "missingCLI"
                ? t("Проверьте установку CLI на сервере Ensemble.", "Check the CLI installation on the Ensemble server.", "Перевірте встановлення CLI на сервері Ensemble.")
                : t("Сервер не подтвердил поддержку подключения в приложении. Обновите сервер Ensemble или настройте участника в его CLI.", "The server has not confirmed in-app account setup. Update the Ensemble server or configure the member in its CLI.", "Сервер не підтвердив підтримку підключення в застосунку. Оновіть сервер Ensemble або налаштуйте учасника в CLI."))
                .font(.footnote).foregroundStyle(.secondary)
            Link(t("Инструкция Ensemble", "Ensemble guide", "Інструкція Ensemble"), destination: URL(string: "https://michelhelsdingen.github.io/ensemble/getting-started")!)
        }.listRowBackground(AppTheme.cardBackground)
    }

    private var codexCustomCanSave: Bool {
        let models = ProviderModelDiscovery.ids(in: codexCustomModel)
        let key = codexCustomKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return current && !busy && attempt == nil && capability?.customProvider == true && codexProviderMode != nil
            && ProviderModelDiscovery.isCodexAddress(codexCustomURL)
            && models.count == 1 && models.allSatisfy(ProviderModelDiscovery.isCodexModel)
            && (4...4096).contains(key.utf8.count)
            && !key.unicodeScalars.contains(where: { $0.value <= 32 || $0.value == 127 })
            && !codexCustomURL.contains(key) && !codexCustomModel.contains(key)
    }

    private func applyCodexProviderStatus(_ result: CodexJSON) throws {
        guard current, let mode = result["mode"] as? String, let configured = result["configured"] as? Bool else {
            throw GatewayError("Unconfirmed provider status")
        }
        if mode == "custom", configured {
            let address = result["baseURL"] as? String ?? ""
            let model = result["model"] as? String ?? ""
            codexCustomURL = ProviderModelDiscovery.isCodexAddress(address) ? address : ""
            codexCustomModel = ProviderModelDiscovery.isCodexModel(model) ? model : ""
            codexChoice = .custom
        } else if mode == "chatgpt", !configured {
            codexCustomURL = ""; codexCustomModel = ""; codexChoice = capability?.deviceAuth == true ? .chatgpt : .custom
        } else { throw GatewayError("Invalid provider status") }
        codexCustomKey = ""; codexProviderMode = mode; codexCustomConfigured = configured
    }

    private func submitCodexCustom() {
        guard codexCustomCanSave, let model = ProviderModelDiscovery.ids(in: codexCustomModel).first else { return }
        let address = codexCustomURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = codexCustomKey.trimmingCharacters(in: .whitespacesAndNewlines)
        codexCustomKey = ""
        startAction {
            guard capability?.customProvider == true, attempt == nil, codexProviderMode != nil else { throw GatewayError("Unsupported provider setup") }
            codexProviderMode = nil; codexCustomConfigured = false
            let result = try await scopedCall("ensemble/codex/providerSave", ["baseURL": address, "model": model, "key": key, "confirmed": true])
            guard result["mode"] as? String == "custom", result["configured"] as? Bool == true,
                  result["model"] as? String == model else { throw GatewayError("Unconfirmed custom provider") }
            try applyCodexProviderStatus(result)
            notice = t("Настройки сохранены сервером. Доступность модели не проверялась.", "Server saved configuration. Model availability not verified.", "Налаштування збережено сервером. Доступність моделі не перевірялась.")
            if let exactURL = result["baseURL"] as? String, sameProviderEndpoint(exactURL, submitted: address) {
                saveLocalKey(id: "ensemble-codex-responses", name: "Codex Custom API", url: exactURL, models: [model], key: key, runtime: "ensemble-codex-responses")
            } else {
                errorText = t("Настройки сохранены, но адрес для резервной копии не подтверждён.", "Settings saved, but the backup endpoint was not confirmed.", "Налаштування збережено, але адресу резервної копії не підтверджено.")
            }
            await refreshMemberState()
        }
    }

    private func useCodexChatGPT() async throws {
        guard capability?.deviceAuth == true, capability?.customProvider == true, codexProviderMode == "custom", attempt == nil else {
            throw GatewayError("Unsupported provider mode switch")
        }
        codexProviderMode = nil; codexCustomConfigured = false; codexCustomKey = ""
        let result = try await scopedCall("ensemble/codex/providerUseChatGPT", ["confirmed": true])
        guard result["mode"] as? String == "chatgpt", result["configured"] as? Bool == false else { throw GatewayError("Unconfirmed mode switch") }
        try applyCodexProviderStatus(result)
        removeLocalKey("ensemble-codex-responses")
        await refreshMemberState()
    }

    private var providerCanSave: Bool {
        let id = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        let models = ProviderModelDiscovery.ids(in: providerModels)
        return current && !busy && capability?.providerSave == true
            && id.range(of: "^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,79}$", options: .regularExpression) != nil
            && !["__proto__", "constructor", "prototype", "opencode", "openai", "chatgpt"].contains(id.lowercased())
            && !providerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && ProviderModelDiscovery.endpoint(baseURL, mode: .openAI) != nil
            && !models.isEmpty && models.count <= 32
            && !providerKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func startAction(_ operation: @escaping @MainActor () async throws -> Void) {
        guard current, !busy else { return }
        actionTask?.cancel()
        busy = true; errorText = nil; notice = nil
        actionTask = Task { @MainActor in
            defer { busy = false; actionTask = nil }
            do { try await operation() }
            catch { if current && !Task.isCancelled { errorText = requestIssue } }
        }
    }

    private func scopedCall(_ method: String, _ params: CodexJSON = [:]) async throws -> CodexJSON {
        guard current, !Task.isCancelled else { throw CancellationError() }
        let result = try await api.call(method, params, allowWakeRetry: false)
        guard current, !Task.isCancelled else { throw CancellationError() }
        return result
    }

    private func refresh() async throws {
        capability = nil; capabilityChecked = false
        defer { capabilityChecked = true }
        claudeConfigured = nil; providers = []; selectedModel = ""
        codexProviderMode = nil; codexCustomConfigured = false; codexCustomKey = ""
        await refreshMemberState()
        let result = try await scopedCall("ensemble/memberCapabilities")
        guard result["managed"] as? Bool == true,
              let members = result["members"] as? [CodexJSON],
              let entry = members.first(where: { $0["program"] as? String == target.program }) else {
            capabilityChecked = true; return
        }
        capability = Capability(deviceAuth: entry["deviceAuth"] as? Bool == true,
            customProvider: entry["customProvider"] as? Bool == true, apiKey: entry["apiKey"] as? Bool == true, accountLogin: entry["accountLogin"] as? Bool == true, catalog: entry["catalog"] as? Bool == true,
            providerSave: entry["providerSave"] as? Bool == true, modelSelect: entry["modelSelect"] as? Bool == true)
        capabilityChecked = true
        if target.program == "codex", capability?.customProvider == true {
            let status = try await scopedCall("ensemble/codex/providerStatus")
            try applyCodexProviderStatus(status)
        } else if target.program == "claude", capability?.apiKey == true {
            let status = try await scopedCall("ensemble/claude/apiStatus")
            claudeConfigured = status["configured"] as? Bool
        } else if target.program == "opencode", capability?.catalog == true {
            try await refreshOpenCodeCatalog()
        }
    }

    private func refreshMemberState() async {
        memberState = "unverified"
        guard let result = try? await scopedCall("ensemble/memberStatus"),
              let rows = result["members"] as? [CodexJSON],
              let member = rows.first(where: { $0["program"] as? String == target.program }),
              let state = member["state"] as? String else { return }
        memberState = state == "unverified" && member["apiConfigured"] as? Bool == true ? "apiConfigured" : state
    }

    private func applyLoginResult(_ result: CodexJSON, existingID: String? = nil) throws {
        guard current, !Task.isCancelled, let state = result["state"] as? String else { throw GatewayError("Invalid login result") }
        if let existingID {
            guard attempt?.id == existingID, result["loginId"] == nil || result["loginId"] as? String == existingID else { return }
        }
        switch state {
        case "awaitingApproval":
            if existingID != nil { errorText = nil; return }
            guard let id = result["loginId"] as? String,
                  id.range(of: "^[A-Za-z0-9_-]{1,100}$", options: .regularExpression) != nil,
                  let code = result["userCode"] as? String,
                  code.range(of: "^[A-Za-z0-9-]{4,32}$", options: .regularExpression) != nil,
                  result["verificationUrl"] == nil || result["verificationUrl"] as? String == "https://auth.openai.com/codex/device" else {
                throw GatewayError("Invalid login challenge")
            }
            attempt = LoginAttempt(id: id, code: code)
        case "authenticated":
            attempt = nil; memberState = "authenticated"; errorText = nil
            notice = t("Вход подтверждён сервером.", "Sign-in confirmed by the server.", "Вхід підтверджено сервером.")
        case "cancelled":
            attempt = nil; memberState = "unverified"; errorText = nil
            notice = t("Вход отменён.", "Sign-in cancelled.", "Вхід скасовано.")
        case "expired", "failed":
            attempt = nil; memberState = "unverified"
            errorText = state == "expired" ? t("Срок действия кода истёк.", "The code expired.", "Строк дії коду закінчився.")
                : t("Вход не завершён.", "Sign-in failed.", "Вхід не завершено.")
        default: throw GatewayError("Unknown login status")
        }
    }

    private func cancelLogin() async throws {
        guard let id = attempt?.id else { return }
        let result = try await scopedCall("ensemble/codex/loginCancel", ["loginId": id, "confirmed": true])
        try applyLoginResult(result, existingID: id)
        guard attempt == nil else { throw GatewayError("Unconfirmed cancellation") }
    }

    private func removeClaudeAPIKey() async throws {
        guard capability?.apiKey == true else { throw GatewayError("Unsupported operation") }
        let result = try await scopedCall("ensemble/claude/apiRemove", ["confirmed": true])
        guard result["configured"] as? Bool == false else { throw GatewayError("Unconfirmed removal") }
        claudeConfigured = false
        removeLocalKey("ensemble-claude-api")
        await refreshMemberState()
    }

    private func refreshOpenCodeCatalog() async throws {
        guard capability?.catalog == true else { throw GatewayError("Unsupported catalog") }
        let result = try await scopedCall("ensemble/opencode/catalog")
        guard let rows = result["providers"] as? [CodexJSON] else { throw GatewayError("Invalid catalog") }
        var seenProviders = Set<String>()
        providers = rows.compactMap { row -> Provider? in
            guard let id = row["id"] as? String, !id.isEmpty, seenProviders.insert(id).inserted else { return nil }
            var seenModels = Set<String>()
            let models = (row["models"] as? [CodexJSON] ?? []).compactMap { model -> Provider.Model? in
                guard let modelID = model["id"] as? String, modelID.hasPrefix(id + "/"), seenModels.insert(modelID).inserted else { return nil }
                return Provider.Model(id: modelID, name: model["name"] as? String ?? modelID)
            }.sorted { menuNameOrder($0.name, $0.id, $1.name, $1.id) }
            return Provider(id: id, name: row["name"] as? String ?? id, configured: row["configured"] as? Bool, models: models)
        }.sorted { menuNameOrder($0.name, $0.id, $1.name, $1.id) }
        let reportedSelection = result["selectedModel"] as? String ?? ""
        selectedModel = providers.contains { provider in provider.models.contains { $0.id == reportedSelection } } ? reportedSelection : ""
    }

    private func submitProvider() {
        guard providerCanSave else { return }
        let id = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let models = ProviderModelDiscovery.ids(in: providerModels)
        let key = providerKey.trimmingCharacters(in: .whitespacesAndNewlines)
        providerKey = ""
        startAction {
            guard capability?.providerSave == true else { throw GatewayError("Unsupported provider setup") }
            let result = try await scopedCall("ensemble/opencode/providerSave", ["providerID": id, "name": name, "baseURL": address, "models": models, "key": key, "confirmed": true])
            guard result["configured"] as? Bool == true else { throw GatewayError("Unconfirmed provider setup") }
            clearProviderEditor()
            notice = t("Провайдер сохранён сервером.", "Provider saved by the server.", "Провайдер збережено сервером.")
            if result["providerID"] as? String == id, let exactURL = result["baseURL"] as? String,
               let confirmedModels = result["models"] as? [String], confirmedModels == models,
               sameProviderEndpoint(exactURL, submitted: address) {
                saveLocalKey(id: "ensemble-opencode-" + id, name: name, url: exactURL, models: confirmedModels, key: key, runtime: "ensemble-opencode")
            } else {
                errorText = t("Провайдер сохранён на сервере, но данные для резервной копии не подтверждены.", "The provider is saved, but backup details were not confirmed.", "Провайдер збережено на сервері, але дані резервної копії не підтверджено.")
            }
            if capability?.catalog == true { try await refreshOpenCodeCatalog() }
        }
    }

    private func sameProviderEndpoint(_ received: String, submitted: String) -> Bool {
        guard let a = URLComponents(string: received), let b = URLComponents(string: submitted),
              a.scheme?.lowercased() == "https", b.scheme?.lowercased() == "https",
              a.user == nil, b.user == nil, a.password == nil, b.password == nil,
              a.query == nil, b.query == nil, a.fragment == nil, b.fragment == nil,
              let ah = a.host?.lowercased(), let bh = b.host?.lowercased(), ah == bh,
              (a.port ?? 443) == (b.port ?? 443) else { return false }
        func trimmedPath(_ endpoint: URLComponents) -> String {
            var value = endpoint.percentEncodedPath
            while value.hasSuffix("/") { value.removeLast() }
            return value
        }
        return trimmedPath(a) == trimmedPath(b)
    }

    private func saveLocalKey(id: String, name: String, url: String, models: [String], key: String, runtime: String) {
        guard sameMemberScope, !api.profileScope.isEmpty else {
            errorText = t("Ключ сохранён на сервере, резервная копия недоступна.", "The server saved the key, but backup is unavailable.", "Ключ збережено на сервері, резервна копія недоступна.")
            return
        }
        if !ProviderKeyVault.save(scope: api.profileScope, record: .init(id: id, name: name, baseURL: url, models: models, key: key, runtime: runtime)) {
            errorText = t("Ключ сохранён на сервере, но резервная копия Keychain не удалась.", "The server saved the key, but Keychain backup failed.", "Ключ збережено на сервері, але резервне копіювання Keychain не вдалося.")
        }
    }

    private func removeLocalKey(_ id: String) {
        guard sameMemberScope, !api.profileScope.isEmpty else { return }
        ProviderKeyVault.remove(scope: api.profileScope, id: id)
        if ProviderKeyVault.records(scope: api.profileScope).contains(where: { $0.id == id }) {
            errorText = t("Ключ удалён на сервере, но резервная копия в Keychain не очищена.", "The key was removed on the server, but the Keychain backup was not cleared.", "Ключ видалено на сервері, але резервну копію в Keychain не очищено.")
        }
    }

    private func clearProviderEditor() {
        providerID = ""; providerName = ""; baseURL = ""; providerModels = ""; providerKey = ""; showProviderEditor = false
    }
}
