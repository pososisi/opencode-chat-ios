import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var router = AppRouter.shared

    var body: some View {
        Group {
            if store.connection == nil {
                LinkServerView()
            } else {
                TabView(selection: $router.selectedTab) {
                    ChatsView()
                        .modifier(TabScreenAppearance(isActive: router.selectedTab == 0))
                        .tabItem {
                            Label("Чаты", systemImage: "bubble.left.and.bubble.right")
                                .symbolVariant(.fill)
                        }
                        .tag(0)

                    ModelsView()
                        .modifier(TabScreenAppearance(isActive: router.selectedTab == 1))
                        .tabItem {
                            Label("Модели", systemImage: "cpu")
                                .symbolVariant(.fill)
                        }
                        .tag(1)

                    FilesTabView()
                        .modifier(TabScreenAppearance(isActive: router.selectedTab == 2))
                        .tabItem {
                            Label("Файлы", systemImage: "folder")
                                .symbolVariant(.fill)
                        }
                        .tag(2)

                    SettingsView()
                        .modifier(TabScreenAppearance(isActive: router.selectedTab == 3))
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
        .task {
            CodemagicStore.shared.startMonitoring()
            GitHubStore.shared.startMonitoring()
        }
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
/// the bar feel like it was moving separate screens; fading and lifting the
/// incoming screen makes the change read as one movement. The animation is a
/// render transform only, so it cannot disturb the chat's scroll offset.
private struct TabScreenAppearance: ViewModifier {
    let isActive: Bool
    @State private var shown = true

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 10)
            .scaleEffect(shown ? 1 : 0.985)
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
            withAnimation(.easeOut(duration: 0.28)) {
                shown = true
            }
        }
    }
}
