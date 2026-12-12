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
                        .tabItem {
                            Label("Чаты", systemImage: "bubble.left.and.bubble.right")
                                .symbolVariant(.fill)
                        }
                        .tag(0)

                    ModelsView()
                        .tabItem {
                            Label("Модели", systemImage: "cpu")
                                .symbolVariant(.fill)
                        }
                        .tag(1)

                    FilesTabView()
                        .tabItem {
                            Label("Файлы", systemImage: "folder")
                                .symbolVariant(.fill)
                        }
                        .tag(2)

                    SettingsView()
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
