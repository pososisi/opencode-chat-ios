import SwiftUI

struct CustomProviderView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private let existing: CustomProviderInput?

    @State private var name = ""
    @State private var baseURL = ""
    @State private var models = ""
    @State private var apiKey = ""
    @State private var runtime: CustomProviderRuntime = .chatCompletions
    @State private var isSaving = false
    @State private var errorText: String?

    init(existing: CustomProviderInput? = nil) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _baseURL = State(initialValue: existing?.baseURL ?? "")
        _models = State(initialValue: existing?.modelIDs.joined(separator: ", ") ?? "")
        _runtime = State(initialValue: existing?.runtime ?? .chatCompletions)
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            List {
                CustomKeyFormSection {
                    CustomKeyField(CatalogLanguage.text("Название", "Name", "Назва")) {
                        TextField(CatalogLanguage.text("Мой сервер", "My server", "Мій сервер"), text: $name)
                            .textInputAutocapitalization(.words)
                    }
                    CustomKeyField(CatalogLanguage.text("HTTPS-адрес API", "HTTPS API address", "HTTPS-адреса API")) {
                        TextField("https://…", text: $baseURL)
                            .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    CustomKeyField(CatalogLanguage.text("Протокол API", "API protocol", "Протокол API")) {
                        persistentChoiceMenu(scope: store.menuReceiptScope + "|provider-protocol",
                            currentScope: { store.menuReceiptScope + "|provider-protocol" }, title: L10n.text("Протокол API"),
                            options: existing?.runtime == .preserve ? [.preserve, .chatCompletions, .responses] : [.chatCompletions, .responses],
                            optionTitle: { (option: CustomProviderRuntime) in option.title },
                            isSelected: { runtime == $0 }, select: { runtime = $0 }) {
                            HStack(spacing: 4) {
                                Text(verbatim: runtime.title)
                                Image(systemName: "chevron.up.chevron.down").font(.caption2)
                            }.foregroundStyle(AppTheme.accent)
                        }
                    }
                    CustomKeyField(CatalogLanguage.text("API-ключ", "API key", "API-ключ")) {
                        SecureField(existing == nil ? L10n.text("API-ключ") : L10n.text("Новый ключ (необязательно)"), text: $apiKey)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.password)
                    }
                    CustomKeyField(CatalogLanguage.text("Модели", "Models", "Моделі")) {
                        TextField("model-1.0, model-4.5", text: $models, axis: .vertical)
                            .lineLimit(2...6).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    ProviderModelSuggestions(baseURL: baseURL, key: apiKey, mode: .openAI, models: $models)
                    CustomKeySaveButton(enabled: canSave, busy: isSaving, action: save)
                }
                if let errorText {
                    Text(errorText).font(.footnote).foregroundStyle(AppTheme.danger).listRowBackground(Color.clear)
                }
            }
            .settingsSurface()
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Text(verbatim: "Custom Key"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }.disabled(isSaving)
                }

            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isSaving)
    }

    private var canSave: Bool {
        !isSaving
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !providerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !CustomProviderInput.isBuiltin(providerID)
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || existing?.baseURL == baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
            && !modelList.isEmpty
    }

    private var modelList: [String] {
        ProviderModelDiscovery.ids(in: models)
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        errorText = nil

        let input = CustomProviderInput(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            providerID: providerID.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            modelIDs: modelList,
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            runtime: runtime
        )

        Task { @MainActor in
            let success = await store.createCustomProvider(input, editing: existing != nil)
            isSaving = false

            if success {
                dismiss()
            } else {
                errorText = store.errorMessage ?? "Не удалось создать провайдера."
                store.clearError()
            }
        }
    }

    private var providerID: String {
        existing?.providerID ?? CustomProviderIdentifier.unique(name: name,
            occupied: Set(store.providers.map(\.id)).union([OmniRoutePriority.providerID]))
    }
}
