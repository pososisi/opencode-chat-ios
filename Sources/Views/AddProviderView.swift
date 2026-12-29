import SwiftUI

struct AddProviderView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var integrations: [IntegrationInfo] = []
    @State private var selectedID: String?
    @State private var search = ""
    @State private var label = ""
    @State private var key = ""
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var errorText: String?
    @State private var hasLoaded = false

    private var selected: IntegrationInfo? {
        integrations.first { $0.id == selectedID }
    }

    private var filteredIntegrations: [IntegrationInfo] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return integrations }
        return integrations.filter { integration in
            integration.name.localizedCaseInsensitiveContains(query)
                || integration.id.localizedCaseInsensitiveContains(query)
                || integration.keyLabel.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            List {
                if selected == nil {
                    Section {
                        searchField
                    } footer: {
                        if !isLoading && !integrations.isEmpty {
                            Text("Найдено \(filteredIntegrations.count) из \(integrations.count)")
                        }
                    }

                    Section {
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
                        } else if filteredIntegrations.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Ничего не найдено")
                                    .font(.subheadline.weight(.medium))
                                Text("Попробуйте другое название или ID провайдера.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        } else {
                            ForEach(filteredIntegrations) { integration in
                                Button {
                                    select(integration)
                                } label: {
                                    HStack(spacing: 12) {
                                        providerIcon(integration)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(integration.name)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text("\(integration.id) · \(integration.keyLabel)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        Text("Провайдеры")
                    } footer: {
                        Text("Можно добавить несколько API к одному провайдеру и переключаться между ними в чате.")
                    }
                } else if let selected {
                    Section("Провайдер") {
                        HStack(spacing: 12) {
                            providerIcon(selected)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(selected.name)
                                    .font(.body.weight(.semibold))
                                Text(selected.id)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Изменить") {
                                selectedID = nil
                                label = ""
                                key = ""
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }

                    Section("Название API") {
                        TextField("Например, Рабочий ключ", text: $label)
                            .textInputAutocapitalization(.sentences)
                    }

                    Section("API-ключ") {
                        SecureField(selected.keyLabel, text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.password)
                    }

                    Section {
                        Button {
                            save()
                        } label: {
                            HStack {
                                if isSaving {
                                    ProgressView()
                                }
                                Text(LocalizedStringKey(isSaving ? "Подключаем…" : "Подключить API"))
                                    .font(.body.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .disabled(!canSave)
                    } footer: {
                        Text("Название поможет отличить ключи в списке моделей и настройках.")
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Text("Новый провайдер"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) }
                }
            }
            .task {
                await load()
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField("Поиск провайдера", text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .accentActionForeground()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить поиск")
            }
        }
        .padding(.vertical, 2)
    }

    private func providerIcon(_ integration: IntegrationInfo) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(AppTheme.accent.opacity(0.12))
            Image(systemName: "server.rack")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
        }
        .frame(width: 30, height: 30)
    }

    private var canSave: Bool {
        selectedID != nil
            && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isSaving
    }

    private func select(_ integration: IntegrationInfo) {
        selectedID = integration.id
        label = integration.name
        key = ""
        errorText = nil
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
    }

    private func save() {
        guard let selected, canSave else { return }

        isSaving = true
        errorText = nil
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let labelValue = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalLabel = labelValue.isEmpty ? selected.name : labelValue

        Task { @MainActor in
            let success = await store.addProvider(
                integrationID: selected.id,
                key: value,
                label: finalLabel
            )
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
