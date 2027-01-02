import SwiftUI

/// Rendering a proposal never reads a key or transfers one. A tap opens the
/// same native, owner-controlled credential form used by integration settings.
struct CLICredentialRequestCard: View {
    let tool: CLIHubTool
    let api: CodexGateway?
    let isCurrentScope: () -> Bool
    let onConfigured: (Bool) -> Void
    @EnvironmentObject private var store: AppStore
    @State private var showing = false
    @State private var configured = false
    @State private var changed: Bool?

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChatIntegrationHeader(
                title: t("Запрос API-ключа", "API key request", "Запит API-ключа"),
                symbol: "key.horizontal.fill",
                status: configured ? .complete : .confirmation)
            Text(verbatim: tool.name).font(.headline)
            Text(verbatim: configured
                 ? t("Ключ был настроен при последней проверке. Доступ к API не проверялся.", "Key configured at last check. API access has not been tested.", "Ключ було налаштовано під час останньої перевірки. Доступ до API не перевірявся.")
                 : t("Введи ключ в защищённой форме. Агент получит только статус настройки.", "Enter your key in the secure form. Only configuration status reaches the agent.", "Введи ключ у захищеній формі. Агент отримає лише стан налаштування."))
                .font(.caption).foregroundStyle(.secondary)
            Button {
                guard isCurrentScope() else { return }
                configured = false
                changed = nil
                showing = true
            } label: {
                Label(t("Настроить ключ", "Configure key", "Налаштувати ключ"), systemImage: "key")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .nativeStretchActionButton()
            .tint(AppTheme.accent)
            .disabled(!isCurrentScope())

        }
        .padding(14)
        .chatIntegrationSurface()
        .sheet(isPresented: $showing, onDismiss: {
            if let changed, isCurrentScope() { onConfigured(changed) }
            changed = nil
        }) {
            CLICredentialsSheet(tool: tool, api: api, isCurrentScope: isCurrentScope, onStatus: { state in
                guard isCurrentScope() else { configured = false; return }
                configured = (state == true)
            }, onMutation: { state in
                if isCurrentScope() { changed = state }
            })
            .environmentObject(store)
        }
    }
}
