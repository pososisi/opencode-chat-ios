import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @State private var selectedTab = 0

    var body: some View {
        Group {
            if store.connection == nil {
                LinkServerView()
            } else {
                TabView(selection: $selectedTab) {
                    ProjectsView()
                        .tabItem {
                            Label("Проекты", systemImage: "folder.fill")
                        }
                        .tag(0)

                    ModelsView()
                        .tabItem {
                            Label("Модели", systemImage: "cpu")
                        }
                        .tag(1)

                    SettingsView()
                        .tabItem {
                            Label("Настройки", systemImage: "slider.horizontal.3")
                        }
                        .tag(2)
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
