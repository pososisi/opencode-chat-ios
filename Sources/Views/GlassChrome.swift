import SwiftUI

struct GlassPillBackground: View {
    var body: some View {
        if #available(iOS 26.0, *) {
            Capsule()
                .fill(.clear)
                .glassEffect(.regular, in: Capsule())
        } else {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        }
    }
}

/// Same Liquid Glass recipe as the top bar, but for a rounded rectangle.
/// Kept in one place so the composer and the chrome cannot drift apart.
struct GlassRoundedBackground: View {
    var cornerRadius: CGFloat = 22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            shape
                .fill(.clear)
                .glassEffect(.regular, in: shape)
        } else {
            shape
                .fill(.ultraThinMaterial)
                .overlay(
                    shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        }
    }
}

/// The neutral gray circle used by toolbar and composer controls.
struct ChromeCircleBackground: View {
    var diameter: CGFloat = 38
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Circle()
            .fill(
                colorScheme == .dark
                    ? Color(uiColor: .systemGray4).opacity(0.82)
                    : Color(uiColor: .systemGray5)
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        Color.white.opacity(colorScheme == .dark ? 0.10 : 0.50),
                        lineWidth: 0.7
                    )
            )
            .frame(width: diameter, height: diameter)
    }
}

extension View {
    @ViewBuilder
    func scrollEdgeEffectHiddenIfAvailable() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }
}
