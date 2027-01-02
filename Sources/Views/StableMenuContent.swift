import SwiftUI

/// Parent screens also observe presence, live process events and transfers.
/// Do not rebuild a native Menu (or its catalog List) for such updates: UIKit
/// can replace the menu's items and reset the current submenu/scroll position.
/// A value snapshot includes only visible controls and action routing scope.
/// Keep the same structural identity; a genuine change updates in place.
struct StableMenuContent<Snapshot: Equatable, Content: View>: View, Equatable {
    let snapshot: Snapshot
    @ViewBuilder let content: () -> Content

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.snapshot == rhs.snapshot
    }

    var body: some View { content() }
}

/// A structural key, never a timestamp, UUID-per-render or lossy hash.
struct MenuContentSnapshot: Equatable {
    let values: [AnyHashable]

    init(_ values: AnyHashable...) { self.values = values }
}

/// Stable total ordering even when providers/models have the same display name;
/// otherwise a dictionary/set traversal can reshuffle rows on an unchanged fetch.
func menuNameOrder(_ leftName: String, _ leftID: String, _ rightName: String, _ rightID: String) -> Bool {
    let order = leftName.localizedCaseInsensitiveCompare(rightName)
    return order == .orderedSame ? leftID < rightID : order == .orderedAscending
}

/// Native menu for simple choices. As with the chat menus, every row uses a
/// semantic id and the UIKit instance is not replaced by unrelated parent
/// observation updates. The chosen item is checked against the current scope.
@MainActor
func persistentChoiceMenu<Item: Identifiable, Label: View>(
    scope: String, currentScope: @escaping () -> String, title: String,
    options: [Item], optionTitle: (Item) -> String,
    isSelected: (Item) -> Bool, select: @escaping (Item) -> Void,
    @ViewBuilder label: () -> Label
) -> some View {
    let profile = EngineRegistry.shared.activeProfile?.id
    var tree = NativeMenuTree()
    for option in options {
        tree.item("choice." + String(describing: option.id), optionTitle(option), checked: isSelected(option)) {
            select(option)
        }
    }
    let guarded = tree.guarding {
        EngineRegistry.shared.activeProfile?.id == profile && currentScope() == scope
    }
    let content = label()
    let selectedTitle = options.first(where: isSelected).map(optionTitle)
    return PersistentNativeMenu(scope: scope, tree: guarded, accessibilityTitle: title,
                                selectedAccessibilityValue: selectedTitle, enabled: !options.isEmpty) {
        content
    }
}

/// Equivalent to a List's default menu-style Picker, but without SwiftUI
/// rebuilding the menu on every model/audio/build/diagnostics observation.
@MainActor
func persistentValuePicker<Value: Hashable>(
    scope: String, currentScope: @escaping () -> String, title: String, choices: [(Value, String)],
    selection: Binding<Value>, enabled: Bool = true,
    validChoice: @escaping (Value) -> Bool = { _ in true }
) -> some View {
    let profile = EngineRegistry.shared.activeProfile?.id
    var tree = NativeMenuTree()
    var seen = Set<Value>()
    for (value, name) in choices where seen.insert(value).inserted {
        tree.item("picker." + String(reflecting: value), name, checked: selection.wrappedValue == value) {
            guard validChoice(value) else { return }
            selection.wrappedValue = value
        }
    }
    let guarded = tree.guarding {
        EngineRegistry.shared.activeProfile?.id == profile && currentScope() == scope
    }
    let selectedTitle = choices.first(where: { $0.0 == selection.wrappedValue })?.1
    return PersistentNativeMenu(scope: scope, tree: guarded, accessibilityTitle: title,
                                selectedAccessibilityValue: selectedTitle, enabled: enabled && !choices.isEmpty) {
        LabeledContent {
            HStack(spacing: 4) {
                Text(verbatim: selectedTitle ?? "")
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }.foregroundStyle(AppTheme.accent)
        } label: {
            Text(verbatim: title)
        }
    }
}
