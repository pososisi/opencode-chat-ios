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
