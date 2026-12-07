import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Group {
            if store.connection == nil {
                LinkServerView()
            } else {
                TabView {
                    ProjectsView()
                        .tabItem {
                            Label("Проекты", systemImage: "folder.fill")
                        }

                    ModelsView()
                        .tabItem {
                            Label("Модели", systemImage: "cpu")
                        }

                    SettingsView()
                        .tabItem {
                            Label("Настройки", systemImage: "slider.horizontal.3")
                        }
                }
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
