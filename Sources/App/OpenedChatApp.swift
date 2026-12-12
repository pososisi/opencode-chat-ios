import SwiftUI
import UserNotifications

@main
struct OpenedChatApp: App {
    @StateObject private var store = AppStore()

    init() {
        UNUserNotificationCenter.current().delegate = BuildNotifications.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
        }
    }
}
