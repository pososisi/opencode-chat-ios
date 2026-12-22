import SwiftUI

struct ModelPickerView: View {
    let session: SessionInfo
    var onPick: ((ModelInfo) -> Void)?

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var models: [ModelInfo] = []
    @State private var isLoading = true
    @State private var search = ""
    @State private var switchingID: String?
    @State private var apiProvider: ProviderInfo?

    private struct ProviderGroup: Identifiable {
        let provider: ProviderInfo
        let models: [ModelInfo]

        var id: String { provider.id }
    }

    private var current: ModelRef? {
        store.session(id: session.id)?.model ?? session.model
    }

    private var availableModels: [ModelInfo] {
        models.filter { model in
            (model.enabled ?? true) && store.isModelEnabled(model)
        }
    }

    private var filtered: [ModelInfo] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return availableModels }

        return availableModels.filter { model in
            model.name.localizedCaseInsensitiveContains(query)
                || model.id.localizedCaseInsensitiveContains(query)
                || model.modelID.localizedCaseInsensitiveContains(query)
                || model.providerID.localizedCaseInsensitiveContains(query)
        }
    }

    private var groups: [ProviderGroup] {
        let providerByID = Dictionary(uniqueKeysWithValues: store.providers.map { ($0.id, $0) })
        let grouped = Dictionary(grouping: filtered, by: \.providerID)

        return grouped.compactMap { providerID, items in
            let provider = providerByID[providerID]
                ?? ProviderInfo(id: providerID, name: providerID)
            let sorted = items.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            return ProviderGroup(provider: provider, models: sorted)
        }
        .sorted {
            $0.provider.name.localizedCaseInsensitiveCompare($1.provider.name) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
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
                                Button {
                                    choose(model)
                                } label: {
                                    ModelChoiceRow(
                                        model: model,
                                        isCurrent: isCurrent(model),
                                        isSwitching: switchingID == model.uniqueKey
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(switchingID != nil)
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
            .searchable(text: $search, prompt: "Поиск модели")
            .navigationTitle(Text("Модель чата"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        dismiss()
                    }
                }
            }
            .task {
                await loadModels()
            }
            .refreshable {
                await loadModels()
            }
            .sheet(item: $apiProvider, onDismiss: {
                Task { @MainActor in
                    await loadModels()
                }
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
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(models.isEmpty ? "Для этой папки модели не найдены." : "Все модели скрыты."))
                .font(.subheadline.weight(.medium))
            Text(models.isEmpty
                 ? "Проверьте провайдеров в настройках OpenCode."
                 : "Включите провайдера или модель во вкладке «Модели».")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
    }

    private func loadModels() async {
        isLoading = true
        models = await store.modelsForSession(session)
        isLoading = false
    }

    private func isCurrent(_ model: ModelInfo) -> Bool {
        guard let current else { return false }
        return current.id == model.id && current.providerID == model.providerID
    }

    private func choose(_ model: ModelInfo) {
        guard switchingID == nil else { return }
        if let onPick {
            onPick(model)
            dismiss()
            return
        }
        switchingID = model.uniqueKey

        Task { @MainActor in
            let success = await store.switchModel(sessionID: session.id, to: model)
            switchingID = nil
            if success {
                dismiss()
            }
        }
    }
}

private struct ModelChoiceRow: View {
    let model: ModelInfo
    let isCurrent: Bool
    let isSwitching: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text("\(model.providerID) · \(model.id)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if isSwitching {
                ProgressView()
                    .controlSize(.small)
            } else if isCurrent {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }
}
