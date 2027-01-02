import SwiftUI
import Combine
import UserNotifications

@main
struct OpenedChatApp: App {
    @UIApplicationDelegateAdaptor(XtoolAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var theme = ThemeStore.shared
    @AppStorage(AppLanguage.storageKey) private var appLanguage = AppLanguage.system.rawValue
    @AppStorage("opened.appearance.mode") private var appearanceMode = "system"
    @AppStorage(ScreenshotBadgeStyle.storageKey) private var screenshotBadgeStyle = ScreenshotBadgeStyle.adaptive.rawValue
    @AppStorage(ScreenshotBadgeStyle.enabledKey) private var screenshotBadgeEnabled = true

    private var preferredScheme: ColorScheme? {
        switch appearanceMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    init() {
        RootView.applyTabBarAppearance()
        UNUserNotificationCenter.current().delegate = BuildNotifications.shared
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                AppBackdrop()
                RootView()
            }
                .background {
                    ScreenshotBrand(accent: theme.accent,
                                    style: ScreenshotBadgeStyle(rawValue: screenshotBadgeStyle) ?? .adaptive,
                                    enabled: screenshotBadgeEnabled)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .background {
                    AppMemoryCounter()
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .environment(\.paletteRevision, theme.revision)
                .tint(theme.accent)
                .preferredColorScheme(preferredScheme)
                .environment(\.locale, (AppLanguage(rawValue: appLanguage) ?? .system).locale)
                .scrollIndicators(.hidden)
                .modifier(BuildLiveWorkObserver())
                .onChange(of: phase) { next in
                    if next == .active { LiveWork.reconcile() }
                }
                .onChange(of: theme.revision) { _ in LiveWork.reconcile() }
                .onChange(of: appLanguage) { _ in LiveWork.reconcile() }
                .task { LiveWork.reconcile() }
        }
    }
}


/// Subscribe to the actual provider state without adding another polling loop.
@MainActor
private struct BuildLiveWorkObserver: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onReceive(CodemagicStore.shared.$buildsBySession.combineLatest(CodemagicStore.shared.$buildInfos)) { output in
                let (records, infos) = output
                let active = records.values.flatMap { $0 }.filter { record in
                    record.completedAt == nil && (infos[record.id].map { !$0.isTerminal } ?? (Date().timeIntervalSince(record.createdAt) < 60))
                }
                LiveWork.set("codemagic.build", kind: .build, count: active.count)
            }
            .onReceive(GitHubStore.shared.$workflowRunsBySession.combineLatest(GitHubStore.shared.$runCache)) { output in
                let (records, infos) = output
                let active = records.values.flatMap { $0 }.filter { record in
                    record.completedAt == nil && (infos[record.id].map { !$0.isTerminal } ?? (Date().timeIntervalSince(record.createdAt) < 60))
                }
                LiveWork.set("github.build", kind: .build, count: active.count)
            }
    }
}
