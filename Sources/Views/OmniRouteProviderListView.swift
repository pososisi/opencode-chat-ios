import SwiftUI

struct OmniRouteProviderListView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var showsCloseButton = false
    @State private var connections: [OmniRouteConnection] = []
    @State private var search = ""
    @State private var selected: OmniRouteUpstream?
    @State private var key = ""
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
                Text(t("Добавляйте ключи бесплатных аккаунтов. OmniRoute выбирает модель сам. Проверка ключа может расходовать квоту.", "Add keys from free accounts. OmniRoute chooses the model. Key validation may use quota.", "Додавайте ключі безкоштовних акаунтів. OmniRoute вибирає модель сам. Перевірка ключа може витрачати квоту."))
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
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: provider.name).font(.headline)
                            if !connected {
                                Text(provider.creditOnly ? t("Стартовый кредит", "Signup credit", "Стартовий кредит") : t("Бесплатный тариф", "Free tier", "Безкоштовний тариф"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if connected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title2).foregroundStyle(AppTheme.accent)
                                .accessibilityLabel(t("Подключён", "Connected", "Підключено"))
                        } else {
                            Button { key = ""; selected = provider } label: { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(AppTheme.accent) }
                                .buttonStyle(.plain).disabled(!ready || busy)
                                .accessibilityLabel(t("Добавить ключ", "Add key", "Додати ключ"))
                        }
                    }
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
                            Button { key = ""; selected = provider } label: {
                                Label(t("Добавить ключ", "Add key", "Додати ключ"), systemImage: "plus")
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
        .sheet(item: $selected, onDismiss: { key = "" }) { provider in
            NavigationStack {
                List {
                    Section {
                        SecureField("API key", text: $key)
                            .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if let url = URL(string: provider.website), url.scheme == "https" {
                            Link(t("Получить ключ", "Get key", "Отримати ключ"), destination: url)
                        }
                    } footer: {
                        Text(t("Используйте только бесплатный аккаунт без платного автопополнения. При подключении OmniRoute проверит ключ.", "Use a free account without paid auto-top-up. OmniRoute will verify the key.", "Використовуйте лише безкоштовний акаунт без платного автопоповнення. OmniRoute перевірить ключ."))
                    }
                    Section {
                        Button(t("Сохранить и подключить", "Save and connect", "Зберегти та підключити")) {
                            let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
                            selected = nil; key = ""
                            Task { await save(provider.id, key: value) }
                        }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy || !ready)
                    }
                }
                .settingsSurface()
                .navigationTitle(provider.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button { selected = nil } label: { Text(t("Отмена", "Cancel", "Скасувати")).accentActionForeground(minimumContrast: 4.5) } } }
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
        do { connections = try await store.loadOmniRouteConnections(); loaded = true; errorText = nil }
        catch { if !Task.isCancelled { errorText = L10n.error(error) } }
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
