import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var router = AppRouter.shared

    @State private var tabDirection: CGFloat = 1

    init() {
        Self.applyTabBarAppearance()
    }

    var body: some View {
        Group {
            if store.connection == nil {
                ServicePicker()
            } else {
                TabView(selection: tabSelection) {
                    ChatsView()
                        .modifier(
                            TabScreenAppearance(
                                isActive: router.selectedTab == 0,
                                direction: tabDirection
                            )
                        )
                        .id(theme.revision)
                        .tabItem {
                            Label("Чаты", systemImage: "bubble.left.and.bubble.right")
                                .symbolVariant(.fill)
                        }
                        .tag(0)

                    ModelsView()
                        .modifier(
                            TabScreenAppearance(
                                isActive: router.selectedTab == 1,
                                direction: tabDirection
                            )
                        )
                        .id(theme.revision)
                        .tabItem {
                            Label("Модели", systemImage: "cpu")
                                .symbolVariant(.fill)
                        }
                        .tag(1)

                    FilesTabView()
                        .modifier(
                            TabScreenAppearance(
                                isActive: router.selectedTab == 2,
                                direction: tabDirection
                            )
                        )
                        .id(theme.revision)
                        .tabItem {
                            Label("Файлы", systemImage: "folder")
                                .symbolVariant(.fill)
                        }
                        .tag(2)

                    TerminalTabView()
                        .modifier(
                            TabScreenAppearance(
                                isActive: router.selectedTab == 3,
                                direction: tabDirection
                            )
                        )
                        .id(theme.revision)
                        .tabItem {
                            Label("Терминал", systemImage: "terminal")
                                .symbolVariant(.fill)
                        }
                        .tag(3)

                    SettingsView()
                        .modifier(
                            TabScreenAppearance(
                                isActive: router.selectedTab == 4,
                                direction: tabDirection
                            )
                        )
                        .tabItem {
                            Label("Настройки", systemImage: "gearshape")
                                .symbolVariant(.fill)
                        }
                        .tag(4)
                }
                .tint(AppTheme.accent)
                .onAppear {
                    Self.applyTabBarAppearance()
                }
                .onChange(of: theme.accentID) { _ in
                    Self.applyTabBarAppearance()
                }
                .onChange(of: theme.secondaryHex) { _ in
                    Self.applyTabBarAppearance()
                }
                .alert("Ошибка", isPresented: errorBinding) {
                    Button("OK") {
                        store.clearError()
                    }
                } message: {
                    Text(store.errorMessage ?? "")
                }
            }
        }
        .task {
            CodemagicStore.shared.startMonitoring()
            GitHubStore.shared.startMonitoring()
        }
    }

    /// The tab bar follows the Juice direction: glass chrome, accent selected
    /// item, quiet gray for the rest. Called from `init` so the appearance is
    /// in place before the bar is built.
    private static func applyTabBarAppearance() {
        if #available(iOS 26.0, *) { return }
        let accent = UIColor(AppTheme.accent)
        let normal = UIColor.secondaryLabel

        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemChromeMaterial)
        appearance.shadowColor = UIColor(AppTheme.glassStroke)

        for layout in [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance
        ] {
            layout.selected.iconColor = accent
            layout.selected.titleTextAttributes = [.foregroundColor: accent]
            layout.normal.iconColor = normal
            layout.normal.titleTextAttributes = [.foregroundColor: normal]
        }

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    private var tabSelection: Binding<Int> {
        Binding(
            get: { router.selectedTab },
            set: { newValue in
                let previous = router.selectedTab
                guard newValue != previous else { return }
                tabDirection = newValue > previous ? 1 : -1
                router.selectedTab = newValue
            }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { newValue in
                if !newValue {
                    store.clearError()
                }
            }
        )
    }
}

/// A soft edge nudge for tab content. `TabView` switches instantly, which made
/// the bar feel like it was moving separate screens. A short horizontal offset
/// in the same direction as the tab order, combined with a quick fade, reads as
/// one lateral movement. The offset stays small on purpose: a full-width slide
/// has to composite the whole screen (including Liquid Glass) on every frame
/// and felt sluggish on device. This is a render transform only, so it cannot
/// disturb the chat's scroll offset.
private struct TabScreenAppearance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isActive: Bool
    let direction: CGFloat
    @State private var shown = true

    private let travel: CGFloat = 26

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown ? 0 : travel * direction)
            .onAppear {
                guard isActive else { return }
                replay()
            }
            .onChange(of: isActive) { active in
                if active {
                    replay()
                } else {
                    shown = false
                }
            }
    }

    private func replay() {
        guard !reduceMotion else { shown = true; return }
        // Commit the hidden state first, then animate on the next run loop.
        // Resetting inside the same transaction SwiftUI would coalesce both
        // values and the screen would appear without any movement.
        shown = false
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.2)) {
                shown = true
            }
        }
    }
}
