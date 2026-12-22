import SwiftUI

/// Uses the same immediate, native model submenu as the Codex header. Choices
/// are scoped to the current OpenCode session directory, not the global catalog.
struct OpenCodeInlineModelMenu: View {
    let models: [ModelInfo]
    let providers: [ProviderInfo]
    let current: ModelRef?
    let title: String
    let onPick: (ModelInfo) -> Void
    let refresh: () -> Void

    private struct Group: Identifiable {
        let id: String
        let title: String
        let models: [ModelInfo]
    }

    private var groups: [Group] {
        let names = Dictionary(providers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return Dictionary(grouping: models, by: \.providerID).map { id, entries in
            Group(id: id, title: names[id] ?? id, models: entries.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            })
        }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        Menu {
            if groups.isEmpty {
                Text("Моделей пока нет")
                Button(action: refresh) {
                    Label("Обновить модели", systemImage: "arrow.clockwise")
                }
            } else {
                ForEach(groups) { group in
                    Section(group.title) {
                        ForEach(group.models, id: \.uniqueKey) { model in
                            Button {
                                onPick(model)
                            } label: {
                                if current?.providerID == model.providerID && current?.id == model.id {
                                    Label(model.name, systemImage: "checkmark")
                                } else {
                                    Text(model.name)
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            Label(title, systemImage: "cpu")
        }
        .accessibilityLabel("Модель чата")
    }
}
