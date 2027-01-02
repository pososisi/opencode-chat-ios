import SwiftUI

struct OmniRouteProviderListView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var showsCloseButton = false
    @State private var connections: [OmniRouteConnection] = []
    @State private var search = ""
    @State private var selected: OmniRouteUpstream?
    @State private var selectedScope = ""
    @State private var busy = false
    @State private var loading = false
    @State private var loaded = false
    @State private var errorText: String?
    @State private var removing: OmniRouteUpstream?
    @State private var restoring: OmniRouteSavedAccount?

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var ready: Bool { store.isOpenCodeFree && store.isNetworkActive && store.omniRouteRecord?.baseURL == OmniRouteBootstrap.endpoint && !store.omniRouteSettingUp && store.omniRouteSetupError == nil }
    private var filtered: [OmniRouteUpstream] {
        let matches = OmniRouteUpstream.catalog.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search) }
        // Stable partition: keep existing catalog order within each group.
        // A configured account stays at the top even when its key is being checked.
        let connectedIDs = Set(connections.map(\.provider))
        return matches.filter { connectedIDs.contains($0.id) }
            + matches.filter { !connectedIDs.contains($0.id) }
    }

    private var catalogSnapshot: MenuContentSnapshot {
        let rows = connections.map { [$0.id, $0.provider, $0.name] }.sorted { $0[0] < $1[0] }
        let saved = store.omniRouteSavedAccounts.map { [$0.id, $0.provider, $0.name] }.sorted { $0[0] < $1[0] }
        return MenuContentSnapshot(store.menuReceiptScope, search, rows, saved, ready,
            busy, loading, loaded, store.omniRouteSettingUp, store.isNetworkActive,
            errorText, store.omniRouteSetupError, AppLanguage.current.code, paletteRevision)
    }

    var body: some View {
        StableMenuContent(snapshot: catalogSnapshot) {
        List {
            Section {
                if store.omniRouteSettingUp || loading { ProgressView(t("Подключаем…", "Connecting…", "Підключаємо…")) }
                else if !ready {
                    Button(t("Подключить OmniRoute", "Connect OmniRoute", "Підключити OmniRoute")) {
                        Task { await store.ensureManagedOmniRoute(); await reload() }
                    }.disabled(busy || !store.isNetworkActive)
                } else {
                    Label(t("OmniRoute подключён", "OmniRoute connected", "OmniRoute підключено"), systemImage: "checkmark.circle.fill").foregroundStyle(AppTheme.mint)
                }
                if let message = errorText ?? store.omniRouteSetupError { Text(verbatim: message).font(.footnote).foregroundStyle(.red) }
            } footer: {
                Text(t("Добавляйте бесплатные аккаунты. OmniRoute выбирает модель сам. Проверка ключа может расходовать квоту.", "Add free accounts. OmniRoute chooses the model. Key validation may use quota.", "Додавайте безкоштовні акаунти. OmniRoute вибирає модель сам. Перевірка ключа може витрачати квоту."))
            }.listRowBackground(AppTheme.cardBackground)
            if ready {
                let missing = store.omniRouteSavedAccounts.filter { saved in !connections.contains { $0.id == saved.id } && OmniRouteUpstream.contains(saved.provider) }
                if !missing.isEmpty && loaded && !loading {
                    Section(t("Ключи из Keychain", "Keys from Keychain", "Ключі з Keychain")) {
                        ForEach(missing) { account in
                            Button { restoring = account } label: {
                                Label(account.provider + " · " + account.name, systemImage: "key.icloud")
                            }.disabled(busy)
                        }
                    }.listRowBackground(AppTheme.cardBackground)
                }
            }
            Section(t("Провайдеры", "Providers", "Провайдери")) {
                ForEach(filtered) { provider in
                    let connected = connections.contains { $0.provider == provider.id }
                    Button { open(provider) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: provider.name).font(.headline).foregroundStyle(.primary)
                                if !connected {
                                    Text(provider.creditOnly ? t("Стартовый кредит", "Signup credit", "Стартовий кредит") : t("Бесплатный тариф", "Free tier", "Безкоштовний тариф"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if provider.oauthKeyHandoff {
                                    Text("OAuth").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if connected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title2).foregroundStyle(AppTheme.accent)
                                    .accessibilityLabel(t("Подключён", "Connected", "Підключено"))
                            } else {
                                Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(AppTheme.accent)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!ready || busy)
                    .accessibilityHint(t("Добавить аккаунт", "Add account", "Додати акаунт"))
                    .padding(.vertical, 4)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if connected && ready && !busy {
                            Button { removing = provider } label: {
                                Label(t("Отключить", "Disconnect", "Відключити"), systemImage: "trash")
                            }.tint(.red)
                        }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        if connected && ready && !busy {
                            Button { open(provider) } label: {
                                Label(t("Добавить аккаунт", "Add account", "Додати акаунт"), systemImage: "plus")
                            }.tint(AppTheme.accent)
                        }
                    }
                }
            }.listRowBackground(AppTheme.cardBackground)
        }
        .settingsSurface()
        }.equatable()
        .searchable(text: $search, prompt: t("Найти провайдера", "Find provider", "Знайти провайдера"))
        .navigationTitle(t("Модели", "Models", "Моделі"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Text(t("Закрыть", "Close", "Закрити")).accentActionForeground(minimumContrast: 4.5) } } }
        }
        .task { await reload() }
        .onChange(of: store.omniRouteSettingUp) { working in if !working { Task { await reload() } } }
        .refreshable { await reload() }
        .sheet(item: $selected, onDismiss: { selectedScope = "" }) { provider in
            let scope = selectedScope
            OmniRouteAccountConnectionView(provider: provider, scope: scope) { receipt in
                guard ready, store.menuReceiptScope == scope else { return }
                if !connections.contains(where: { $0.id == receipt.id }) { connections.append(receipt) }
                Task { await refreshAfterAdd(receipt, scope: scope) }
            }
        }
        .confirmationDialog(t("Отключить аккаунт?", "Disconnect account?", "Відключити акаунт?"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { provider in
            let accounts = connections.filter { $0.provider == provider.id }
            ForEach(accounts) { account in
                Button(accounts.count == 1 ? t("Отключить", "Disconnect", "Відключити") : account.name, role: .destructive) {
                    removing = nil
                    Task { await disconnect(account) }
                }
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) { removing = nil }
        } message: { provider in
            Text(verbatim: provider.name)
        }
        .alert(t("Восстановить ключ?", "Restore key?", "Відновити ключ?"), isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })) {
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) { restoring = nil }
            Button(t("Восстановить", "Restore", "Відновити")) {
                guard let account = restoring else { return }
                restoring = nil
                Task { await save(account.provider, key: account.key, replacing: account.id) }
            }
        } message: {
            Text(t("Ключ будет передан только OmniRoute на выбранном сервере.", "The key will be sent only to OmniRoute on the selected server.", "Ключ буде передано лише OmniRoute на вибраному сервері."))
        }
    }

    @MainActor private func open(_ provider: OmniRouteUpstream) {
        guard ready, !busy else { return }
        selectedScope = store.menuReceiptScope
        selected = provider
    }

    @MainActor private func refreshAfterAdd(_ receipt: OmniRouteConnection, scope: String) async {
        guard ready, !busy, store.menuReceiptScope == scope, !Task.isCancelled else { return }
        busy = true; defer { busy = false }
        do {
            for delay in [0, 2, 4, 7] {
                if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000) }
                guard ready, store.menuReceiptScope == scope else { return }
                await reload()
                guard ready, store.menuReceiptScope == scope, !Task.isCancelled else { return }
                if connections.first(where: { $0.id == receipt.id })?.active == true {
                    try? await store.refreshOmniRouteFillFirst(expectedScope: scope)
                    break
                }
            }
        } catch { if !Task.isCancelled, store.menuReceiptScope == scope { errorText = L10n.error(error) } }
    }

    @MainActor private func disconnect(_ account: OmniRouteConnection) async {
        guard ready, !busy, connections.contains(where: { $0.id == account.id }) else { return }
        busy = true; defer { busy = false }
        do {
            try await store.deleteOmniRouteAccount(account.id)
            connections.removeAll { $0.id == account.id }
            await reload()
        } catch {
            if !Task.isCancelled { errorText = L10n.error(error) }
        }
    }

    @MainActor private func reload() async {
        guard ready, !loading else { return }
        loading = true; defer { loading = false }
        let scope = store.menuReceiptScope
        do {
            let rows = try await store.loadOmniRouteConnections()
            guard ready, store.menuReceiptScope == scope, !Task.isCancelled else { return }
            connections = rows; loaded = true; errorText = nil
        } catch { if !Task.isCancelled, store.menuReceiptScope == scope { errorText = L10n.error(error) } }
    }

    @MainActor private func save(_ provider: String, key: String, replacing: String? = nil) async {
        guard ready, !busy else { return }
        busy = true; defer { busy = false }
        do {
            let receipt = try await store.addOmniRouteAccount(provider: provider, key: key, replacing: replacing)
            if !connections.contains(where: { $0.id == receipt.id }) { connections.append(receipt) }
            for delay in [0, 2, 4, 7] {
                if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000) }
                guard ready else { return }
                await reload()
                if connections.first(where: { $0.id == receipt.id })?.active == true {
                    try? await store.refreshOmniRouteFillFirst()
                    break
                }
            }
        } catch { if !Task.isCancelled { errorText = L10n.error(error) } }
    }
}

/// A free-profile account editor, never an ordinary OpenCode custom provider.
/// Only documented API-key browser handoffs in the pinned FREE catalog
/// are offered: OpenRouter and BazaarLink.
@MainActor
private struct OmniRouteAccountConnectionView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let provider: OmniRouteUpstream
    let scope: String
    let onSaved: (OmniRouteConnection) -> Void
    @State private var useKey = false
    @State private var key = ""
    @State private var code = ""
    @State private var attempt: OmniRouteOAuthAttempt?
    @State private var issued = ""
    @State private var busy = false
    @State private var issue: String?
    @State private var work: Task<Void, Never>?
    @State private var generation = UUID()

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    // Browser sign-in backgrounds the app and suspends its networking.
    // Keep the in-memory attempt while the exact profile stays selected;
    // only an actual mutation requires a currently active network lease.
    private var sameScope: Bool {
        !scope.isEmpty && store.menuReceiptScope == scope && store.isOpenCodeFree && OmniRouteUpstream.contains(provider.id)
    }
    private var current: Bool {
        sameScope && store.isNetworkActive &&
        store.omniRouteRecord?.baseURL == OmniRouteBootstrap.endpoint && store.omniRouteSetupError == nil &&
        !store.omniRouteSettingUp
    }

    var body: some View {
        NavigationStack {
            List {
                if provider.oauthKeyHandoff && !useKey {
                    Section {
                        Text(t("Войдите на официальном сайте \(provider.name) и подтвердите отдельный API-ключ. Для FREE используйте аккаунт без платного пополнения. Провайдер может списывать кредиты при платных запросах.", "Sign in at \(provider.name) and approve a separate API key. For FREE, use an account without paid top-ups. The provider can charge credits for paid requests.", "Увійдіть на сайті \(provider.name) та підтвердьте окремий API-ключ. Для FREE використовуйте акаунт без платного поповнення. Провайдер може списувати кредити за платні запити."))
                            .font(.footnote).foregroundStyle(.secondary)
                        if issued.isEmpty {
                            WelcomeAction(title: t("Войти через \(provider.name)", "Sign in with \(provider.name)", "Увійти через \(provider.name)"), action: begin)
                                .disabled(!current || busy)
                            if attempt != nil {
                                SecureField(t("Одноразовый код с сайта", "Single-use code from website", "Одноразовий код із сайту"), text: $code)
                                    .textContentType(.oneTimeCode).textInputAutocapitalization(.never).autocorrectionDisabled()
                                WelcomeAction(title: t("Подтвердить код", "Confirm code", "Підтвердити код"), action: exchange)
                                    .disabled(!current || busy || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                Button(t("Начать заново", "Start again", "Почати знову")) { clear(); begin() }
                                    .disabled(busy || !current)
                            }
                        } else {
                            Label(t("Ключ получен", "Key received", "Ключ отримано"), systemImage: "checkmark.circle")
                                .foregroundStyle(AppTheme.accent)
                            WelcomeAction(title: t("Сохранить и подключить", "Save and connect", "Зберегти та підключити")) { save(issued) }
                                .disabled(!current || busy || !OmniRouteOAuthAttempt.validKey(issued, provider: provider))
                        }
                        if let website = OmniRouteOAuthAttempt.revokeWebsite(provider: provider) {
                            Link(t("Управление ключами", "Manage keys", "Керування ключами"), destination: website)
                                .font(.footnote)
                        }
                    } footer: {
                        Text(t("Ключ передаётся только в OmniRoute на выбранном сервере. Проверка ключа может расходовать квоту.", "The key goes only to OmniRoute on the selected server. Key validation may use quota.", "Ключ передається лише в OmniRoute на вибраному сервері. Перевірка ключа може витрачати квоту."))
                    }.listRowBackground(AppTheme.cardBackground)
                    Section {
                        Button { clear(); useKey = true } label: { Label("API key", systemImage: "key") }
                            .disabled(busy || !current)
                    }.listRowBackground(AppTheme.cardBackground)
                } else {
                    Section {
                        if provider.oauthKeyHandoff {
                            Button { clear(); useKey = false } label: { Label("OAuth", systemImage: "person.crop.circle.badge.checkmark") }
                                .disabled(busy || !current)
                        }
                        SecureField("API key", text: $key)
                            .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if let url = URL(string: provider.website), url.scheme == "https" {
                            Link(t("Получить ключ", "Get key", "Отримати ключ"), destination: url)
                        }
                    } footer: {
                        Text(t("Используйте только бесплатный аккаунт без платного автопополнения. При подключении OmniRoute проверит ключ.", "Use a free account without paid auto-top-up. OmniRoute will verify the key.", "Використовуйте лише безкоштовний акаунт без платного автопоповнення. OmniRoute перевірить ключ."))
                    }.listRowBackground(AppTheme.cardBackground)
                    Section {
                        WelcomeAction(title: t("Сохранить и подключить", "Save and connect", "Зберегти та підключити")) { save(key.trimmingCharacters(in: .whitespacesAndNewlines)) }
                            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy || !current)
                    }.listRowBackground(AppTheme.cardBackground)
                }
                if busy { ProgressView() }
                if let issue { Text(verbatim: issue).font(.footnote).foregroundStyle(.red) }
            }
            .settingsSurface()
            .navigationTitle(provider.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("Отмена", "Cancel", "Скасувати")) { clear(); dismiss() }.accentActionForeground(minimumContrast: 4.5)
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .onChange(of: sameScope) { valid in if !valid { clear(); dismiss() } }
        .onDisappear { clear() }
    }
    private func clear() {
        generation = UUID()
        work?.cancel(); work = nil
        key = ""; code = ""; issued = ""; attempt = nil; busy = false; issue = nil
    }
    private func begin() {
        guard current, !busy, provider.oauthKeyHandoff else { return }
        do {
            if let attempt, attempt.expiresAt > Date() { openURL(attempt.authorizationURL); return }
            attempt = try .fresh(provider: provider)
            code = ""; issue = nil
            if let attempt { openURL(attempt.authorizationURL) }
        } catch { issue = t("Не удалось начать вход.", "Could not start sign-in.", "Не вдалося розпочати вхід.") }
    }
    private func exchange() {
        guard current, !busy, provider.oauthKeyHandoff, let attempt else { return }
        self.attempt = nil
        let value = code; code = ""
        let receipt = UUID(); generation = receipt; busy = true; issue = nil
        work = Task { @MainActor in
            defer { if generation == receipt { busy = false; work = nil } }
            do {
                let result = try await attempt.exchange(code: value, provider: provider)
                guard current, generation == receipt, !Task.isCancelled else { return }
                issued = result
            } catch {
                guard current, generation == receipt, !Task.isCancelled else { return }
                issue = t("Код не подтверждён. Проверьте ключи провайдера и начните заново.", "Code exchange not confirmed. Check provider keys and start again.", "Код не підтверджено. Перевірте ключі провайдера і почніть заново.")
            }
        }
    }
    private func save(_ value: String) {
        guard current, !busy, !value.isEmpty else { return }
        if provider.oauthKeyHandoff && !useKey && (!OmniRouteOAuthAttempt.validKey(value, provider: provider) || value != issued) { return }
        let receipt = UUID(); generation = receipt; busy = true; issue = nil
        key = ""; issued = ""
        work = Task { @MainActor in
            defer { if generation == receipt { busy = false; work = nil } }
            do {
                let connection = try await store.addOmniRouteAccount(provider: provider.id, key: value, expectedScope: scope)
                guard current, generation == receipt, !Task.isCancelled else { return }
                guard connection.provider == provider.id,
                      store.omniRouteSavedAccounts.contains(where: { $0.id == connection.id && $0.provider == provider.id && $0.key == value }) else {
                    throw GatewayError("Unconfirmed OmniRoute account")
                }
                onSaved(connection)
                dismiss()
            } catch {
                guard current, generation == receipt, !Task.isCancelled else { return }
                issue = t("Сохранение не подтверждено. Проверьте список аккаунтов перед повторной попыткой.", "Save was not confirmed. Check accounts before retrying.", "Збереження не підтверджено. Перевірте акаунти перед повторною спробою.")
            }
        }
    }
}
