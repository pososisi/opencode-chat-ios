import Foundation

/// Keeps track of how many chat screens are on screen. Build notifications are
/// skipped while the user is already reading a chat: the result card appears
/// inline, and a banner would only pull them away.
final class ChatPresence {
    static let shared = ChatPresence()

    private var visibleChats = 0

    var isInChat: Bool {
        visibleChats > 0
    }

    func enterChat() {
        visibleChats += 1
    }

    func leaveChat() {
        visibleChats = max(0, visibleChats - 1)
    }
}
