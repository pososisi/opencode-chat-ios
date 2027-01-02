import SwiftUI

private func cliCredentialText(_ ru: String, _ en: String, _ uk: String) -> String {
    CatalogLanguage.text(ru, en, uk)
}

/// The same owner-controlled secure form is used by settings and by the agent
/// request sheet. Opening either performs a read-only status check; it never
/// copies a saved secret or installs the tool automatically.
struct CLICredentialsSection: View {
    let tool: CLIHubTool
    let api: CodexGateway?
    var isCurrentScope: () -> Bool = { true }
    var onConfigured: (() -> Void)? = nil
    var onStatus: ((Bool?) -> Void)? = nil
    var onMutation: ((Bool) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.openedPullRefreshRevision) private var pullRefreshRevision
    @State private var configured: Bool?
    @State private var secret = ""
    @State private var busy = false
    @State private var notice = ""
    @State private var confirmDeletion = false
    @State private var deletionScope = ""
    @State private var savedLocally = false
    @State private var loadedScope = ""

    private var scope: String { api?.nativeAuthScope ?? store.cliCredentialScope }
    private var active: Bool {
        guard isCurrentScope(), !scope.isEmpty,
              let profileID = api?.diagnosticsProfileID ?? store.diagnosticsProfileID,
              EngineRegistry.shared.activeProfile?.id == profileID else { return false }
        if let api { return api.ready && api.isNetworkActive && URL(string: api.serverAddress).map(OpenCodeTransportPolicy.isSecureURL) == true }
        return store.isNetworkActive && store.connection != nil
    }
    private var ready: Bool { active && loadedScope == scope && configured != nil }
    private var label: String {
        guard let configured, loadedScope == scope else {
            return cliCredentialText("Состояние не проверено", "Status unverified", "Стан не перевірено")
        }
        return configured
            ? cliCredentialText("Ключ настроен на сервере", "Key configured on server", "Ключ налаштовано на сервері")
            : cliCredentialText("Нужен API-ключ", "API key required", "Потрібен API-ключ")
    }

    var body: some View {
        Section {
            if let variable = tool.credentialVariable {
                HStack {
                    Image(systemName: configured == true && loadedScope == scope ? "checkmark.circle.fill" : "key")
                        .foregroundStyle(configured == true && loadedScope == scope ? Color.green : AppTheme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(label)
                        Text(verbatim: variable).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                }
                SecureField(cliCredentialText("Введите API-ключ", "Enter API key", "Введіть API-ключ"), text: $secret)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(!ready || busy)
                Button {
                    let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
                    let original = scope
                    secret = ""
                    Task { await perform(.save(value), expectedScope: original) }
                } label: {
                    IntegrationCredentialActionLabel(title: cliCredentialText("Сохранить ключ", "Save key", "Зберегти ключ"), busy: busy)
                }
                .nativeStretchActionButton().tint(AppTheme.accent)
                .disabled(!ready || busy || !CLICredentialPolicy.validKey(secret.trimmingCharacters(in: .whitespacesAndNewlines)))
                if savedLocally && configured == false && loadedScope == scope {
                    Button(cliCredentialText("Восстановить из Keychain", "Restore from Keychain", "Відновити з Keychain")) {
                        guard let slot = CLICredentialPolicy.keychainSlot(scope: scope, tool: tool.id),
                              let value = KeychainStore.read(slot) else { savedLocally = false; return }
                        let original = scope
                        Task { await perform(.save(value), expectedScope: original) }
                    }
                    .disabled(!ready || busy)
                }
                if configured == true && loadedScope == scope || savedLocally && loadedScope == scope {
                    Button(role: .destructive) { deletionScope = scope; confirmDeletion = true } label: {
                        Text(cliCredentialText("Удалить ключ", "Remove key", "Видалити ключ"))
                    }
                    .disabled(!ready || busy)
                    .confirmationDialog(cliCredentialText("Удалить ключ с выбранного сервера и из Keychain?", "Remove the key from the selected server and Keychain?", "Видалити ключ з вибраного сервера та Keychain?"), isPresented: $confirmDeletion, titleVisibility: .visible) {
                        Button(cliCredentialText("Удалить ключ", "Remove key", "Видалити ключ"), role: .destructive) {
                            let original = deletionScope
                            deletionScope = ""
                            Task { await perform(.delete, expectedScope: original) }
                        }
                    }
                }
                if !notice.isEmpty { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            }
        } header: {
            Text(cliCredentialText("API-ключ", "API key", "API-ключ"))
        } footer: {
            Text(cliCredentialText("Ключ хранится в Keychain и на выбранном сервере. Агент не получает ключ в тексте чата. CLI использует его при запуске; процессы того же серверного пользователя не изолированы.",
                                   "The key is stored in Keychain and on the selected server. It is never sent to the agent as chat text. The CLI uses it when launched; processes running as the same server user are not isolated.",
                                   "Ключ зберігається в Keychain і на вибраному сервері. Агент не отримує ключ у тексті чату. CLI використовує його під час запуску; процеси того самого серверного користувача не ізольовані."))
        }
        .listRowBackground(AppTheme.cardBackground)
        .task(id: scope + "|" + tool.id) {
            confirmDeletion = false; deletionScope = ""
            secret = ""; notice = ""; configured = nil; savedLocally = false; loadedScope = ""
            if isCurrentScope() { onStatus?(nil) }
            // The button tasks can outlive this form's first view identity.
            // A later refresh must not reinterpret their responses for a new scope.
            if !busy && active { await perform(.status, expectedScope: scope) }
        }
        .onChange(of: pullRefreshRevision) { revision in
            guard revision != nil, active, !busy else { return }
            let original = scope
            Task { await perform(.status, expectedScope: original) }
        }
        .onDisappear { secret = "" }
    }

    @MainActor private func perform(_ operation: CLICredentialOperation, expectedScope: String) async {
        guard active, expectedScope == scope, !busy, tool.hasCredentialFields else { return }
        let original = expectedScope
        guard let slot = CLICredentialPolicy.keychainSlot(scope: original, tool: tool.id) else { return }
        let current = { !Task.isCancelled && isCurrentScope() && scope == original && active }
        if operation.expectsConfigured != nil && !ready { return }
        busy = true; notice = ""
        defer { busy = false }
        do {
            let result: Bool
            if let api {
                result = try await api.cliCredential(tool: tool.id, operation: operation, expectedScope: original, stillSelected: current)
            } else {
                result = try await store.cliCredential(tool: tool.id, operation: operation, expectedScope: original, stillSelected: current)
            }
            guard current() else { return }
            loadedScope = original
            configured = result
            switch operation {
            case .status: break
            case .save(let value):
                if !KeychainStore.save(value, for: slot) {
                    notice = cliCredentialText("Ключ сохранён на сервере, но Keychain недоступен.", "The key is saved on the server, but Keychain is unavailable.", "Ключ збережено на сервері, але Keychain недоступний.")
                }
            case .delete:
                KeychainStore.delete(slot)
            }
            savedLocally = KeychainStore.read(slot) != nil
            onStatus?(result)
            if result { onConfigured?() }
            if operation.expectsConfigured != nil { onMutation?(result) }
        } catch {
            guard current() else { return }
            // Remote errors may contain unexpected text. Never render their
            // content in a form that handles a secret.
            configured = nil
            onStatus?(nil)
            loadedScope = original
            savedLocally = KeychainStore.read(slot) != nil
            notice = cliCredentialText("Не удалось подтвердить состояние ключа. Проверьте подключение или обновите сервер.",
                                       "Could not verify the key status. Check the connection or update the server.",
                                       "Не вдалося підтвердити стан ключа. Перевірте підключення або оновіть сервер.")
        }
    }
}

struct CLICredentialsSheet: View {
    let tool: CLIHubTool
    let api: CodexGateway?
    let isCurrentScope: () -> Bool
    var onConfigured: (() -> Void)? = nil
    var onStatus: ((Bool?) -> Void)? = nil
    var onMutation: ((Bool) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var pullRefreshRevision: UUID?
    var body: some View {
        NavigationStack {
            List {
                if tool.hasCredentialFields {
                    CLICredentialsSection(tool: tool, api: api, isCurrentScope: isCurrentScope, onConfigured: onConfigured, onStatus: onStatus, onMutation: onMutation)
                }
            }
            .settingsSurface()
            .environment(\.openedPullRefreshRevision, pullRefreshRevision)
            .refreshable { if isCurrentScope() { pullRefreshRevision = UUID() } }
            .navigationTitle(tool.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(cliCredentialText("Закрыть", "Close", "Закрити")) { dismiss() }
                }
            }
            .tint(AppTheme.accent)
        }
    }
}
