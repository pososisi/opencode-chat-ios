import SwiftUI

struct ModelsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var showAddProvider = false
    @State private var showCustomProvider = false
    @State private var apiProvider: ProviderInfo?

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
        let grouped = Dictionary(grouping: filteredModels, by: \.providerID)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)

        return grouped.compactMap { providerID, items in
            let provider = providerByID[providerID]
                ?? ProviderInfo(id: providerID, name: providerID)
            if !query.isEmpty,
               !items.contains(where: { model in
                   model.name.localizedCaseInsensitiveContains(query)
                       || model.id.localizedCaseInsensitiveContains(query)
                       || model.providerID.localizedCaseInsensitiveContains(query)
               }),
               !provider.name.localizedCaseInsensitiveContains(query) {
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
                            ProviderAPIRow(provider: group.provider) {
                                apiProvider = group.provider
                            }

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
                        } header: {
                            providerHeader(group)
                        } footer: {
                            if !store.isProviderEnabled(group.provider.id) {
                                Text("Провайдер выключен — его модели скрыты в выборе модели в чате.")
                            }
                        }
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
            .navigationTitle("Модели")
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
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        dismiss()
                    }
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

            Toggle("", isOn: providerBinding(group.provider))
                .labelsHidden()
                .tint(AppTheme.toggleOn)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: store.models.isEmpty ? "cpu" : "line.3.horizontal.decrease.circle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)

            Text(store.models.isEmpty ? "Моделей пока нет" : "Ничего не найдено")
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

            Toggle("", isOn: Binding(
                get: { isEnabled },
                set: { onToggle($0) }
            ))
            .labelsHidden()
            .tint(AppTheme.toggleOn)
            .disabled(!isProviderEnabled)
        }
        .padding(.vertical, 2)
        .opacity(isProviderEnabled ? (isEnabled ? 1 : 0.55) : 0.4)
    }
}
