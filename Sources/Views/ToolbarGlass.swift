import SwiftUI

extension ToolbarContent {
    @ToolbarContentBuilder
    func glassHiddenIfAvailable() -> some ToolbarContent {
        if #available(iOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
