import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared

    var body: some View {
        Group {
            if store.connection == nil {
                LinkServerView()
            } else {
                ProjectsView()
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
