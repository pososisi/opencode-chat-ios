import SwiftUI

@MainActor
struct Context7Settings: View {
    let api: CodexGateway?
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var busyID: UUID?
    private var busy: Bool { busyID != nil }
    @State private var key = ""
    @State private var useExisting = false
    @State private var configured = false
    @State private var keyBound = false
    @State private var aliasPresent = false
    @State private var compatibleAlias = false
    @State private var conflict = false
    @State private var loaded = false
    @State private var issue: String?
    @State private var confirm = false
    @State private var confirmationScope = ""
    private let url = "https://mcp.context7.com/mcp"
    private var scope: String { api?.nativeAuthScope ?? store.menuReceiptScope }
    private var connected: Bool { api.map { $0.ready && $0.isNetworkActive } ?? (store.connection != nil && store.isNetworkActive) }
    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Context7", detail: t("Документация и примеры библиотек через удалённый MCP.", "Library documentation and examples via remote MCP.", "Документація та приклади бібліотек через віддалений MCP."), symbol: "books.vertical", metadata: .service("context7"), embeddedInSection: true)
                Text(verbatim: url).font(.caption.monospaced()).textSelection(.enabled)
                Text(verbatim: t("Подключение сохраняется только для выбранного профиля. Запросы документации могут расходовать квоту. Никогда не отправляйте исходники проекта, токены или секреты.", "Configuration applies only to the selected profile. Documentation requests may use quota. Never send project source or credentials.", "Налаштування зберігається лише для вибраного профілю. Запити документації можуть витрачати квоту. Ніколи не надсилайте код проєкту або секрети."))
                    .font(.footnote).foregroundStyle(.secondary)
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                if busy { ProgressView() }
                if loaded {
                    if conflict {
                        Label(t("Имя Context7 уже занято другой настройкой", "Context7 conflicts with an existing configuration", "Ім’я Context7 зайняте іншим налаштуванням"), systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.warning)
                    } else {
                        Label(configured ? t("MCP настроен", "MCP configured", "MCP налаштовано") : t("MCP не настроен", "MCP not configured", "MCP не налаштовано"), systemImage: configured ? "checkmark.circle" : "circle")
                        if configured { Text(verbatim: t("Запись подтверждена сервером. Доступность удалённого MCP ещё не проверялась.", "Configuration confirmed by the server. Remote MCP availability has not been verified.", "Запис підтверджено сервером. Доступність віддаленого MCP ще не перевірено.")).font(.footnote).foregroundStyle(.secondary) }
                        if keyBound {
                            Text(verbatim: t("Используется сохранённый ключ Context7. Для замены используйте настройки MCP / API-ключей.", "A saved Context7 key is bound. To replace it, use MCP / API key settings.", "Використовується збережений ключ Context7. Для заміни скористайтесь налаштуваннями MCP / API-ключів.")).font(.footnote).foregroundStyle(.secondary)
                        } else {
                            if compatibleAlias {
                                Toggle(t("Использовать сохранённый ключ", "Use saved key", "Використати збережений ключ"), isOn: $useExisting).disabled(busy)
                                    .onChange(of: useExisting) { if $0 { key = "" } }
                            } else if aliasPresent {
                                Text(verbatim: t("Имя ключа занято другими настройками; можно сохранить MCP без ключа.", "The key alias is already used by different settings; configure without a key.", "Ім’я ключа зайняте іншими налаштуваннями; можна зберегти MCP без ключа.")).font(.footnote).foregroundStyle(.secondary)
                            }
                            if !useExisting && !aliasPresent {
                                SecureField(t("API-ключ (необязательно)", "API key (optional)", "API-ключ (необов’язково)"), text: $key).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
                            }
                        }
                        Button { confirmationScope = scope; confirm = true } label: { IntegrationCredentialActionLabel(title: t("Сохранить Context7", "Save Context7", "Зберегти Context7"), busy: false) }
                            .nativeStretchActionButton().tint(AppTheme.accent).disabled(!connected || busy || (configured && (keyBound || (!useExisting && key.isEmpty))))
                    }
                }
                if let issue { Text(verbatim: issue).font(.footnote).foregroundStyle(AppTheme.danger) }
                Button(t("Проверить настройку", "Check configuration", "Перевірити налаштування")) { Task { await reload() } }.disabled(busy || !connected)
            } header: { Text(verbatim: t("Выбранный сервер", "Selected server", "Вибраний сервер")) }
            Section {
                IntegrationDocumentationLink(title: "Context7", destination: URL(string: "https://context7.com/")!)
                IntegrationDocumentationLink(title: "GitHub · Context7", destination: URL(string: "https://github.com/upstash/context7")!)
            }
        }
        .integrationSurface().navigationTitle("Context7").navigationBarTitleDisplayMode(.inline)
        .task(id: scope) { busyID = nil; confirm = false; confirmationScope = ""; key = ""; useExisting = false; loaded = false; await reload() }
        .onDisappear { key = "" }
        .confirmationDialog(t("Сохранить настройку Context7?", "Save Context7 configuration?", "Зберегти налаштування Context7?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(t("Подтвердить", "Confirm", "Підтвердити")) {
                guard confirmationScope == scope else { key = ""; return }
                let submitted = key.trimmingCharacters(in: .whitespacesAndNewlines); key = ""
                let reuse = useExisting, receipt = confirmationScope
                Task { await save(submitted, useExisting: reuse, expectedScope: receipt) }
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: { Text(verbatim: t("Сохранить точный HTTPS MCP и, при выборе, привязать ключ к mcp.context7.com. Запросы документации сейчас не выполняются.", "Save this exact HTTPS MCP endpoint and optionally bind a key to mcp.context7.com. No documentation request will be made now.", "Зберегти точний HTTPS MCP та за вибором прив’язати ключ до mcp.context7.com. Запити документації зараз не виконуються.")) }
    }
    private func apply(_ result: CodexJSON) throws {
        guard let rows = result["mcp"] as? [CodexJSON], let keys = result["keys"] as? [CodexJSON] else { throw GatewayError("No Context7 configuration receipt") }
        let row = rows.first { $0["name"] as? String == "context7" }
        let alias = keys.first { $0["id"] as? String == "context7" }
        aliasPresent = alias != nil
        compatibleAlias = alias?["host"] as? String == "mcp.context7.com" && (alias?["header"] as? String)?.lowercased() == "authorization" && alias?["scheme"] as? String == "bearer"
        if !compatibleAlias { useExisting = false }
        conflict = row.map { $0["url"] as? String != url || ($0["service"] != nil && $0["service"] as? String != "context7") } ?? false
        keyBound = row?["service"] as? String == "context7"
        if keyBound && !compatibleAlias { conflict = true }
        configured = row != nil && !conflict
        loaded = true
        onObserved?(conflict ? .unverified : configured ? .configured : .notConfigured)
    }
    private func reload() async {
        guard connected, !busy else { return }
        let receipt = scope, operation = UUID(); busyID = operation; issue = nil
        defer { if busyID == operation { busyID = nil } }
        do {
            let result: CodexJSON
            if let api { result = try await api.call("custom/list", allowWakeRetry: false) }
            else { result = try await store.agentMemoryList() }
            guard scope == receipt, busyID == operation, !Task.isCancelled else { return }
            try apply(result)
        } catch { if scope == receipt && busyID == operation && !Task.isCancelled { loaded = false; issue = t("Не удалось проверить настройку. Проверьте подключение и обновление сервера.", "Could not check configuration. Check connection and server version.", "Не вдалося перевірити налаштування. Перевірте з’єднання й версію сервера."); onObserved?(.unverified) } }
    }
    private func save(_ secret: String, useExisting: Bool, expectedScope: String) async {
        guard connected, loaded, !conflict, !busy, scope == expectedScope else { return }
        let receipt = scope, operation = UUID(); busyID = operation; issue = nil
        defer { if busyID == operation { busyID = nil } }
        do {
            var params: CodexJSON = ["confirmed":true,"useExisting":useExisting]
            if !secret.isEmpty { params["key"] = secret }
            let result: CodexJSON
            if let api { result = try await api.call("custom/context7/save", params, allowWakeRetry: false) }
            else { result = try await store.updateAgentMemory(operation: "context7/save", payload: params) }
            guard scope == receipt, busyID == operation, !Task.isCancelled else { return }
            try apply(result)
            guard configured, (secret.isEmpty && !useExisting) || keyBound else { throw GatewayError("Context7 setup not confirmed") }
        } catch { if scope == receipt && busyID == operation && !Task.isCancelled { issue = t("Не удалось подтвердить сохранение. Проверьте конфликт имени, ключа, версию сервера или Node.js на OpenCode. Прежние настройки не заменяются.", "Could not confirm configuration. Check for name/key conflicts, server version or Node.js on OpenCode. Existing settings are not replaced.", "Не вдалося підтвердити збереження. Перевірте конфлікт імені/ключа, версію сервера або Node.js на OpenCode. Наявні налаштування не замінюються."); onObserved?(.unverified) } }
    }
}
