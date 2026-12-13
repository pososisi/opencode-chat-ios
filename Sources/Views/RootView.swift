import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var router = AppRouter.shared

    @State private var tabDirection: CGFloat = 1

    var body: some View {
        Group {
            if store.connection == nil {
                LinkServerView()
            } else {
                GeometryReader { proxy in
                    TabView(selection: tabSelection) {
                        ChatsView()
                            .modifier(
                                TabScreenAppearance(
                                    isActive: router.selectedTab == 0,
                                    direction: tabDirection,
                                    travel: proxy.size.width
                                )
                            )
                            .tabItem {
                                Label("Чаты", systemImage: "bubble.left.and.bubble.right")
                                    .symbolVariant(.fill)
                            }
                            .tag(0)

                        ModelsView()
                            .modifier(
                                TabScreenAppearance(
                                    isActive: router.selectedTab == 1,
                                    direction: tabDirection,
                                    travel: proxy.size.width
                                )
                            )
                            .tabItem {
                                Label("Модели", systemImage: "cpu")
                                    .symbolVariant(.fill)
                            }
                            .tag(1)

                        FilesTabView()
                            .modifier(
                                TabScreenAppearance(
                                    isActive: router.selectedTab == 2,
                                    direction: tabDirection,
                                    travel: proxy.size.width
                                )
                            )
                            .tabItem {
                                Label("Файлы", systemImage: "folder")
                                    .symbolVariant(.fill)
                            }
                            .tag(2)

                        SettingsView()
                            .modifier(
                                TabScreenAppearance(
                                    isActive: router.selectedTab == 3,
                                    direction: tabDirection,
                                    travel: proxy.size.width
                                )
                            )
                            .tabItem {
                                Label("Настройки", systemImage: "gearshape")
                                    .symbolVariant(.fill)
                            }
                            .tag(3)
                    }
                    .id(theme.accentID)
                    .tint(AppTheme.accent)
                    .alert("Ошибка", isPresented: errorBinding) {
                        Button("OK") {
                            store.clearError()
                        }
                    } message: {
                        Text(store.errorMessage ?? "")
                    }
                }
            }
        }
        .task {
            CodemagicStore.shared.startMonitoring()
            GitHubStore.shared.startMonitoring()
        }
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

/// A soft entrance for tab content. `TabView` switches instantly, which made
/// the bar feel like it was moving separate screens. Sliding the incoming
/// screen in from the same edge as a pushed chat — instead of lifting it from
/// the bottom — makes the change read as one horizontal movement. The
/// animation is a render transform only, so it cannot disturb the chat's
/// scroll offset.
private struct TabScreenAppearance: ViewModifier {
    let isActive: Bool
    let direction: CGFloat
    let travel: CGFloat
    @State private var shown = true

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown ? 0 : max(travel, 1) * direction)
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
        // Commit the hidden state first, then animate on the next run loop.
        // Resetting inside the same transaction SwiftUI would coalesce both
        // values and the screen would appear without any movement.
        shown = false
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.3)) {
                shown = true
            }
        }
    }
}
