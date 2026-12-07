import SwiftUI

struct AddProviderView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var integrations: [IntegrationInfo] = []
    @State private var selectedID: String?
    @State private var key = ""
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var errorText: String?
    @State private var hasLoaded = false

    private var selected: IntegrationInfo? {
        integrations.first { $0.id == selectedID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Провайдер") {
                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Загружаем провайдеров…")
                                .foregroundStyle(.secondary)
                        }
                    } else if integrations.isEmpty {
                        Text("Нет провайдеров, которые можно подключить по API-ключу.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Провайдер", selection: $selectedID) {
                            Text("Выберите").tag(nil as String?)
                            ForEach(integrations) { integration in
                                Text(integration.name).tag(Optional(integration.id))
                            }
                        }
                    }
                }

                if selected != nil {
                    Section("API-ключ") {
                        SecureField(selected?.keyLabel ?? "API key", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        save()
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text("Подключить")
                        }
                    }
                    .disabled(!canSave)
                } footer: {
                    Text("Ключ сохраняется на сервере OpenCode и используется для запросов к модели.")
                }
            }
            .navigationTitle("Новый провайдер")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        dismiss()
                    }
                }
            }
            .task {
                await load()
            }
        }
    }

    private var canSave: Bool {
        selectedID != nil && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving
    }

    @MainActor
    private func load() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        isLoading = true

        let items = await store.loadIntegrations()
        integrations = items
        isLoading = false

        if let message = store.errorMessage {
            errorText = message
            store.clearError()
        }

        if selectedID == nil {
            selectedID = items.first?.id
        }
    }

    private func save() {
        guard let selectedID, canSave else { return }

        isSaving = true
        errorText = nil
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)

        Task { @MainActor in
            let success = await store.addProvider(integrationID: selectedID, key: value)
            isSaving = false

            if success {
                dismiss()
            } else {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }
}
