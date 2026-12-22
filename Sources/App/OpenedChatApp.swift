import SwiftUI
import UserNotifications

@main
struct OpenedChatApp: App {
    @StateObject private var store = AppStore()
    @ObservedObject private var theme = ThemeStore.shared
    @AppStorage(AppLanguage.storageKey) private var appLanguage = AppLanguage.system.rawValue
    @AppStorage("opened.appearance.mode") private var appearanceMode = "system"

    private var preferredScheme: ColorScheme? {
        switch appearanceMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    init() {
        UNUserNotificationCenter.current().delegate = BuildNotifications.shared
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                AppBackdrop()
                RootView()
            }
                .environmentObject(store)
                .tint(theme.accent)
                .preferredColorScheme(preferredScheme)
                .environment(\.locale, (AppLanguage(rawValue: appLanguage) ?? .system).locale)
        }
    }
}
