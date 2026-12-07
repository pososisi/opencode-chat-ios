import SwiftUI

struct ModelsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var showAddProvider = false

    private struct ProviderGroup: Identifiable {
        let provider: ProviderInfo
        let models: [ModelInfo]

        var id: String { provider.id }
    }

    private var enabledModels: [ModelInfo] {
        store.models.filter { $0.enabled ?? true }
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
        let providerIDs = Set(filteredModels.map { $0.providerID })

        return providerIDs.compactMap { providerID -> ProviderGroup? in
            let models = filteredModels
                .filter { $0.providerID == providerID }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            guard !models.isEmpty else { return nil }

            let provider = providerByID[providerID]
                ?? ProviderInfo(id: providerID, name: providerID, activation: nil, package: nil)
            return ProviderGroup(provider: provider, models: models)
        }
        .sorted { $0.provider.name.localizedCaseInsensitiveCompare($1.provider.name) == .orderedAscending }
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
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "cpu")
                .font(.largeTitle)
                .foregroundStyle(.secondary)

            Text("Моделей пока нет")
                .font(.headline)

            Text("Подключите провайдера по API-ключу или добавьте его на сервере OpenCode.")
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
