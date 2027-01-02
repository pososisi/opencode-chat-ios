import SwiftUI
import Combine
import UIKit

/// The shared catalogue isn't an OAuth broker. Every enabled connection goes
/// through a confirmed current engine's native login or an explicit, documented
/// provider client. Static entries never manufacture authorization endpoints.
@MainActor
struct ProviderOAuthCatalogView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @ObservedObject private var engines = EngineRegistry.shared
    let api: CodexGateway?
    let member: String?
    let ensembleTarget: EnsembleMemberConnectionTarget?
    let currentScope: () -> String
    let onAccount: (() -> Void)?
    let onConnected: (() async -> Void)?
    private let expectedScope: String
    @State private var appForeground = false
    @State private var managedAvailability = ""
    @State private var managedCatalogCapabilities = ""

    @State private var ensembleDirectAvailable = false
    @State private var methods: [OAuthProviderMethod] = []
    @State private var search = ""
    @State private var loaded = false
    @State private var busy = false
    @State private var catalogIssue = false
    @State private var actionIssue = false
    @State private var selected: OAuthProviderMethod?
    @State private var attempt: OAuthLoginState?
    @State private var formAnswers: [String: String] = [:]
    @State private var code = ""
    @State private var directPresented: DirectOAuthProvider?
    @State private var operation: Task<Void, Never>?
    @State private var showAbandonConfirmation = false

    init(api: CodexGateway? = nil, member: String? = nil, ensembleTarget: EnsembleMemberConnectionTarget? = nil, scope: String,
         currentScope: @escaping () -> String, onAccount: (() -> Void)? = nil,
         onConnected: (() async -> Void)? = nil) {
        self.api = api; self.member = member; self.ensembleTarget = ensembleTarget; self.currentScope = currentScope
        self.onAccount = onAccount; self.onConnected = onConnected
        expectedScope = scope
    }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var sameScope: Bool { !expectedScope.isEmpty && currentScope() == expectedScope }
    private var online: Bool { api?.isNetworkActive ?? store.isNetworkActive }
    private var access: OAuthCatalogAccess {
        OAuthCatalogAccess.resolve(expectedScope: expectedScope, activeScope: currentScope(), online: online,
            foreground: scenePhase != .background && appForeground && UIApplication.shared.applicationState == .active)
    }
    private var current: Bool { access == .ready }
    private var managedChanges: AnyPublisher<Void, Never> {
        guard let api else { return Empty<Void, Never>(completeImmediately: false).eraseToAnyPublisher() }
        return api.objectWillChange.receive(on: RunLoop.main).eraseToAnyPublisher()
    }
    private func refreshManagedAvailability() {
        guard let api else { return }
        let state = [currentScope(), api.engineID, String(api.isNetworkActive), String(api.ready),
            String(api.busy), String(api.multiProviderSupported), String(api.hermesProvidersSupported),
            String(api.claudeAccountLoginSupported)].joined(separator: "|")
        if managedAvailability != state { managedAvailability = state }
        // Catalogue contents (native account rows in particular) can be
        // different after the managed session has completed its handshake.
        // Do not key this to the ordinary busy flag or latency changes.
        let capabilities = [String(api.ready), String(api.multiProviderSupported),
            String(api.hermesProvidersSupported), String(api.claudeAccountLoginSupported),
            String(api.claudeAPIKeyConfigured)].joined(separator: "|")
        if managedCatalogCapabilities != capabilities { managedCatalogCapabilities = capabilities }
    }
    private var engineID: String { member ?? api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode") }
    private var remoteMethodsEnabled: Bool { (api == nil && !store.isOpenCodeFree) || (api?.engineID == "hermes" && member == nil) || (api?.engineID == "ensemble" && member == "opencode") }
    private let accountMethod = "openedchat-native-account"
    private let directMethodPrefix = DirectOAuthCatalogPolicy.methodPrefix
    private func directProvider(_ method: OAuthProviderMethod) -> DirectOAuthProvider? { DirectOAuthCatalogPolicy.provider(for: method) }
    private var directAvailable: Bool {
        current && (ensembleDirectAvailable ? api?.busy == false : OpenRouterOAuthConnector.canConnect(store: store, api: api, member: member))
    }
    private var displayMethods: [OAuthProviderMethod] {
        DirectOAuthCatalogPolicy.entries(native: methods, engine: engineID, loaded: loaded, connectionAvailable: directAvailable,
                                        label: t("Прямой OAuth", "Direct OAuth", "Прямий OAuth"))
    }

    private var extras: [OAuthProviderMethod] {
        displayMethods.filter { ProviderOAuthCatalog.entryID(for: $0.providerID) == nil }
    }

    private var searchMatches: [ProviderOAuthCatalog.Entry] {
        let query = CatalogQuery(search)
        return ProviderOAuthCatalog.entries.filter { entry in
            query.matches([entry.id, entry.name] + entry.aliases + ProviderOAuthCatalog.methods(for: entry, in: displayMethods).map(\.name))
        }
    }

    var body: some View {
        let _ = managedAvailability
        NavigationStack {
            List {
                if let selected {
                    selectedContent(selected)
                } else {
                    catalogContent
                }
            }
            .settingsSurface()
            .refreshable {
                guard current, !busy else { return }
                if let state = attempt, state.stage == .pending && !state.needsCode {
                    startOperation {
                        guard attempt?.id == state.id else { throw CancellationError() }
                        let result = try await requestNext(id: state.id)
                        try await apply(result, expectedID: state.id)
                    }
                    await operation?.value
                } else if selected == nil { await load() }
            }
            .navigationTitle(Text(verbatim: selected?.name ?? "OAuth"))
            .navigationBarTitleDisplayMode(.inline)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if attempt?.stage == .pending { startOperation { try await cancel(); if attempt == nil { clearSelection() } } }
                        else if selected != nil { clearSelection() }
                        else { dismiss() }
                    } label: {
                        Text(selected == nil ? t("Закрыть", "Close", "Закрити") : t("Назад", "Back", "Назад")).accentActionForeground(minimumContrast: 4.5)
                    }.disabled(busy || (attempt?.stage == .pending && !current))
                }
            }
            .confirmationDialog(t("Отмену не удалось подтвердить. Вход может оставаться активным до истечения срока.", "Cancellation was not confirmed. The sign-in may remain active until expiry.", "Скасування не підтверджено. Вхід може залишатися активним до спливу строку."), isPresented: $showAbandonConfirmation, titleVisibility: .visible) {
                Button(t("Закрыть", "Close", "Закрити"), role: .destructive) {
                    clearSelection()
                    dismiss()
                }
                Button(t("Остаться", "Stay", "Залишитися"), role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(busy || attempt?.stage == .pending)
        .onAppear {
            appForeground = UIApplication.shared.applicationState == .active
            refreshManagedAvailability()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in appForeground = true }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in appForeground = false }
        .onReceive(managedChanges) { _ in refreshManagedAvailability() }
        .task(id: String(current)) {
            // A failed verification is not a loaded catalogue. On foreground
            // or network reactivation, make another read-only attempt.
            guard current, (!loaded || catalogIssue), selected == nil else { return }
            while busy {
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
                guard current, (!loaded || catalogIssue), selected == nil, !Task.isCancelled else { return }
            }
            guard current, (!loaded || catalogIssue), selected == nil, !Task.isCancelled else { return }
            await load()
        }
        .onChange(of: managedCatalogCapabilities) { _ in
            // First presentation is handled by the activation task. A
            // subsequent capability change must refresh a completed result.
            guard loaded, current, selected == nil, !busy else { return }
            Task { await load() }
        }
        .task(id: (attempt?.id ?? "") + "|" + String(current)) {
            guard current, let original = attempt, original.stage == .pending, !original.needsCode else { return }
            for _ in 0..<300 {
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
                guard current, !Task.isCancelled, attempt?.id == original.id, attempt?.stage == .pending else { return }
                if busy { continue }
                busy = true
                do {
                    let result = try await requestNext(id: original.id)
                    guard current, !Task.isCancelled, attempt?.id == original.id else { busy = false; return }
                    try await apply(result, expectedID: original.id)
                    actionIssue = false
                } catch {
                    if current && !Task.isCancelled { actionIssue = true }
                }
                busy = false
                if attempt?.stage != .pending { return }
            }
        }
        .onChange(of: sameScope) { active in
            if !active {
                operation?.cancel()
                clearSelection()
                dismiss()
            }
        }
        .onDisappear {
            operation?.cancel()
            operation = nil
            code = ""
            formAnswers = [:]
            // Only attempt cancellation on the same captured connection. The
            // server-side expiry remains authoritative if the scope is lost.
            if sameScope, online, let active = attempt, active.stage == .pending {
                Task { try? await cancelRequest(id: active.id) }
            }
        }
        .sheet(item: $directPresented, onDismiss: { if current { Task { await load() } } }) { provider in
            if sameScope {
                if provider == .openRouter {
                    OpenRouterOAuthLoginView(scope: expectedScope, currentScope: currentScope, canContinue: { directAvailable }, save: { model, key in
                        await saveDirect(provider, model: model, key: key)
                    })
                } else {
                    AdditionalProviderOAuthLoginView(provider: provider, scope: expectedScope, currentScope: currentScope, canContinue: { directAvailable }, save: { model, key in
                        await saveDirect(provider, model: model, key: key)
                    })
                }
            }
        }
    }

    private func saveDirect(_ provider: DirectOAuthProvider, model: String, key: String) async -> Bool {
        guard current, directAvailable, engineID != "opencode-free", !Task.isCancelled else { return false }
        let saved: Bool
        if let api, let ensembleTarget, ensembleDirectAvailable {
            saved = await OpenRouterOAuthConnector.saveEnsembleOpenCode(api: api, target: ensembleTarget, model: model, key: key, provider: provider, isCurrent: { sameScope && online })
        } else {
            saved = await OpenRouterOAuthConnector.save(store: store, api: api, member: member, model: model, key: key, provider: provider, isCurrent: { sameScope && online })
        }
        if saved, sameScope { await onConnected?() }
        return saved
    }

    @ViewBuilder private var catalogContent: some View {
        Section {
            Text(verbatim: t("Вход через аккаунт. Доступные способы проверяются отдельно для выбранного движка и сервера; существующие ключи не заменяются автоматически.",
                             "Sign in with an account. Methods are checked for the selected engine and server; existing keys are not replaced automatically.",
                             "Вхід через акаунт. Способи перевіряються для вибраного рушія й сервера; наявні ключі не замінюються автоматично."))
                .font(.footnote).foregroundStyle(.secondary)
            if engineID == "opencode-free" {
                Text(verbatim: t("Подключения проверяются отдельно от маршрутов OmniRoute; наличие пункта не означает доступность модели на бесплатном тарифе.",
                                 "Connections are checked separately from OmniRoute routes; an entry is not evidence of free-tier model availability.",
                                 "Підключення перевіряються окремо від маршрутів OmniRoute; пункт не підтверджує доступність моделі за безкоштовним тарифом."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !current {
                Text(verbatim: accessStatus).font(.footnote).foregroundStyle(AppTheme.danger)
            } else if !loaded {
                ProgressView(t("Проверяем OAuth…", "Checking OAuth…", "Перевіряємо OAuth…"))
            }
            if catalogIssue {
                Text(verbatim: t("Не удалось подтвердить каталог выбранного движка.", "Could not verify this engine's catalogue.", "Не вдалося підтвердити каталог вибраного рушія."))
                    .font(.footnote).foregroundStyle(AppTheme.danger)
            }
        }.listRowBackground(AppTheme.cardBackground)
        CatalogSearchRow(text: $search, placeholder: t("Поиск провайдера", "Search provider", "Пошук провайдера"))
        Section {
            ForEach(searchMatches) { entry in
                let available = ProviderOAuthCatalog.methods(for: entry, in: displayMethods)
                if available.isEmpty {
                    providerRow(entry.name, subtitle: unavailableText(entry), symbol: "minus.circle", active: false)
                        .accessibilityLabel(Text(verbatim: entry.name + " · " + unavailableText(entry)))
                } else {
                    ForEach(available) { method in methodRow(method, title: entry.name) }
                }
            }
            ForEach(extras.filter { CatalogQuery(search).matches([$0.name, $0.providerID, $0.label]) }) { method in
                methodRow(method, title: method.name)
            }
            if searchMatches.isEmpty && extras.filter({ CatalogQuery(search).matches([$0.name, $0.providerID, $0.label]) }).isEmpty {
                Text(verbatim: t("Ничего не найдено", "No results", "Нічого не знайдено")).foregroundStyle(.secondary)
            }
        }.listRowBackground(AppTheme.cardBackground)
    }

    private var accessStatus: String {
        switch access {
        case .ready: return ""
        case .scopeChanged: return t("Движок или сервер изменился. Закройте OAuth и откройте снова.", "Engine or server changed. Reopen OAuth.", "Рушій або сервер змінився. Відкрийте OAuth знову.")
        case .offline: return t("Нет активного подключения к выбранному движку.", "The selected engine is offline.", "Немає активного підключення до вибраного рушія.")
        case .inactive: return t("Ожидаем возвращения в приложение.", "Waiting for the app to become active.", "Очікуємо повернення до застосунку.")
        }
    }

    private func unavailableText(_ entry: ProviderOAuthCatalog.Entry) -> String {
        if !loaded || catalogIssue {
            return t("Доступ не подтверждён", "Unverified", "Доступ не підтверджено")
        }
        return entry.cliOnly
            ? t("Отдельный CLI — здесь недоступно", "Separate CLI — unavailable here", "Окремий CLI — тут недоступно")
            : t("OAuth не подтверждён движком", "OAuth not available on this engine", "OAuth не підтверджено рушієм")
    }

    private func providerRow(_ name: String, subtitle: String, symbol: String, active: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle").font(.system(size: 19, weight: .semibold))
                .foregroundStyle(active ? AppTheme.accent : Color.secondary)
                .frame(width: 42, height: 42)
                .background((active ? AppTheme.accent : Color.secondary).opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(.headline).foregroundStyle(active ? AppTheme.primaryInk : Color.secondary)
                Text(verbatim: subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(active ? AppTheme.accent : Color.secondary)
                .accessibilityHidden(true)
        }.frame(minHeight: 44).contentShape(Rectangle())
    }

    private func methodRow(_ method: OAuthProviderMethod, title: String) -> some View {
        let subtitle = method.connected ? t("Подключён", "Connected", "Підключено") : method.label
        return Button {
            guard current, !busy, !method.connected, displayMethods.contains(method) else { return }
            if method.methodID == accountMethod {
                onAccount?()
            } else if let provider = directProvider(method) {
                directPresented = provider
            } else {
                selected = method; formAnswers = [:]; actionIssue = false
            }
        } label: {
            providerRow(title, subtitle: subtitle, symbol: method.connected ? "checkmark.circle.fill" : "chevron.right", active: true)
        }.buttonStyle(.plain)
            .disabled(!current || busy || method.connected || (method.methodID == accountMethod && onAccount == nil))
    }

    @ViewBuilder private func selectedContent(_ method: OAuthProviderMethod) -> some View {
        if let attempt {
            attemptSection(attempt)
        } else {
            Section {
                ForEach(method.prompts) { prompt in
                    promptField(prompt)
                }
                Text(verbatim: t("Вход будет начат только для этого провайдера и сервера. Открывайте только подтверждённый сайт авторизации.",
                                 "Sign-in will start only for this provider and server. Open only the verified authorization site.",
                                 "Вхід буде розпочато лише для цього провайдера й сервера. Відкривайте лише підтверджений сайт авторизації."))
                    .font(.footnote).foregroundStyle(.secondary)
                WelcomeAction(title: t("Подключить", "Connect", "Підключити")) {
                    startOperation {
                        let answers = formAnswers
                        formAnswers = [:]
                        let result = try await begin(method, answers: answers)
                        try await apply(result, expectedID: nil)
                    }
                }.disabled(busy || !current || !formValid(method))
            }.listRowBackground(AppTheme.cardBackground)
        }
        if actionIssue {
            Section {
                Text(verbatim: t("Не удалось проверить действие. Проверьте подключение перед повтором.", "Could not confirm the operation. Check the connection before retrying.", "Не вдалося підтвердити дію. Перевірте підключення перед повтором."))
                    .font(.footnote).foregroundStyle(AppTheme.danger)
                if attempt?.stage == .pending {
                    Button(role: .destructive) { showAbandonConfirmation = true } label: { Text(t("Закрыть без подтверждения отмены", "Close without confirmed cancellation", "Закрити без підтвердження скасування")) }
                }
            }.listRowBackground(AppTheme.cardBackground)
        }
        if busy { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
    }

    private func formValid(_ method: OAuthProviderMethod) -> Bool {
        method.prompts.allSatisfy { prompt in
            let value = formAnswers[prompt.id] ?? ""
            return !value.isEmpty && value.utf8.count <= 4096 && (prompt.options.isEmpty || prompt.options.contains(value))
                && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        }
    }

    @ViewBuilder private func promptField(_ prompt: OAuthProviderPrompt) -> some View {
        let binding = Binding<String>(get: { formAnswers[prompt.id] ?? "" }, set: { formAnswers[prompt.id] = $0 })
        if !prompt.options.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: prompt.label).font(.subheadline.weight(.medium))
                ForEach(prompt.options, id: \.self) { option in
                    Button { binding.wrappedValue = option } label: {
                        Label(option, systemImage: binding.wrappedValue == option ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.plain)
                }
            }
        } else if prompt.secret {
            CustomKeyField(prompt.label) {
                SecureField(prompt.label, text: binding).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        } else {
            CustomKeyField(prompt.label) {
                TextField(prompt.label, text: binding).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
    }

    @ViewBuilder private func attemptSection(_ state: OAuthLoginState) -> some View {
        Section {
            switch state.stage {
            case .pending:
                if let userCode = state.userCode {
                    Text(verbatim: userCode).font(.title.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity)
                }
                if let url = state.authorizationURL, OAuthLoginState.validAuthorizationURL(url) {
                    Text(verbatim: url.host ?? "").font(.caption.monospaced()).foregroundStyle(.secondary)
                    WelcomeAction(title: t("Открыть сайт входа", "Open sign-in site", "Відкрити сайт входу")) {
                        guard sameScope, current, attempt?.id == state.id,
                              attempt?.authorizationURL == url, OAuthLoginState.validAuthorizationURL(url) else { return }
                        openURL(url)
                    }.disabled(!current || busy)
                }
                    if let instructions = state.displayInstructions, !instructions.isEmpty {
                    Text(verbatim: instructions).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if state.needsCode {
                    Text(verbatim: state.paste
                         ? t("После входа скопируйте полный адрес страницы возврата localhost и вставьте его сюда, не в чат.", "After signing in, copy the full localhost callback URL and paste it here, not in chat.", "Після входу скопіюйте повну адресу сторінки повернення localhost і вставте її сюди, не в чат.")
                         : t("Введите код, полученный после подтверждения входа.", "Enter the code received after completing sign-in.", "Введіть код, отриманий після підтвердження входу."))
                        .font(.footnote).foregroundStyle(.secondary)
                    SecureField(state.paste ? "http://localhost/…" : t("Код входа", "Authorization code", "Код входу"), text: $code)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    WelcomeAction(title: t("Подтвердить код", "Submit code", "Підтвердити код")) {
                        let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
                        code = ""
                        startOperation {
                            guard attempt?.id == state.id, OAuthLoginState.validSubmission(value, paste: state.paste) else { throw CancellationError() }
                            let result = try await requestNext(id: state.id, code: value)
                            try await apply(result, expectedID: state.id)
                        }
                    }.disabled(!current || busy || !OAuthLoginState.validSubmission(code.trimmingCharacters(in: .whitespacesAndNewlines), paste: state.paste))
                }
                Button(t("Отменить вход", "Cancel sign-in", "Скасувати вхід"), role: .destructive) {
                    startOperation { try await cancel() }
                }.disabled(busy || !current)
            case .connected:
                Label(t("Вход подтверждён движком", "Sign-in verified by engine", "Вхід підтверджено рушієм"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.accent)
                WelcomeAction(title: t("Готово", "Done", "Готово")) { clearSelection(); Task { await load() } }.disabled(busy)
            case .failed, .cancelled, .expired:
                Label(state.stage == .failed ? t("Вход не подтверждён", "Sign-in not verified", "Вхід не підтверджено")
                      : t("Вход отменён или истёк", "Sign-in cancelled or expired", "Вхід скасовано або сплив"), systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
                WelcomeAction(title: t("Назад к каталогу", "Back to catalogue", "Назад до каталогу")) { clearSelection(); Task { await load() } }.disabled(busy)
            }
        }.listRowBackground(AppTheme.cardBackground)
    }

    private func clearSelection() {
        selected = nil; attempt = nil; code = ""; formAnswers = [:]; actionIssue = false
    }

    private func startOperation(_ body: @escaping @MainActor () async throws -> Void) {
        guard current, !busy else { return }
        actionIssue = false
        busy = true
        operation = Task { @MainActor in
            defer { busy = false; operation = nil }
            do { try await body() }
            catch { if sameScope, !Task.isCancelled { actionIssue = true } }
        }
    }

    private func scopedManagedCall(_ method: String, _ params: CodexJSON = [:]) async throws -> CodexJSON {
        guard let api, current, !Task.isCancelled else { throw CancellationError() }
        let captured = api.nativeAuthScope
        let result = try await api.call(method, params, allowWakeRetry: false)
        guard current, !Task.isCancelled, api.nativeAuthScope == captured else { throw CancellationError() }
        return result
    }

    private func load() async {
        guard current, selected == nil, !busy else { return }
        busy = true
        defer { busy = false }
        methods = []; loaded = false; catalogIssue = false; ensembleDirectAvailable = false
        do {
            var result: [OAuthProviderMethod] = []
            if remoteMethodsEnabled {
                if api == nil {
                    result = try await store.oauthProviderMethods()
                } else {
                    if member == "opencode", ensembleTarget?.providerID == nil, ensembleTarget != nil,
                       let cap = try? await scopedManagedCall("ensemble/memberCapabilities"), cap["managed"] as? Bool == true,
                       let rows = cap["members"] as? [CodexJSON] {
                        ensembleDirectAvailable = rows.contains { $0["program"] as? String == "opencode" && $0["providerSave"] as? Bool == true }
                    }
                    let command = member == "opencode" ? "ensemble/opencode/oauthCatalog" : "oauth/providers"
                    let response = try await scopedManagedCall(command)
                    guard let rows = response["providers"] as? [CodexJSON], rows.count <= 512 else { throw GatewayError("Invalid catalogue") }
                    result = rows.compactMap(OAuthProviderMethod.parse)
                }
                result = result.filter { ![$0.providerID, $0.methodID].contains(accountMethod) && !$0.methodID.hasPrefix(directMethodPrefix) }
            } else if let api {
                if api.engineID == "codex", member == nil, api.ready {
                    result = [.init(providerID: "openai", name: "ChatGPT", methodID: accountMethod, label: "ChatGPT", connected: true)]
                } else if api.engineID == "claude", member == nil, api.claudeAccountLoginSupported {
                    result = [.init(providerID: "anthropic", name: "Claude", methodID: accountMethod, label: "Claude", connected: api.ready && !api.claudeAPIKeyConfigured)]
                } else if api.engineID == "ensemble", let member, ["codex", "claude"].contains(member) {
                    let cap = try await scopedManagedCall("ensemble/memberCapabilities")
                    let status = try await scopedManagedCall("ensemble/memberStatus")
                    guard cap["managed"] as? Bool == true, let rawCaps = cap["members"] as? [CodexJSON],
                          let capRow = rawCaps.first(where: { $0["program"] as? String == member }) else { throw GatewayError("Unavailable member") }
                    let statusRow = (status["members"] as? [CodexJSON])?.first { $0["program"] as? String == member }
                    if member == "codex", capRow["deviceAuth"] as? Bool == true {
                        let mode = try await scopedManagedCall("ensemble/codex/providerStatus")
                        let connected = statusRow?["state"] as? String == "authenticated" && mode["mode"] as? String == "chatgpt"
                        result = [.init(providerID: "openai", name: "ChatGPT", methodID: accountMethod, label: "ChatGPT", connected: connected)]
                    } else if member == "claude", capRow["accountLogin"] as? Bool == true {
                        let mode = try await scopedManagedCall("ensemble/claude/apiStatus")
                        let connected = statusRow?["state"] as? String == "authenticated" && mode["configured"] as? Bool == false
                        result = [.init(providerID: "anthropic", name: "Claude", methodID: accountMethod, label: "Claude", connected: connected)]
                    }
                }
            }
            guard current, !Task.isCancelled else { return }
            methods = ProviderOAuthCatalog.distinct(result)
            loaded = true
        } catch {
            if current, !Task.isCancelled { loaded = true; catalogIssue = true }
        }
    }

    private func begin(_ method: OAuthProviderMethod, answers: [String: String]) async throws -> OAuthLoginState {
        guard current, selected == method, displayMethods.contains(method), method.isValid else { throw CancellationError() }
        if api == nil {
            let response = try await store.startProviderOAuth(method, answers: answers)
            guard current, !Task.isCancelled, response.isValid else { throw CancellationError() }
            return response
        }
        let command = member == "opencode" ? "ensemble/opencode/oauthStart" : "oauth/start"
        var params: CodexJSON = ["providerID": method.providerID, "methodID": method.methodID, "confirmed": true]
        if !answers.isEmpty { params["answers"] = answers }
        guard let response = OAuthLoginState.parse(try await scopedManagedCall(command, params)) else { throw GatewayError("Invalid sign-in response") }
        return response
    }

    private func requestNext(id: String, code: String? = nil) async throws -> OAuthLoginState {
        guard current, OAuthProviderMethod.validIdentifier(id), attempt?.id == id else { throw CancellationError() }
        if api == nil {
            let response = try await store.pollProviderOAuth(id, code: code)
            guard current, response.isValid else { throw CancellationError() }
            return response
        }
        let command: String
        var params: CodexJSON = ["id": id]
        if let code {
            params["code"] = code
            params["confirmed"] = true
            command = member == "opencode" ? "ensemble/opencode/oauthSubmit" : "oauth/complete"
        } else {
            command = member == "opencode" ? "ensemble/opencode/oauthStatus" : "oauth/status"
        }
        guard let response = OAuthLoginState.parse(try await scopedManagedCall(command, params)) else { throw GatewayError("Invalid sign-in response") }
        return response
    }

    private func cancelRequest(id: String) async throws {
        guard sameScope, online, OAuthProviderMethod.validIdentifier(id) else { throw CancellationError() }
        if api == nil { try await store.cancelProviderOAuth(id) }
        else {
            let command = member == "opencode" ? "ensemble/opencode/oauthCancel" : "oauth/cancel"
            guard let api else { throw CancellationError() }
            let captured = api.nativeAuthScope
            let response = try await api.call(command, ["id": id, "confirmed": true], allowWakeRetry: false)
            guard sameScope, api.nativeAuthScope == captured,
                  let result = OAuthLoginState.parse(response), result.id == id,
                  [.cancelled, .expired, .failed, .connected].contains(result.stage) else { throw GatewayError("Cancellation not confirmed") }
            if result.stage == .connected { await onConnected?() }
        }
    }

    private func cancel() async throws {
        guard let attempt, attempt.stage == .pending else { return }
        try await cancelRequest(id: attempt.id)
        guard sameScope, self.attempt?.id == attempt.id else { throw CancellationError() }
        self.attempt = nil; code = ""; formAnswers = [:]
    }

    private func apply(_ response: OAuthLoginState, expectedID: String?) async throws {
        guard current, !Task.isCancelled, response.isValid,
              expectedID == nil || (attempt?.id == expectedID && response.id == expectedID) else { throw CancellationError() }
        if response.stage == .pending, let previous = attempt, previous.id == response.id {
            attempt = .init(id: response.id, stage: .pending,
                            authorizationURL: response.authorizationURL ?? previous.authorizationURL,
                            userCode: response.userCode ?? previous.userCode, instructions: response.instructions ?? previous.instructions,
                            needsCode: response.needsCode, paste: response.paste)
        } else { attempt = response }
        if response.stage == .connected { await onConnected?() }
    }
}
