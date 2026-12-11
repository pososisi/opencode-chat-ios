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

    @Published var selectedTab = 0
    @Published var pendingChat: PendingChat?

    func openChat(project: Project, attachment: PromptAttachment) {
        pendingChat = PendingChat(project: project, attachment: attachment)
        selectedTab = 0
    }
}
