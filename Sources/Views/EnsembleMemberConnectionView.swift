import SwiftUI
import UIKit

enum EnsembleMemberConnectionMode: String {
    case providers, customAPI, account, manage, oauth
}

struct EnsembleMemberConnectionTarget: Identifiable {
    let program: String
    let scope: String
    let team: String
    let role: String
    let mode: EnsembleMemberConnectionMode
    let providerID: String?
    init(program: String, scope: String, team: String, role: String, mode: EnsembleMemberConnectionMode = .manage, providerID: String? = nil) {
        self.program = program; self.scope = scope; self.team = team; self.role = role; self.mode = mode; self.providerID = providerID
    }
    var id: String { scope + "|" + team + "|" + role + "|" + program + "|" + mode.rawValue + "|" + (providerID ?? "") }
}

@MainActor
struct EnsembleMemberConnectionView: View {
    @ObservedObject var api: CodexGateway
    let target: EnsembleMemberConnectionTarget
    let title: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private struct Capability {
        let deviceAuth: Bool
        let customProvider: Bool
        let apiKey: Bool
        let accountLogin: Bool
        let catalog: Bool
        let providerSave: Bool
        let providerEdit: Bool
        let nativeProviderSave: Bool
    }

    private struct LoginAttempt: Equatable {
        let id: String
        let code: String
    }

    private struct AvailableProvider: Identifiable {
        let id: String
        let name: String
        let baseURL: String
        let native: Bool
        let credentialMode: String
        let connectable: Bool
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
    @State private var pageMode: EnsembleMemberConnectionMode?
    @State private var codexProviderMode: String?
    @State private var codexCustomConfigured = false
    @State private var codexCustomURL = ""
    @State private var codexCustomModel = ""
    @State private var codexCustomKey = ""
    @State private var switchToChatGPT = false
    @State private var claudeConfigured: Bool?
    @State private var claudeKey = ""
    @State private var removeClaudeKey = false
    @State private var availableProviders: [AvailableProvider] = []
    @State private var providerCatalogSource = ""
    @State private var search = ""
    @State private var showProviderEditor = false
    @State private var knownProviderIDs = Set<String>()
    @State private var providerPreset: AvailableProvider?
    @State private var originalProviderURL: String?
    @State private var providerSaved = false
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
    private var mode: EnsembleMemberConnectionMode { pageMode ?? target.mode }
    private var updatingOpenCode: Bool { target.program == "opencode" && mode == .manage && target.providerID != nil }
    private var editingOpenCode: Bool { target.program == "opencode" && (mode == .customAPI || showProviderEditor || updatingOpenCode) }
    private var savingForm: Bool { editingOpenCode || mode == .customAPI }
    private var pageTitle: String {
        if editingOpenCode { return providerPreset?.name ?? "Custom Key" }
        if mode == .providers && target.program == "opencode" { return t("Провайдеры", "Providers", "Провайдери") }
        if mode == .customAPI { return "Custom Key" }
        if mode == .account { return target.program == "codex" ? "ChatGPT" : "Claude Code" }
        return title
    }
    private var loginPollKey: String { (attempt?.id ?? "") + "|" + String(scenePhase == .active) + "|" + String(api.isNetworkActive) }

    private var capabilityAvailable: Bool {
        guard let capability else { return false }
        switch target.program {
        case "codex": return capability.deviceAuth || capability.customProvider
        case "claude": return capability.apiKey || capability.accountLogin
        case "opencode": return capability.catalog || capability.providerSave || capability.providerEdit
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
        if mode == .oauth {
            ProviderOAuthCatalogView(api: api, member: target.program, ensembleTarget: target,
                                     scope: target.id, currentScope: { sameMemberScope ? target.id : "" },
                                     onAccount: { if current { pageMode = .account } })
        } else if target.program == "claude" && mode == .account {
            if sameMemberScope {
                ClaudeAccountLoginView(api: api, route: .ensemble) {
                    guard sameMemberScope && current else { throw CancellationError() }
                }
                .onChange(of: sameMemberScope) { active in if !active { dismiss() } }
            } else {
                Color.clear.onAppear { dismiss() }
            }
        } else {
            memberBody
        }
    }

    private var memberBody: some View {
        NavigationStack {
            List {
                if busy && !capabilityChecked {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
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
                if attempt == nil && ((errorText != nil && !providerSaved) || (capabilityChecked && !capabilityAvailable) || (!savingForm && mode == .manage)) {
                    Button { startAction { try await refresh() } } label: {
                        Label(t("Обновить состояние", "Refresh status", "Оновити стан"), systemImage: "arrow.clockwise")
                    }.disabled(busy || !current).listRowBackground(AppTheme.cardBackground)
                }
            }
            .settingsSurface()
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Text(verbatim: pageTitle)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if attempt == nil {
                            if showProviderEditor && mode == .providers { clearProviderEditor() }
                            else { dismiss() }
                        }
                        else if current { startAction { try await cancelLogin(); if attempt == nil { dismiss() } } }
                        else { abandonPrompt = true }
                    } label: { Text(savingForm ? t("Отмена", "Cancel", "Скасувати") : t("Закрыть", "Close", "Закрити")).accentActionForeground(minimumContrast: 4.5) }.disabled(busy)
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
        if mode == .customAPI, capability?.customProvider == true {
            codexCustomContent
        } else if mode == .account, capability?.deviceAuth == true {
            if codexProviderMode == "custom" && capability?.customProvider == true {
                Section {
                    Text(verbatim: t("Сейчас используется Custom API. Для входа через ChatGPT сначала переключите способ подключения.", "Custom API is active. Switch connection mode before signing in with ChatGPT.", "Зараз використовується Custom API. Спочатку перемкніть спосіб підключення."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(t("Переключиться на ChatGPT", "Switch to ChatGPT", "Перемкнутися на ChatGPT")) { switchToChatGPT = true }
                        .disabled(busy || !current)
                        .confirmationDialog(t("Переключить на ChatGPT? Сохранённый Custom API-ключ будет удалён. Вход ChatGPT сохранится.", "Switch to ChatGPT? The saved Custom API key will be removed. Existing ChatGPT sign-in is preserved.", "Перемкнутися на ChatGPT? Збережений Custom API-ключ буде видалено. Вхід ChatGPT збережеться."), isPresented: $switchToChatGPT, titleVisibility: .visible) {
                            Button(t("Переключить", "Switch", "Перемкнути"), role: .destructive) { startAction { try await useCodexChatGPT() } }
                            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
                        }
                }.listRowBackground(AppTheme.cardBackground)
            } else if capability?.customProvider != true || codexProviderMode == "chatgpt" {
                codexDeviceContent
            } else {
                Text(verbatim: t("Режим подключения не подтверждён. Обновите состояние.", "Connection mode not confirmed. Refresh status.", "Режим підключення не підтверджено. Оновіть стан."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else if mode == .manage {
            Section {
                if capability?.deviceAuth == true {
                    connectionRow("ChatGPT", subtitle: codexProviderMode == "custom" ? nil : stateTitle, symbol: "person.crop.circle") { pageMode = .account }
                }
                if capability?.customProvider == true {
                    connectionRow("Custom Key", subtitle: codexCustomConfigured ? t("Настроен", "Configured", "Налаштовано") : nil, symbol: "key.horizontal") { pageMode = .customAPI }
                }
                connectionRow("OAuth", symbol: "person.crop.circle.badge.checkmark") { pageMode = .oauth }
            }.listRowBackground(AppTheme.cardBackground)
        } else {
            fallbackContent
        }
    }

    @ViewBuilder private func connectionRow(_ title: String, subtitle: String? = nil, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 42, height: 42)
                    .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk)
                    if let subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy || !current)
    }

    private var codexCustomContent: some View {
        CustomKeyFormSection {
                CustomKeyField("HTTPS · Responses API") {
                    TextField("https://…", text: $codexCustomURL)
                        .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                CustomKeyField(t("API-ключ", "API key", "API-ключ")) {
                    SecureField(t("API-ключ", "API key", "API-ключ"), text: $codexCustomKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.password)
                }
                CustomKeyField(t("ID модели", "Model ID", "ID моделі")) {
                    TextField("model-1.0", text: $codexCustomModel, axis: .vertical)
                        .lineLimit(1...3).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if ProviderModelDiscovery.isCodexAddress(codexCustomURL) {
                    ProviderModelSuggestions(baseURL: codexCustomURL, key: codexCustomKey, mode: .openAI,
                        models: $codexCustomModel, selectionLimit: 1, codexRules: true)
                }
                CustomKeySaveButton(enabled: codexCustomCanSave, busy: busy) { submitCodexCustom() }
        }
    }

    private var codexDeviceContent: some View {
        Section {
            if let attempt {
                Text(verbatim: t("Введите код на официальной странице OpenAI, затем вернитесь в приложение.", "Enter the code on the official OpenAI page, then return to the app.", "Введіть код на офіційній сторінці OpenAI, потім поверніться до застосунку."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim: attempt.code).font(.largeTitle.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity)
                WelcomeAction(title: t("Скопировать код и открыть ChatGPT", "Copy code and open ChatGPT", "Скопіювати код і відкрити ChatGPT")) {
                    UIPasteboard.general.string = attempt.code
                    if let url = URL(string: "https://auth.openai.com/codex/device") { openURL(url) }
                }.listRowSeparator(.hidden)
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
                WelcomeAction(title: t("Войти через ChatGPT", "Sign in with ChatGPT", "Увійти через ChatGPT")) {
                    startAction {
                        guard capability?.deviceAuth == true, capability?.customProvider != true || codexProviderMode == "chatgpt" else {
                            throw GatewayError("Unsupported login or wrong provider mode")
                        }
                        let result = try await scopedCall("ensemble/codex/loginStart", ["confirmed": true])
                        try applyLoginResult(result)
                    }
                }.disabled(busy || !current)
            } else {
                Label(t("Вход подтверждён", "Signed in", "Вхід підтверджено"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.accent)
            }
        }
        .listRowBackground(AppTheme.cardBackground)
    }

    @ViewBuilder private var claudeContent: some View {
        if mode == .manage {
            Section {
                if capability?.accountLogin == true {
                    connectionRow("Claude Code", subtitle: claudeConfigured == true ? nil : stateTitle, symbol: "person.crop.circle") { pageMode = .account }
                }
                if capability?.apiKey == true {
                    connectionRow("Anthropic API", subtitle: claudeConfigured == true ? t("Настроен", "Configured", "Налаштовано") : nil, symbol: "key.horizontal") { pageMode = .customAPI }
                }
                connectionRow("OAuth", symbol: "person.crop.circle.badge.checkmark") { pageMode = .oauth }
            }.listRowBackground(AppTheme.cardBackground)
        } else if mode == .customAPI && capability?.apiKey == true {
            CustomKeyFormSection {
                CustomKeyField(t("API-ключ", "API key", "API-ключ")) {
                    SecureField("sk-ant-api…", text: $claudeKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.password)
                }
                CustomKeySaveButton(enabled: current && !busy && claudeKey.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("sk-ant-api") && claudeKey.count <= 522, busy: busy) {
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
                    if errorText == nil { dismiss() }
                }
                }
                if claudeConfigured == true {
                    Button(t("Удалить API-ключ", "Remove API key", "Видалити API-ключ"), role: .destructive) { removeClaudeKey = true }.disabled(busy)
                }
            }
        } else { fallbackContent }
    }

    @ViewBuilder private var openCodeContent: some View {
        if updatingOpenCode {
            if capability?.providerEdit == true {
                if originalProviderURL != nil { openCodeEditor }
                else if busy { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                else {
                    Text(verbatim: t("Настройки провайдера недоступны.", "Provider settings are unavailable.", "Налаштування провайдера недоступні."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text(verbatim: t("Редактирование провайдера на этом сервере не поддерживается.", "Provider editing is not supported on this server.", "Редагування провайдера на цьому сервері не підтримується."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else if editingOpenCode && capability?.providerSave == true {
            openCodeEditor
        } else if mode == .providers && capability?.catalog == true {
            providerPicker
        } else if mode == .manage {
            Text(verbatim: t("Выберите конкретного провайдера в меню моделей.", "Select a specific provider from the models menu.", "Виберіть конкретного провайдера в меню моделей."))
                .font(.footnote).foregroundStyle(.secondary)
        } else { fallbackContent }
    }

    private var providerPicker: some View {
        let query = CatalogQuery(search)
        let matches = availableProviders.filter { query.matches([$0.id, $0.name, $0.baseURL]) }
        return Group {
            CatalogSearchRow(text: $search, placeholder: t("Поиск провайдера", "Search provider", "Пошук провайдера"))
            Section {
                ForEach(matches) { preset in
                    let supported = preset.connectable && (preset.native ? capability?.nativeProviderSave == true : capability?.providerSave == true)
                    connectionRow(preset.name, subtitle: providerSubtitle(preset, supported: supported), symbol: "server.rack") {
                        guard supported else { return }
                        providerPreset = preset; providerID = preset.id; providerName = preset.name
                        baseURL = preset.baseURL; providerModels = ""; providerKey = ""
                        showProviderEditor = true
                    }
                    .disabled(!supported)
                }
                if matches.isEmpty {
                    Text(verbatim: availableProviders.isEmpty
                        ? t("Нет доступных провайдеров. Используйте Custom Key или обновите сервер.", "No available providers. Use Custom Key or update the server.", "Немає доступних провайдерів. Використайте Custom Key або оновіть сервер.")
                        : t("Ничего не найдено", "No results", "Нічого не знайдено"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.listRowBackground(AppTheme.cardBackground)
            if providerCatalogSource == "presets" {
                Text(verbatim: t("Показан резервный список. Полный каталог OpenCode на сервере недоступен.", "Showing fallback providers. The server’s full OpenCode catalog is unavailable.", "Показано резервний список. Повний каталог OpenCode на сервері недоступний."))
                    .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
            }
        }
    }

    private func providerSubtitle(_ preset: AvailableProvider, supported: Bool) -> String {
        if supported { return URL(string: preset.baseURL)?.host ?? preset.id }
        if preset.credentialMode == "oauth" { return t("OAuth · через CLI", "OAuth · via CLI", "OAuth · через CLI") }
        if preset.credentialMode == "nativeKey" || preset.credentialMode == "apiKey" { return t("API-ключ · через CLI", "API key · via CLI", "API-ключ · через CLI") }
        return t("Настройка через CLI", "Setup via CLI", "Налаштування через CLI")
    }

    private var canRetainProviderKey: Bool {
        guard updatingOpenCode, let originalProviderURL else { return false }
        return sameProviderEndpoint(originalProviderURL, submitted: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var openCodeEditor: some View {
        CustomKeyFormSection {
                if providerPreset == nil {
                    CustomKeyField(t("Название", "Name", "Назва")) {
                        TextField(t("Мой сервер", "My server", "Мій сервер"), text: $providerName)
                            .textInputAutocapitalization(.words)
                    }
                }
                CustomKeyField(providerPreset?.native == true ? "HTTPS" : "HTTPS · Chat Completions") {
                    if providerPreset != nil {
                        Text(verbatim: baseURL).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true).accessibilityValue(Text(verbatim: baseURL))
                    } else {
                        TextField("https://…", text: $baseURL)
                            .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                CustomKeyField(t("API-ключ", "API key", "API-ключ")) {
                    SecureField(canRetainProviderKey ? t("Новый ключ (необязательно)", "New key (optional)", "Новий ключ (необов’язково)") : t("API-ключ", "API key", "API-ключ"), text: $providerKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.password)
                }
                if providerPreset?.native != true {
                    CustomKeyField(t("Модели", "Models", "Моделі")) {
                        TextField("model-1.0, model-4.5", text: $providerModels, axis: .vertical)
                            .lineLimit(2...6).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    if ProviderModelDiscovery.endpoint(baseURL, mode: .openAI) != nil {
                        ProviderModelSuggestions(baseURL: baseURL, key: providerKey, mode: .openAI, models: $providerModels, selectionLimit: 32)
                    }
                }
                CustomKeySaveButton(enabled: providerCanSave, busy: busy) { submitProvider() }
        }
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
        return current && !busy && !providerSaved && attempt == nil && capability?.customProvider == true && codexProviderMode != nil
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
        } else if mode == "chatgpt", !configured {
            codexCustomURL = ""; codexCustomModel = ""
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
            providerSaved = true
            notice = t("Настройки сохранены сервером. Доступность модели не проверялась.", "Server saved configuration. Model availability not verified.", "Налаштування збережено сервером. Доступність моделі не перевірялась.")
            if let exactURL = result["baseURL"] as? String, sameProviderEndpoint(exactURL, submitted: address) {
                saveLocalKey(id: "ensemble-codex-responses", name: "Codex Custom API", url: exactURL, models: [model], key: key, runtime: "ensemble-codex-responses")
            } else {
                errorText = t("Настройки сохранены, но адрес для резервной копии не подтверждён.", "Settings saved, but the backup endpoint was not confirmed.", "Налаштування збережено, але адресу резервної копії не підтверджено.")
            }
            await refreshMemberState()
            if errorText == nil { dismiss() }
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

    private var resolvedProviderID: String {
        if updatingOpenCode || providerPreset != nil { return providerID }
        return CustomProviderIdentifier.unique(name: providerName, occupied: knownProviderIDs)
    }

    private var providerCanSave: Bool {
        let id = resolvedProviderID.trimmingCharacters(in: .whitespacesAndNewlines)
        let models = ProviderModelDiscovery.ids(in: providerModels)
        let name = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = providerKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let preset = providerPreset, preset.native {
            return current && !busy && !providerSaved && capability?.nativeProviderSave == true
                && preset.connectable && id == preset.id && address == preset.baseURL && !updatingOpenCode
                && (4...4096).contains(key.utf8.count)
                && !key.unicodeScalars.contains(where: { $0.value <= 32 || $0.value == 127 })
                && !([id, name, address]).contains(where: { $0.contains(key) })
        }
        guard current, !busy, !providerSaved,
              (updatingOpenCode ? capability?.providerEdit == true : capability?.providerSave == true),
              id.range(of: "^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,79}$", options: .regularExpression) != nil,
              !["__proto__", "constructor", "prototype", "opencode", "openai", "chatgpt"].contains(id.lowercased()),
              !name.isEmpty, name.count <= 100,
              ProviderModelDiscovery.endpoint(address, mode: .openAI) != nil,
              !models.isEmpty, models.count <= 32,
              models.allSatisfy({ $0.range(of: "^[A-Za-z0-9][A-Za-z0-9._:/+@-]{0,159}$", options: .regularExpression) != nil }) else { return false }
        if updatingOpenCode {
            guard id == target.providerID, let originalProviderURL else { return false }
            if key.isEmpty { return sameProviderEndpoint(originalProviderURL, submitted: address) }
        }
        return (4...4096).contains(key.utf8.count)
            && !key.unicodeScalars.contains(where: { $0.value <= 32 || $0.value == 127 })
            && !([id, name, address] + models).contains(where: { $0.contains(key) })
    }

    private func startAction(_ operation: @escaping @MainActor () async throws -> Void) {
        guard current, !busy else { return }
        actionTask?.cancel()
        busy = true; errorText = nil; notice = nil
        actionTask = Task { @MainActor in
            defer { busy = false; actionTask = nil }
            do { try await operation() }
            catch {
                if current && !Task.isCancelled {
                    errorText = editingOpenCode && !updatingOpenCode && providerPreset == nil
                        ? t("Не удалось сохранить провайдера. Проверьте настройки или выберите другое название.", "Could not save provider. Check settings or choose a different name.", "Не вдалося зберегти провайдера. Перевірте налаштування або виберіть іншу назву.")
                        : requestIssue
                }
            }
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
        claudeConfigured = nil; availableProviders = []; providerCatalogSource = ""; originalProviderURL = nil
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
            providerSave: entry["providerSave"] as? Bool == true, providerEdit: entry["providerEdit"] as? Bool == true,
            nativeProviderSave: entry["nativeProviderSave"] as? Bool == true)
        capabilityChecked = true
        if target.program == "codex", capability?.customProvider == true {
            let status = try await scopedCall("ensemble/codex/providerStatus")
            try applyCodexProviderStatus(status)
        } else if target.program == "claude", capability?.apiKey == true {
            let status = try await scopedCall("ensemble/claude/apiStatus")
            claudeConfigured = status["configured"] as? Bool
        } else if target.program == "opencode" {
            if updatingOpenCode {
                if capability?.providerEdit == true { try await refreshOpenCodeProviderDetails() }
            } else if capability?.catalog == true {
                if mode == .providers { try await refreshOpenCodeCatalog() }
                else if mode == .customAPI { try? await refreshOpenCodeCatalog() }
            }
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
            dismiss()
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
        let configuredIDs = Set(rows.compactMap { row -> String? in
            row["configured"] as? Bool == true ? row["id"] as? String : nil
        })
        knownProviderIDs = Set(rows.compactMap { $0["id"] as? String })
        var seenAvailable = Set<String>()
        providerCatalogSource = result["catalogSource"] as? String ?? "presets"
        availableProviders = (result["availableProviders"] as? [CodexJSON] ?? []).compactMap { row -> AvailableProvider? in
            guard let id = row["id"] as? String,
                  id.range(of: "^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,79}$", options: .regularExpression) != nil,
                  !["__proto__", "constructor", "prototype"].contains(id.lowercased()),
                  !configuredIDs.contains(id),
                  let name = row["name"] as? String, !name.isEmpty, name.count <= 100,
                  seenAvailable.insert(id).inserted else { return nil }
            let baseURL = row["baseURL"] as? String ?? ""
            let native = row["native"] as? Bool == true
            let connectable = (row["connectable"] as? Bool ?? !baseURL.isEmpty)
                && (native || !["opencode", "openai", "chatgpt"].contains(id.lowercased()))
                && ProviderModelDiscovery.endpoint(baseURL, mode: .openAI) != nil
            return AvailableProvider(id: id, name: name, baseURL: baseURL, native: native,
                credentialMode: row["credentialMode"] as? String ?? "apiKey", connectable: connectable)
        }.sorted { menuNameOrder($0.name, $0.id, $1.name, $1.id) }
        knownProviderIDs.formUnion(availableProviders.map(\.id))
    }

    private func refreshOpenCodeProviderDetails() async throws {
        guard updatingOpenCode, capability?.providerEdit == true,
              let id = target.providerID else { throw GatewayError("Unsupported provider editing") }
        let result = try await scopedCall("ensemble/opencode/providerDetails", ["providerID": id])
        guard result["configured"] as? Bool == true, result["providerID"] as? String == id,
              let name = result["name"] as? String, !name.isEmpty, name.count <= 100,
              let address = result["baseURL"] as? String,
              ProviderModelDiscovery.endpoint(address, mode: .openAI) != nil,
              let models = result["models"] as? [String], !models.isEmpty, models.count <= 32,
              models.allSatisfy({ $0.range(of: "^[A-Za-z0-9][A-Za-z0-9._:/+@-]{0,159}$", options: .regularExpression) != nil }) else {
            throw GatewayError("Invalid provider details")
        }
        providerID = id
        providerName = name; baseURL = address; providerModels = models.joined(separator: ", ")
        providerKey = ""; originalProviderURL = address
    }

    private func submitProvider() {
        guard providerCanSave else { return }
        let id = resolvedProviderID.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let models = ProviderModelDiscovery.ids(in: providerModels)
        let key = providerKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let updating = updatingOpenCode
        providerKey = ""
        if let preset = providerPreset, preset.native {
            startAction {
                guard capability?.nativeProviderSave == true, preset.connectable, !updating, id == preset.id, address == preset.baseURL else {
                    throw GatewayError("Unsupported native provider setup")
                }
                let result = try await scopedCall("ensemble/opencode/providerSave", ["providerID": id, "baseURL": address, "key": key, "native": true, "confirmed": true])
                guard result["configured"] as? Bool == true, result["native"] as? Bool == true,
                      result["providerID"] as? String == id, result["name"] as? String == name,
                      result["baseURL"] as? String == address, result["models"] as? [String] == [] else { throw GatewayError("Unconfirmed native provider setup") }
                providerSaved = true
                saveLocalKey(id: "ensemble-native-opencode-" + id, name: name, url: address, models: [], key: key, runtime: "ensemble-opencode-native")
                if errorText == nil { dismiss() }
            }
            return
        }
        startAction {
            guard (updating ? capability?.providerEdit == true && target.providerID == id : capability?.providerSave == true) else {
                throw GatewayError("Unsupported provider setup")
            }
            let method = updating ? "ensemble/opencode/providerUpdate" : "ensemble/opencode/providerSave"
            let result = try await scopedCall(method, ["providerID": id, "name": name, "baseURL": address, "models": models, "key": key, "confirmed": true])
            guard result["configured"] as? Bool == true else { throw GatewayError("Unconfirmed provider setup") }
            providerSaved = true
            notice = t("Провайдер сохранён сервером.", "Provider saved by the server.", "Провайдер збережено сервером.")
            let nameMatches = result["name"] as? String == name || (capability?.providerEdit != true && result["name"] == nil)
            if nameMatches, result["providerID"] as? String == id, let exactURL = result["baseURL"] as? String,
               let confirmedModels = result["models"] as? [String], confirmedModels == models,
               sameProviderEndpoint(exactURL, submitted: address) {
                let vaultID = "ensemble-opencode-" + id
                if !key.isEmpty {
                    saveLocalKey(id: vaultID, name: name, url: exactURL, models: confirmedModels, key: key, runtime: "ensemble-opencode")
                } else if updating, !api.profileScope.isEmpty,
                          let saved = ProviderKeyVault.records(scope: api.profileScope).first(where: {
                              $0.id == vaultID && $0.runtime == "ensemble-opencode" && sameProviderEndpoint($0.baseURL, submitted: address)
                          }) {
                    saveLocalKey(id: vaultID, name: name, url: exactURL, models: confirmedModels, key: saved.key, runtime: "ensemble-opencode")
                }
            } else {
                errorText = t("Провайдер сохранён на сервере, но данные для резервной копии не подтверждены.", "The provider is saved, but backup details were not confirmed.", "Провайдер збережено на сервері, але дані резервної копії не підтверджено.")
            }
            if errorText == nil { dismiss() }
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
        providerID = ""; providerName = ""; baseURL = ""; providerModels = ""; providerKey = ""
        showProviderEditor = false; providerPreset = nil; providerSaved = false
    }
}
