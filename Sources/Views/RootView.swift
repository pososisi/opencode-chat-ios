import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            ProjectsView()
                .tabItem {
                    Label("Чаты", systemImage: "bubble.left.and.bubble.right.fill")
                }

            SettingsView()
                .tabItem {
                    Label("Настройки", systemImage: "slider.horizontal.3")
                }
        }
        .tint(AppTheme.accent)
    }
}
