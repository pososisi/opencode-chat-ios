import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var router = AppRouter.shared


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
                        .modifier(TabContentFade(index: 0, selection: router.selectedTab))
                        .tabItem {
                            Label("Чаты", systemImage: "bubble.left.and.bubble.right")
                                .symbolVariant(.fill)
                        }
                        .tag(0)

                    FilesTabView()
                        .modifier(TabContentFade(index: 2, selection: router.selectedTab))
                        .tabItem {
                            Label("Файлы", systemImage: "folder")
                                .symbolVariant(.fill)
                        }
                        .tag(2)

                    TerminalTabView()
                        .modifier(TabContentFade(index: 3, selection: router.selectedTab))
                        .tabItem {
                            Label("Терминал", systemImage: "terminal")
                                .symbolVariant(.fill)
                        }
                        .tag(3)

                    SettingsView()
                        .modifier(TabContentFade(index: 4, selection: router.selectedTab))
                        .tabItem {
                            Label("Настройки", systemImage: "gearshape")
                                .symbolVariant(.fill)
                        }
                        .tag(4)
                }
                .tint(AppTheme.accent)
                .foregroundStyle(AppTheme.primaryInk)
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
                    Text(verbatim: L10n.diagnostic(store.errorMessage ?? ""))
                }
            }
        }
        .background { AppBackdrop().ignoresSafeArea() }
        .task {
            CodemagicStore.shared.startMonitoring()
            GitHubStore.shared.startMonitoring()
        }
    }

    /// The tab bar follows the Juice direction: glass chrome, accent selected
    /// item, quiet gray for the rest. Called from `init` so the appearance is
    /// in place before the bar is built.
    static func applyTabBarAppearance() {
        // Preserve native Liquid Glass iOS 26 rendering; set only its inactive tint.
        UITabBar.appearance().unselectedItemTintColor = UIColor(AppTheme.inactiveTab)
        if #available(iOS 26.0, *) { return }
        let accent = UIColor(AppTheme.accent)
        let normal = UIColor(AppTheme.inactiveTab)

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

/// Leave the native tab bar and navigation geometry entirely in place.
/// Only opacity changes, without a delayed offset or clipping safe areas.
struct TabContentFade: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    let selection: Int

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || selection == index ? 1 : 0.9)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: selection)
            .background { AppBackdrop().ignoresSafeArea() }
    }
}
