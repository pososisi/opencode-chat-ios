import SwiftUI

struct ModelPickerView: View {
    let session: SessionInfo

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var models: [ModelInfo] = []
    @State private var isLoading = true
    @State private var search = ""
    @State private var switchingID: String?

    private var current: ModelRef? {
        store.session(id: session.id)?.model ?? session.model
    }

    private var filtered: [ModelInfo] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let available = models.filter { $0.enabled ?? true }
        guard !query.isEmpty else { return available }

        return available.filter { model in
            model.name.localizedCaseInsensitiveContains(query)
                || model.modelID.localizedCaseInsensitiveContains(query)
                || model.providerID.localizedCaseInsensitiveContains(query)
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
                } else if filtered.isEmpty {
                    Text("Для этой папки модели не найдены.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filtered) { model in
                        Button {
                            choose(model)
                        } label: {
                            ModelChoiceRow(
                                model: model,
                                isCurrent: isCurrent(model),
                                isSwitching: switchingID == model.id
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(switchingID != nil)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $search, prompt: "Поиск модели")
            .navigationTitle("Модель чата")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        dismiss()
                    }
                }
            }
            .task {
                models = await store.modelsForSession(session)
                isLoading = false
            }
        }
    }

    private func isCurrent(_ model: ModelInfo) -> Bool {
        guard let current else { return false }
        return current.id == model.modelID && current.providerID == model.providerID
    }

    private func choose(_ model: ModelInfo) {
        guard switchingID == nil else { return }
        switchingID = model.id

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
                Text("\(model.providerID) · \(model.modelID)")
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
        .padding(.vertical, 2)
    }
}
