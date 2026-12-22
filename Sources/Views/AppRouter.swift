import Combine
import SwiftUI

@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    struct PendingChat: Identifiable, Hashable {
        let id = UUID()
        let project: Project
        let attachment: PromptAttachment
    }

    private(set) var previousTab = 0
    @Published var selectedTab = 0 {
        didSet { if oldValue != selectedTab { previousTab = oldValue } }
    }
    @Published var pendingChat: PendingChat?
    /// Kept here, not in `ChatsView`, so rebuilding the tab after an accent
    /// change does not throw the reader out of the open chat.
    @Published var chatsPath: [ProjectRoute] = []

    func openChat(project: Project, attachment: PromptAttachment) {
        pendingChat = PendingChat(project: project, attachment: attachment)
        selectedTab = 0
    }
}
