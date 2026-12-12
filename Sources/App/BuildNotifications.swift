import Foundation
import UIKit
import UserNotifications

final class BuildNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = BuildNotifications()

    private var didRequestAuthorization = false

    func requestAuthorization() {
        guard !didRequestAuthorization else { return }
        didRequestAuthorization = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func notify(title: String, body: String, identifier: String) {
        DispatchQueue.main.async {
            // While the user is reading a chat, the build result card appears
            // inline. A banner would only pull them away from the conversation.
            let active = UIApplication.shared.applicationState == .active
            guard !active || !ChatPresence.shared.isInChat else { return }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default

            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
