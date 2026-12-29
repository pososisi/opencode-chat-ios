import SwiftUI

enum ClaudeAccountRoute: String {
    case standalone, ensemble
    var engine: String { self == .ensemble ? "ensemble" : "claude" }
    var prefix: String { self == .ensemble ? "ensemble/claude/" : "claude/auth/" }
}

@MainActor
struct ClaudeAccountLoginView: View {
    @ObservedObject var api: CodexGateway
    let route: ClaudeAccountRoute
    let onAuthenticated: @MainActor () async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var originalScope: String
    @State private var supported: Bool?
    @State private var apiConfigured: Bool?
    @State private var busy = false
    @State private var completed = false
    @State private var attempt: Attempt?
    @State private var code = ""
    @State private var errorText: String?
    @State private var notice: String?
    @State private var showRemoveConfirmation = false
    @State private var showAbandonConfirmation = false
    @State private var actionTask: Task<Void, Never>?

    private struct Attempt: Equatable {
        let id: String
        let state: String
        let url: URL?
    }

    init(api: CodexGateway, route: ClaudeAccountRoute, onAuthenticated: @escaping @MainActor () async throws -> Void) {
        self.api = api; self.route = route; self.onAuthenticated = onAuthenticated
        _originalScope = State(initialValue: api.nativeAuthScope)
    }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var sameScope: Bool { api.engineID == route.engine && originalScope == api.nativeAuthScope }
    private var current: Bool { sameScope && api.isNetworkActive && scenePhase == .active }
    private var pollKey: String {
        (attempt?.id ?? "") + "|" + String(scenePhase == .active) + "|" + String(api.isNetworkActive)
    }
    private var issue: String {
        t("Не удалось подтвердить состояние входа. Повторите проверку.", "Could not confirm sign-in state. Check again.", "Не вдалося підтвердити стан входу. Повторіть перевірку.")
    }
    private var validCode: Bool {
        (4...4096).contains(code.utf8.count) && code.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._~+/%=#-").contains($0) }
    }

    @ViewBuilder private var accountContent: some View {
        if completed {
            Section {
                Label(t("Вход подтверждён", "Signed in", "Вхід підтверджено"), systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(AppTheme.accent)
                WelcomeAction(title: t("Обновить подключение", "Refresh connection", "Оновити підключення")) {
                    startAction { try await finishConnection() }
                }.disabled(busy || !current)
            }.listRowBackground(AppTheme.cardBackground)
        } else if let attempt {
            attemptContent(attempt)
        } else if supported == true, let apiConfigured {
            if apiConfigured {
                existingAPIContent
            } else {
                signInContent
            }
        } else if supported == false {
            Section {
                Label(t("Требуется обновление сервера", "Server update required", "Потрібне оновлення сервера"),
                      systemImage: "arrow.triangle.2.circlepath")
                    .font(.headline)
                Text(verbatim: t("Вход в аккаунт через приложение пока не поддерживается.", "In-app account sign-in is not supported yet.", "Вхід в акаунт через застосунок поки не підтримується."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }.listRowBackground(AppTheme.cardBackground)
        } else if busy {
            loadingRow(t("Проверяем подключение…", "Checking connection…", "Перевіряємо підключення…"))
        }
    }

    private var signInContent: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(AppTheme.actionInk)
                    .frame(width: 44, height: 44)
                    .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                Text(verbatim: route == .ensemble
                     ? t("Вход только на этом сервере Ensemble. Продолжите на сайте Claude.", "Sign in on this Ensemble server only. Continue on Claude's website.", "Вхід лише на цьому сервері Ensemble. Продовжте на сайті Claude.")
                     : t("Продолжите на официальном сайте Claude.", "Continue on Claude's official website.", "Продовжте на офіційному сайті Claude."))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.listRowSeparator(.hidden)
            WelcomeAction(title: busy
                ? t("Подключаемся…", "Connecting…", "Підключаємося…")
                : t("Войти в Claude Code", "Sign into Claude Code", "Увійти в Claude Code")) {
                startAction {
                    guard supported == true, apiConfigured == false, attempt == nil else { throw GatewayError("Account sign-in unavailable") }
                    let result = try await scopedCall(route.prefix + "loginStart", ["confirmed": true])
                    try await apply(result)
                }
            }.disabled(busy || !current)
        }.listRowBackground(AppTheme.cardBackground)
    }

    private var existingAPIContent: some View {
        Section {
            Label(t("Подключён API-ключ", "An API key is connected", "Підключено API-ключ"), systemImage: "key.horizontal")
                .font(.headline)
            Text(verbatim: t("Для входа в аккаунт удалите API-ключ этого сервера. Сохранённый вход аккаунта не изменится.", "Remove this server’s API key to sign into an account. Any existing account sign-in is preserved.", "Для входу в акаунт видаліть API-ключ цього сервера. Збережений вхід акаунта не зміниться."))
                .font(.subheadline).foregroundStyle(.secondary)
            Button(t("Удалить API-ключ", "Remove API key", "Видалити API-ключ"), role: .destructive) {
                showRemoveConfirmation = true
            }.disabled(busy || !current)
        }.listRowBackground(AppTheme.cardBackground)
    }

    @ViewBuilder private func attemptContent(_ attempt: Attempt) -> some View {
        if attempt.state == "starting" {
            loadingRow(t("Получаем ссылку входа…", "Preparing sign-in link…", "Отримуємо посилання входу…"))
        } else if attempt.state == "awaitingCode", let url = attempt.url {
            Section {
                Text(verbatim: t("Войдите на официальной странице Claude и скопируйте код подтверждения.", "Sign in on Claude’s official page and copy the verification code.", "Увійдіть на офіційній сторінці Claude та скопіюйте код підтвердження."))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowSeparator(.hidden)
                WelcomeAction(title: t("Открыть Claude в браузере", "Open Claude in browser", "Відкрити Claude в браузері")) {
                    openURL(url)
                }.disabled(busy || !current)
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                SecureField(t("Код подтверждения", "Verification code", "Код підтвердження"), text: $code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(busy || !current)
                    .listRowSeparator(.hidden)
                WelcomeAction(title: busy
                    ? t("Проверяем…", "Verifying…", "Перевіряємо…")
                    : t("Подтвердить вход", "Confirm sign-in", "Підтвердити вхід")) {
                    submitCode()
                }.disabled(busy || !current || !validCode)
            }.listRowBackground(AppTheme.cardBackground)
        } else if attempt.state == "verifying" {
            loadingRow(t("Проверяем вход…", "Verifying sign-in…", "Перевіряємо вхід…"))
        }
        Section {
            Button {
                let id = attempt.id
                startAction {
                    let result = try await scopedCall(route.prefix + "loginStatus", ["loginId": id])
                    try await apply(result, existingID: id)
                }
            } label: {
                Label(t("Проверить состояние", "Check status", "Перевірити стан"), systemImage: "arrow.clockwise")
            }.disabled(busy || !current)
            Button(t("Отменить вход", "Cancel sign-in", "Скасувати вхід"), role: .destructive) {
                startAction { try await cancelLogin() }
            }.disabled(busy || !current)
        }.listRowBackground(AppTheme.cardBackground)
    }

    private func loadingRow(_ text: String) -> some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                Text(verbatim: text).font(.subheadline).foregroundStyle(.secondary)
            }.frame(minHeight: 44)
        }.listRowBackground(AppTheme.cardBackground)
    }

    var body: some View {
        NavigationStack {
            List {
                accountContent
                if let errorText { Text(verbatim: errorText).font(.footnote).foregroundStyle(AppTheme.danger).listRowBackground(Color.clear) }
                if let notice { Text(verbatim: notice).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear) }
                if attempt == nil && !completed && (!busy || errorText != nil) {
                    Section {
                        Button { startAction { try await refreshCapabilities() } } label: {
                            Label(t("Обновить состояние", "Refresh status", "Оновити стан"), systemImage: "arrow.clockwise")
                        }.disabled(busy || !current)
                    }.listRowBackground(AppTheme.cardBackground)
                }
                if attempt != nil && errorText != nil {
                    Button(t("Закрыть без подтверждения отмены", "Close without confirming cancellation", "Закрити без підтвердження скасування"), role: .destructive) { showAbandonConfirmation = true }.disabled(busy)
                }
            }
            .settingsSurface()
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Text("Claude Code"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if attempt == nil { dismiss() }
                        else if current { startAction { try await cancelLogin(); if attempt == nil { dismiss() } } }
                        else { showAbandonConfirmation = true }
                    } label: { Text(t("Закрыть", "Close", "Закрити")).accentActionForeground(minimumContrast: 4.5) }.disabled(busy)
                }
            }
            .confirmationDialog(t("Удалить API-ключ только с этого сервера для входа в аккаунт?", "Remove this server’s API key to sign into an account?", "Видалити API-ключ лише з цього сервера для входу в акаунт?"), isPresented: $showRemoveConfirmation, titleVisibility: .visible) {
                Button(t("Удалить", "Remove", "Видалити"), role: .destructive) { startAction { try await removeAPIKey() } }
                Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
            }
            .confirmationDialog(t("Отмена входа не подтверждена. Ссылка может действовать до истечения срока.", "Cancellation was not confirmed. The link may remain valid until expiry.", "Скасування входу не підтверджено. Посилання може діяти до закінчення строку."), isPresented: $showAbandonConfirmation, titleVisibility: .visible) {
                Button(t("Закрыть", "Close", "Закрити"), role: .destructive) { attempt = nil; code = ""; dismiss() }
                Button(t("Остаться", "Stay", "Залишитися"), role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(busy || attempt != nil)
        .task(id: String(scenePhase == .active) + "|" + String(api.isNetworkActive)) {
            guard sameScope else { dismiss(); return }
            guard current, supported == nil, attempt == nil, !completed, !busy else { return }
            busy = true; defer { busy = false }
            do { try await refreshCapabilities() }
            catch { if sameScope && !Task.isCancelled { errorText = issue } }
        }
        .task(id: pollKey) {
            guard scenePhase == .active, let id = attempt?.id else { return }
            for _ in 0..<300 {
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
                guard sameScope, scenePhase == .active, !Task.isCancelled, attempt?.id == id else { return }
                if busy || !api.isNetworkActive { continue }
                do {
                    let result = try await scopedCall(route.prefix + "loginStatus", ["loginId": id])
                    guard attempt?.id == id, !busy else { continue }
                    try await apply(result, existingID: id)
                    if attempt == nil { return }
                } catch {
                    guard sameScope, scenePhase == .active, !Task.isCancelled, attempt?.id == id else { return }
                    errorText = issue
                    continue
                }
            }
        }
        .onChange(of: sameScope) { matches in
            if !matches { actionTask?.cancel(); attempt = nil; code = ""; dismiss() }
        }
        .onDisappear { actionTask?.cancel(); actionTask = nil; attempt = nil; code = "" }
    }

    private func startAction(_ operation: @escaping @MainActor () async throws -> Void) {
        guard current, !busy else { return }
        busy = true; errorText = nil; notice = nil
        actionTask?.cancel()
        actionTask = Task { @MainActor in
            defer { busy = false; actionTask = nil }
            do { try await operation() }
            catch { if sameScope && !Task.isCancelled { errorText = issue } }
        }
    }

    private func scopedCall(_ method: String, _ params: CodexJSON = [:]) async throws -> CodexJSON {
        guard current, !Task.isCancelled else { throw CancellationError() }
        let result = try await api.call(method, params, allowWakeRetry: false)
        guard current, !Task.isCancelled else { throw CancellationError() }
        return result
    }

    private func refreshCapabilities() async throws {
        supported = nil; apiConfigured = nil
        if route == .standalone {
            let result = try await scopedCall("claude/auth/loginCapabilities")
            supported = result["accountLogin"] as? Bool == true
        } else {
            let result = try await scopedCall("ensemble/memberCapabilities")
            let members = result["members"] as? [CodexJSON] ?? []
            supported = result["managed"] as? Bool == true && members.first(where: { $0["program"] as? String == "claude" })?["accountLogin"] as? Bool == true
        }
        guard supported == true else { return }
        let method = route == .standalone ? "claude/auth/status" : "ensemble/claude/apiStatus"
        let status = try await scopedCall(method)
        guard let configured = status["configured"] as? Bool else { throw GatewayError("API status unavailable") }
        apiConfigured = configured
    }

    private func removeAPIKey() async throws {
        guard supported == true, apiConfigured == true, attempt == nil else { throw GatewayError("Invalid account state") }
        if route == .standalone {
            guard current else { throw CancellationError() }
            try await api.removeClaudeAPIKey(refresh: false)
            guard sameScope else { throw CancellationError() }
        } else {
            let result = try await scopedCall("ensemble/claude/apiRemove", ["confirmed": true])
            guard result["configured"] as? Bool == false else { throw GatewayError("Unconfirmed key removal") }
            if !api.profileScope.isEmpty { ProviderKeyVault.remove(scope: api.profileScope, id: "ensemble-claude-api") }
        }
        apiConfigured = false
        let backupID = route == .ensemble ? "ensemble-claude-api" : "claude-api"
        if !api.profileScope.isEmpty && ProviderKeyVault.records(scope: api.profileScope).contains(where: { $0.id == backupID }) {
            notice = t("API-ключ удалён на сервере, но резервная копия Keychain не очищена.", "API key removed on the server, but Keychain backup was not cleared.", "API-ключ видалено на сервері, але резервну копію Keychain не очищено.")
        }
    }

    private static func verifiedURL(_ value: String) -> URL? {
        guard value.utf8.count <= 4096, value.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
              let url = URLComponents(string: value), url.scheme == "https", url.host == "claude.ai",
              url.port == nil, url.user == nil, url.password == nil, url.fragment == nil,
              url.percentEncodedPath == "/oauth/authorize", let query = url.percentEncodedQuery, !query.isEmpty,
              query.range(of: #"^[A-Za-z0-9._~%+&=-]+$"#, options: .regularExpression) != nil else { return nil }
        return url.url
    }

    private func apply(_ result: CodexJSON, existingID: String? = nil) async throws {
        guard current, !Task.isCancelled, let state = result["state"] as? String else { throw GatewayError("Invalid account response") }
        if let existingID {
            guard attempt?.id == existingID, result["loginId"] == nil || result["loginId"] as? String == existingID else { return }
        }
        switch state {
        case "starting", "awaitingCode", "verifying":
            guard let id = result["loginId"] as? String ?? existingID,
                  id.range(of: "^[A-Za-z0-9_-]{1,100}$", options: .regularExpression) != nil else { throw GatewayError("Invalid account attempt") }
            let url: URL?
            if state == "awaitingCode" {
                if let raw = result["verificationUrl"] as? String {
                    guard let verified = Self.verifiedURL(raw) else { throw GatewayError("Invalid authorization link") }
                    url = verified
                } else { url = attempt?.id == id ? attempt?.url : nil }
                guard url != nil else { throw GatewayError("Missing authorization link") }
            } else { url = nil; code = "" }
            attempt = Attempt(id: id, state: state, url: url)
            errorText = nil
        case "authenticated":
            attempt = nil; code = ""; completed = true; errorText = nil
            try await finishConnection()
        case "cancelled":
            attempt = nil; code = ""; errorText = nil
            notice = t("Вход отменён.", "Sign-in cancelled.", "Вхід скасовано.")
        case "failed", "expired":
            attempt = nil; code = ""
            errorText = state == "expired" ? t("Срок действия ссылки истёк.", "The link expired.", "Строк дії посилання закінчився.") : t("Вход не завершён.", "Sign-in failed.", "Вхід не завершено.")
        default: throw GatewayError("Unknown account state")
        }
    }

    private func submitCode() {
        guard current, !busy, validCode, let id = attempt?.id, attempt?.state == "awaitingCode" else { return }
        let submitted = code; code = ""
        startAction {
            let result = try await scopedCall(route.prefix + "loginSubmit", ["loginId": id, "code": submitted, "confirmed": true])
            try await apply(result, existingID: id)
        }
    }

    private func cancelLogin() async throws {
        guard let id = attempt?.id else { return }
        let result = try await scopedCall(route.prefix + "loginCancel", ["loginId": id, "confirmed": true])
        try await apply(result, existingID: id)
        guard attempt == nil else { throw GatewayError("Cancellation not confirmed") }
    }

    private func finishConnection() async throws {
        guard completed, sameScope, current else { throw CancellationError() }
        try await onAuthenticated()
        if sameScope { dismiss() }
    }
}
