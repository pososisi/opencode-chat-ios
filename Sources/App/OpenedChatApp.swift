import SwiftUI
import Combine
import UserNotifications

@main
struct OpenedChatApp: App {
    @StateObject private var store = AppStore()
    @Environment(\.scenePhase) private var phase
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
                .scrollIndicators(.hidden)
                .onChange(of: store.connection == nil) { disconnected in
                    if disconnected { LiveWork.clear(prefix: "opencode.") }
                }
                .onChange(of: store.busySessions) { sessions in
                    LiveWork.set("opencode.chat", kind: .chat, count: sessions.count)
                }
                .onChange(of: store.progressBySession) { _ in
                    // Actual message/status events refresh the local observation.
                    if !store.busySessions.isEmpty {
                        LiveWork.set("opencode.chat", kind: .chat, count: store.busySessions.count)
                    }
                }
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
