import SwiftUI

private struct OpenedPullRefreshRevisionKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    var openedPullRefreshRevision: UUID? {
        get { self[OpenedPullRefreshRevisionKey.self] }
        set { self[OpenedPullRefreshRevisionKey.self] = newValue }
    }
}

extension View {
    /// Keep the native refresh control; iOS 16.0–16.3 predates SwiftUI's
    /// explicit bounce override. The chat observer already has access to
    /// its backing UIScrollView and supplies the legacy short-chat bounce.
    @ViewBuilder
    func openedAlwaysVerticalBounce() -> some View {
        if #available(iOS 16.4, *) {
            self.scrollBounceBehavior(.always, axes: .vertical)
        } else {
            self
        }
    }
}
