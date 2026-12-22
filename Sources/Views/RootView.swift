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
                        .modifier(TabContentNudge(index: 0, selection: router.selectedTab, previous: router.previousTab))
                        .id(theme.revision)
                        .tabItem {
                            Label("Чаты", systemImage: "bubble.left.and.bubble.right")
                                .symbolVariant(.fill)
                        }
                        .tag(0)

                    FilesTabView()
                        .modifier(TabContentNudge(index: 2, selection: router.selectedTab, previous: router.previousTab))
                        .id(theme.revision)
                        .tabItem {
                            Label("Файлы", systemImage: "folder")
                                .symbolVariant(.fill)
                        }
                        .tag(2)

                    TerminalTabView()
                        .modifier(TabContentNudge(index: 3, selection: router.selectedTab, previous: router.previousTab))
                        .id(theme.revision)
                        .tabItem {
                            Label("Терминал", systemImage: "terminal")
                                .symbolVariant(.fill)
                        }
                        .tag(3)

                    SettingsView()
                        .modifier(TabContentNudge(index: 4, selection: router.selectedTab, previous: router.previousTab))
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

/// Motion affects content only. A permanent backdrop masks the exposed edge;
/// there is never an opacity reset or asynchronously scheduled hidden frame.
struct TabContentNudge: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    let selection: Int

    let previous: Int
    @State private var displacement: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: displacement)
            .background(AppBackdrop())
            .clipped()
            .task(id: selection) {
                guard selection == index else {
                    displacement = 0
                    return
                }
                guard !reduceMotion, previous != selection else {
                    displacement = 0
                    return
                }
                // Start the incoming page on the appropriate side, without
                // ever moving the permanent backdrop or hiding the page.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    displacement = selection > previous ? 56 : -56
                }
                do { try await Task.sleep(nanoseconds: 16_000_000) } catch { return }
                withAnimation(.easeOut(duration: 0.29)) { displacement = 0 }
            }
    }
}
