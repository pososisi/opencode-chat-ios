import SwiftUI

/// Shared compact, labeled form for custom provider and fixed API-key editors.
/// Engine-specific fields, validation, discovery and save closures remain in
/// the callers; this view does not handle or persist any credentials.
struct CustomKeyField<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                .accessibilityHidden(true)
            content()
                .accessibilityLabel(Text(verbatim: title))
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(AppTheme.controlFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(AppTheme.glassStroke, lineWidth: 0.6).allowsHitTesting(false)
                }
        }
    }
}

struct CustomKeyFormSection<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 17) {
                content()
            }
            .padding(.vertical, 10)
            .listRowSeparator(.hidden)
        }.listRowBackground(AppTheme.cardBackground)
    }
}

struct CustomKeySaveButton: View {
    let enabled: Bool
    let busy: Bool
    let action: () -> Void

    var body: some View {
        WelcomeAction(title: busy
            ? CatalogLanguage.text("Сохраняем…", "Saving…", "Зберігаємо…")
            : CatalogLanguage.text("Сохранить", "Save", "Зберегти"),
            action: action).disabled(!enabled || busy)
    }
}

/// Claude's official Anthropic API has a fixed endpoint and models; only the
/// secret is editable. No generic provider fields are fabricated.
struct ClaudeCustomKeyView: View {
    @ObservedObject var api: CodexGateway
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var scope = ""

    private var valid: Bool {
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return api.engineID == "claude" && api.nativeAuthScope == scope
            && !api.busy && secret.hasPrefix("sk-ant-api") && secret.count <= 522
    }

    var body: some View {
        NavigationStack {
            List {
                CustomKeyFormSection {
                    CustomKeyField(CatalogLanguage.text("API-ключ", "API key", "API-ключ")) {
                        SecureField("sk-ant-api…", text: $key)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.password)
                    }
                    CustomKeySaveButton(enabled: valid, busy: api.busy) {
                        guard valid else { return }
                        let secret = key
                        api.error = nil
                        api.run {
                            try await api.loginClaudeAPIKey(secret)
                            key = ""
                            dismiss()
                        }
                        key = ""
                    }
                }
                if let error = api.error {
                    Text(verbatim: L10n.diagnostic(error)).font(.footnote).foregroundStyle(AppTheme.danger)
                        .listRowBackground(Color.clear)
                }
            }
            .settingsSurface()
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Text(verbatim: "Custom Key"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }
                        .disabled(api.busy)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(api.busy)
        .onAppear { scope = api.nativeAuthScope; api.error = nil }
        .onChange(of: api.nativeAuthScope) { if $0 != scope { key = ""; dismiss() } }
    }
}
