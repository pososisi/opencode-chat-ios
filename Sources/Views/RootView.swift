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
                        .id(theme.revision)
                        .tabItem {
                            Label("Чаты", systemImage: "bubble.left.and.bubble.right")
                                .symbolVariant(.fill)
                        }
                        .tag(0)

                    ModelsView()
                        .id(theme.revision)
                        .tabItem {
                            Label("Модели", systemImage: "cpu")
                                .symbolVariant(.fill)
                        }
                        .tag(1)

                    FilesTabView()
                        .id(theme.revision)
                        .tabItem {
                            Label("Файлы", systemImage: "folder")
                                .symbolVariant(.fill)
                        }
                        .tag(2)

                    TerminalTabView()
                        .id(theme.revision)
                        .tabItem {
                            Label("Терминал", systemImage: "terminal")
                                .symbolVariant(.fill)
                        }
                        .tag(3)

                    SettingsView()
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
        .background(AppBackdrop())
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

// Native TabView switches content without hiding a frame or resetting opacity.
