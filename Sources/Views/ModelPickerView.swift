import SwiftUI

/// Uses the same immediate, native model submenu as the Codex header. Choices
/// are scoped to the current OpenCode session directory, not the global catalog.
struct OpenCodeInlineModelMenu {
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
                menuNameOrder($0.name, $0.uniqueKey, $1.name, $1.uniqueKey)
            })
        }.sorted { menuNameOrder($0.title, $0.id, $1.title, $1.id) }
    }

    func append(to tree: inout NativeMenuTree, enabled: Bool) {
        tree.submenu(title, symbol: "cpu", enabled: enabled) { menu in
            if groups.isEmpty {
                menu.text(L10n.text("Моделей пока нет"))
                menu.item("model.refresh", L10n.text("Обновить модели"), symbol: "arrow.clockwise", action: refresh)
            } else {
                for group in groups {
                    menu.section(group.title) { section in
                        for model in group.models {
                            section.item("model." + model.uniqueKey, model.name,
                                checked: current?.providerID == model.providerID && current?.id == model.id) { onPick(model) }
                        }
                    }
                }
            }
        }
    }
}
