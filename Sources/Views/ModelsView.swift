import SwiftUI

struct ModelsView: View {
    var showsCloseButton = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var showAddProvider = false
    @State private var showCustomProvider = false
    @State private var apiProvider: ProviderInfo?
    @State private var editingProvider: CustomProviderInput?
    @State private var showProviderEditor = false
    @State private var deleteProvider: ProviderInfo?
    @State private var editingBusy = false
    @State private var providerError: String?

    private struct ProviderGroup: Identifiable {
        let provider: ProviderInfo
        let models: [ModelInfo]

        var id: String { provider.id }
    }

    private var filteredModels: [ModelInfo] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.models }

        return store.models.filter { model in
            model.name.localizedCaseInsensitiveContains(query)
                || model.id.localizedCaseInsensitiveContains(query)
                || model.providerID.localizedCaseInsensitiveContains(query)
        }
    }

    private var groups: [ProviderGroup] {
        let providerByID = Dictionary(uniqueKeysWithValues: store.providers.map { ($0.id, $0) })
        var grouped = Dictionary(grouping: filteredModels, by: \.providerID)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        for provider in store.providers where query.isEmpty || provider.name.localizedCaseInsensitiveContains(query) || provider.id.localizedCaseInsensitiveContains(query) {
            if grouped[provider.id] == nil {
                grouped[provider.id] = store.models.filter { $0.providerID == provider.id }
            }
        }

        return grouped.compactMap { providerID, items in
            let provider = providerByID[providerID]
                ?? ProviderInfo(id: providerID, name: providerID)
            if !query.isEmpty,
               !items.contains(where: { model in
                   model.name.localizedCaseInsensitiveContains(query)
                       || model.id.localizedCaseInsensitiveContains(query)
                       || model.providerID.localizedCaseInsensitiveContains(query)
               }),
               !provider.name.localizedCaseInsensitiveContains(query),
               !provider.id.localizedCaseInsensitiveContains(query) {
                return nil
            }
            let sorted = items.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            return ProviderGroup(provider: provider, models: sorted)
        }
        .sorted { $0.provider.name.localizedCaseInsensitiveCompare($1.provider.name) == .orderedAscending }
    }

    private var hiddenModelCount: Int {
        store.models.filter { !store.isModelEnabled($0) }.count
    }

    var body: some View {
        NavigationStack {
            List {
                if let providerError {
                    Text(providerError).foregroundStyle(AppTheme.danger).font(.footnote)
                }
                if store.isLoading && store.providers.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Загружаем модели…")
                            .foregroundStyle(.secondary)
                    }
                } else if groups.isEmpty {
                    emptyState
                } else {
                    ForEach(groups) { group in
                        Section {
                            providerHeader(group)

                            ProviderAPIRow(provider: group.provider) {
                                apiProvider = group.provider
                            }

                            providerDefaults(group)
                            ForEach(group.models, id: \.uniqueKey) { model in
                                ModelToggleRow(
                                    model: model,
                                    isProviderEnabled: store.isProviderEnabled(group.provider.id),
                                    isEnabled: store.isModelEnabled(model),
                                    onToggle: { enabled in
                                        store.setModelEnabled(model, enabled: enabled)
                                    }
                                )
                            }
                        } footer: {
                            if !store.isProviderEnabled(group.provider.id) {
                                Text("Провайдер выключен — его модели скрыты в выборе модели в чате.")
                            }
                        }.listRowBackground(AppTheme.cardBackground)
                    }

                    if hiddenModelCount > 0 {
                        Section {
                            Text("Выключено моделей: \(hiddenModelCount). Выключенные модели остаются здесь серыми, но не появляются в выборе модели в чате.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AppBackdrop())
            .navigationTitle(Text("Модели"))
            .searchable(text: $search, prompt: "Поиск модели или провайдера")
            .refreshable {
                await store.refreshAll()
            }
            .task {
                if store.models.isEmpty {
                    await store.refreshAll()
                }
            }
            .toolbar {
                if showsCloseButton {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showAddProvider = true
                        } label: {
                            Label("Провайдер из каталога", systemImage: "list.bullet")
                        }

                        Button {
                            showCustomProvider = true
                        } label: {
                            Label("Custom key", systemImage: "key.horizontal")
                        }
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                }
            }
            .sheet(isPresented: $showAddProvider) {
                AddProviderView()
            }
            .sheet(isPresented: $showProviderEditor, onDismiss: { editingProvider = nil }) {
                if let editingProvider { CustomProviderView(existing: editingProvider) }
            }
            .confirmationDialog("Удалить провайдера?", isPresented: Binding(
                get: { deleteProvider != nil }, set: { if !$0 { deleteProvider = nil } }
            ), titleVisibility: .visible, presenting: deleteProvider) { provider in
                Button("Удалить", role: .destructive) {
                    deleteProvider = nil
                    editingBusy = true
                    Task {
                        let success = await store.removeProvider(provider)
                        if !success { providerError = store.errorMessage; store.clearError() }
                        editingBusy = false
                    }
                }
            } message: { _ in
                Text("Ключи будут удалены. Провайдер из встроенного каталога будет отключён, но его можно подключить заново.")
            }
            .sheet(isPresented: $showCustomProvider) {
                CustomProviderView()
            }
            .sheet(item: $apiProvider, onDismiss: {
                Task { await store.refreshCatalog() }
            }) { provider in
                NavigationStack {
                    ProviderAPIsView(provider: provider, showsCloseButton: true)
                        .environmentObject(store)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    private func providerHeader(_ group: ProviderGroup) -> some View {
        let enabledCount = group.models.filter { store.isModelEnabled($0) }.count
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(group.provider.name)
                Text("\(enabledCount) из \(group.models.count)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Menu {
                Button {
                    editingBusy = true
                    providerError = nil
                    Task {
                        defer { editingBusy = false }
                        do {
                            if let custom = try await store.customProviderInput(group.provider.id) {
                                editingProvider = custom
                                showProviderEditor = true
                            } else { apiProvider = group.provider }
                        } catch {
                            providerError = L10n.text("Не удалось загрузить настройки провайдера.")
                        }
                    }
                } label: {
                    Label("Редактировать провайдера", systemImage: "pencil")
                }
                Button { apiProvider = group.provider } label: {
                    Label("API-ключи", systemImage: "key.horizontal")
                }
                Button(role: .destructive) { deleteProvider = group.provider } label: {
                    Label("Удалить провайдера", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3)
                    .foregroundStyle(AppTheme.accent)
            }
            .buttonStyle(.borderless)
            .disabled(editingBusy)
            .accessibilityLabel("Редактировать провайдера")

            Toggle("", isOn: providerBinding(group.provider))
                .labelsHidden()
                .tint(AppTheme.toggleOn)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func providerDefaults(_ group: ProviderGroup) -> some View {
        let choices = store.models.filter { $0.providerID == group.provider.id && ($0.enabled ?? true) && store.isModelEnabled($0) }
        let saved = store.providerDefault(group.provider.id)
        let selected = choices.first { $0.id == saved?.id }
        if !choices.isEmpty {
            DisclosureGroup("По умолчанию · новые чаты") {
                Picker("Модель", selection: Binding(get: { selected?.id ?? "" }, set: { id in
                    let ref = choices.first { $0.id == id }.map { ModelRef(id: $0.id, providerID: $0.providerID) }
                    store.setProviderDefault(ref, providerID: group.provider.id)
                })) {
                    Text("Авто").tag("")
                    ForEach(choices, id: \.uniqueKey) { Text($0.name).tag($0.id) }
                }
                if let selected, let variants = selected.variants, !variants.isEmpty {
                    Picker("Режим", selection: Binding(get: { saved?.variant ?? "" }, set: { value in
                        store.setProviderDefault(ModelRef(id: selected.id, providerID: selected.providerID,
                                                          variant: value.isEmpty ? nil : value), providerID: group.provider.id)
                    })) {
                        Text("Авто").tag("")
                        ForEach(variants) { variant in Text(variant.title).tag(variant.id) }
                    }
                }
                Text("Параметры применяются к новым чатам; отдельный чат настраивается в меню.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: store.models.isEmpty ? "cpu" : "line.3.horizontal.decrease.circle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)

            Text(LocalizedStringKey(store.models.isEmpty ? "Моделей пока нет" : "Ничего не найдено"))
                .font(.headline)

            Text(store.models.isEmpty
                 ? "Подключите провайдера по API-ключу, создайте custom key или добавьте провайдера на сервере OpenCode."
                 : "Попробуйте другое название модели или провайдера.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if store.models.isEmpty {
                Button("Добавить провайдера") {
                    showAddProvider = true
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .padding(.top, 4)

                Button("Custom key") {
                    showCustomProvider = true
                }
                .buttonStyle(.bordered)
                .padding(.top, 0)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .listRowBackground(Color.clear)
    }

    private func providerBinding(_ provider: ProviderInfo) -> Binding<Bool> {
        Binding(
            get: { store.isProviderEnabled(provider.id) },
            set: { store.setProviderEnabled(provider.id, enabled: $0) }
        )
    }
}

private struct ModelToggleRow: View {
    let model: ModelInfo
    let isProviderEnabled: Bool
    let isEnabled: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
                Text(model.id)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                onToggle(!isEnabled)
            } label: {
                Image(systemName: isEnabled ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isEnabled ? AppTheme.accent : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(!isProviderEnabled)
            .accessibilityLabel(isEnabled ? "Скрыть модель" : "Показать модель")
        }
        .padding(.vertical, 2)
        .opacity(isProviderEnabled ? (isEnabled ? 1 : 0.55) : 0.4)
    }
}
