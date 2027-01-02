import Foundation

/// A receipt belongs to one explicitly selected project, authentication
/// generation and menu context. It never transfers to a different menu.
struct ChatProjectBookScope: Hashable {
    let auth: String
    let project: String
    let chat: String
}

struct ChatProjectBookObservation: Equatable {
    let scope: ChatProjectBookScope
    let receipt: ProjectBookReceipt

    func canConnect(in current: ChatProjectBookScope?) -> Bool {
        current == scope && receipt == .current(.absent)
    }
}
