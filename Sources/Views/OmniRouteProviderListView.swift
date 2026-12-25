import SwiftUI

struct OmniRouteProviderListView: View {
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
    @State private var removing: OmniRouteConnection?
    @State private var restoring: OmniRouteSavedAccount?

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var ready: Bool { store.isOpenCodeFree && store.isNetworkActive && store.omniRouteRecord?.baseURL == OmniRouteBootstrap.endpoint && !store.omniRouteSettingUp && store.omniRouteSetupError == nil }
    private var filtered: [OmniRouteUpstream] {
        OmniRouteUpstream.catalog.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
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
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: provider.name).font(.headline)
                                Text(provider.creditOnly ? t("Стартовый кредит", "Signup credit", "Стартовий кредит") : t("Бесплатный тариф", "Free tier", "Безкоштовний тариф"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { key = ""; selected = provider } label: { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(AppTheme.accent) }
                                .buttonStyle(.plain).disabled(!ready || busy)
                                .accessibilityLabel(t("Добавить ключ", "Add key", "Додати ключ"))
                        }
                        ForEach(connections.filter { $0.provider == provider.id }) { connection in
                            HStack {
                                Image(systemName: connection.active ? "checkmark.circle" : "clock")
                                    .foregroundStyle(connection.active ? AppTheme.mint : Color.secondary)
                                VStack(alignment: .leading) {
                                    Text(verbatim: connection.name).font(.subheadline)
                                    Text(connection.active ? t("Активен", "Active", "Активний") :
                                         (connection.status == "unknown" || connection.status == nil ? t("Проверяется", "Checking", "Перевіряється") : t("Неактивен", "Inactive", "Неактивний")))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) { removing = connection } label: { Image(systemName: "trash") }
                                    .buttonStyle(.plain).disabled(!ready || busy)
                            }
                        }
                    }.padding(.vertical, 4)
                }
            }.listRowBackground(AppTheme.cardBackground)
        }
        .settingsSurface()
        .searchable(text: $search, prompt: t("Найти провайдера", "Find provider", "Знайти провайдера"))
        .navigationTitle(t("Модели", "Models", "Моделі"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton { ToolbarItem(placement: .cancellationAction) { Button(t("Закрыть", "Close", "Закрити")) { dismiss() } } }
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
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Отмена", "Cancel", "Скасувати")) { selected = nil } } }
            }
        }
        .alert(t("Отключить аккаунт?", "Disconnect account?", "Відключити акаунт?"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) { removing = nil }
            Button(t("Отключить", "Disconnect", "Відключити"), role: .destructive) {
                guard let account = removing else { return }
                removing = nil
                Task {
                    busy = true; defer { busy = false }
                    do { try await store.deleteOmniRouteAccount(account.id); await reload() }
                    catch { errorText = L10n.error(error) }
                }
            }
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
