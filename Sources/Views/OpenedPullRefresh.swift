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
