import SwiftUI

struct ModelsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var showAddProvider = false
    @State private var apiProvider: ProviderInfo?

    private struct ProviderGroup: Identifiable {
        let provider: ProviderInfo
        let models: [ModelInfo]

        var id: String { provider.id }
    }

    private var enabledModels: [ModelInfo] {
        store.models.filter { model in
            (model.enabled ?? true) && store.isModelEnabled(model)
        }
    }

    private var filteredModels: [ModelInfo] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return enabledModels }

        return enabledModels.filter { model in
            model.name.localizedCaseInsensitiveContains(query)
                || model.id.localizedCaseInsensitiveContains(query)
                || model.providerID.localizedCaseInsensitiveContains(query)
        }
    }

    private var groups: [ProviderGroup] {
        let providerByID = Dictionary(uniqueKeysWithValues: store.providers.map { ($0.id, $0) })
        let grouped = Dictionary(grouping: filteredModels, by: \.providerID)

        return grouped.compactMap { providerID, items in
            let provider = providerByID[providerID]
                ?? ProviderInfo(id: providerID, name: providerID)
            let sorted = items.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            return ProviderGroup(provider: provider, models: sorted)
        }
        .sorted { $0.provider.name.localizedCaseInsensitiveCompare($1.provider.name) == .orderedAscending }
    }

    private var hasHiddenModels: Bool {
        store.models.contains { !store.isModelEnabled($0) }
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

                            ForEach(group.models) { model in
                                ModelRow(model: model)
                            }
                        } header: {
                            HStack {
                                Text(group.provider.name)
                                Spacer()
                                Text("\(group.models.count)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Модели")
            .searchable(text: $search, prompt: "Поиск модели")
            .refreshable {
                await store.refreshAll()
            }
            .task {
                if store.models.isEmpty {
                    await store.refreshAll()
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showAddProvider = true
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                }
            }
            .sheet(isPresented: $showAddProvider) {
                AddProviderView()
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

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: hasHiddenModels && !store.models.isEmpty ? "eye.slash" : "cpu")
                .font(.largeTitle)
                .foregroundStyle(.secondary)

            Text(hasHiddenModels && !store.models.isEmpty ? "Все модели скрыты" : "Моделей пока нет")
                .font(.headline)

            Text(hasHiddenModels && !store.models.isEmpty
                 ? "Верните провайдера или модель в Настройках → Провайдеры и агенты."
                 : "Подключите провайдера по API-ключу или добавьте его на сервере OpenCode.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Добавить провайдера") {
                showAddProvider = true
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .listRowBackground(Color.clear)
    }
}

private struct ModelRow: View {
    let model: ModelInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(model.name)
                .font(.body.weight(.medium))
            Text(model.id)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
