import SwiftUI

struct ChatIntegrationSurface: View {
    @ObservedObject private var theme = ThemeStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var cornerRadius: CGFloat = 22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let strength = colorScheme == .dark ? 0.19 : 0.14
        ZStack {
            shape.fill(reduceTransparency ? Color(uiColor: .secondarySystemBackground) : AppTheme.cardBackground)
            if !reduceTransparency {
                shape.fill(RadialGradient(colors: [AppTheme.accentSecondary.opacity(strength), .clear],
                                          center: .topLeading, startRadius: 1, endRadius: 165))
                shape.fill(RadialGradient(colors: [AppTheme.accent.opacity(strength), .clear],
                                          center: .bottomTrailing, startRadius: 1, endRadius: 160))
                shape.fill(LinearGradient(colors: [Color.white.opacity(colorScheme == .dark ? 0.065 : 0.14), .clear],
                                          startPoint: .top, endPoint: .bottom))
            }
            shape.strokeBorder(LinearGradient(colors: [AppTheme.accentSecondary.opacity(0.33), AppTheme.glassStroke,
                                                        AppTheme.accent.opacity(0.34)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

extension View {
    func chatIntegrationSurface(cornerRadius: CGFloat = 22) -> some View {
        background(ChatIntegrationSurface(cornerRadius: cornerRadius))
    }
}
