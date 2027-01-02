import SwiftUI

/// The page backdrop from the Juice design direction: deep ink (or warm paper
/// in light mode), two soft accent glows bleeding in from the corners and a
/// barely visible 24pt technical grid. Static, so it costs nothing to scroll.
struct AppBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var theme = ThemeStore.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        BackdropLayers(
            dark: colorScheme == .dark, reduceTransparency: reduceTransparency,
            accentID: theme.accentID, customHex: theme.customHex,
            secondaryHex: theme.secondaryHex, secondaryEnabled: theme.secondaryEnabled
        ).equatable()
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

private struct BackdropLayers: View, Equatable {
    let dark: Bool
    let reduceTransparency: Bool
    let accentID: String
    let customHex: String?
    let secondaryHex: String?
    let secondaryEnabled: Bool

    var body: some View {
        ZStack {
            AppTheme.chatBackground

            if !reduceTransparency {
            GeometryReader { proxy in
                let width = proxy.size.width
                let height = proxy.size.height

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    AppTheme.accent.opacity(dark ? 0.22 : 0.12),
                                    AppTheme.accent.opacity(0.03),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 8,
                                endRadius: 190
                            )
                        )
                        .frame(width: 380, height: 380)
                        .blur(radius: 52)
                        .position(x: width * 0.86, y: -30)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    AppTheme.accentSecondary.opacity(dark ? 0.13 : 0.08),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 6,
                                endRadius: 180
                            )
                        )
                        .frame(width: 360, height: 360)
                        .blur(radius: 64)
                        .position(x: width * 0.06, y: height * 0.42)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    AppTheme.accent.opacity(dark ? 0.12 : 0.06),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 4,
                                endRadius: 150
                            )
                        )
                        .frame(width: 300, height: 300)
                        .blur(radius: 58)
                        .position(x: width * 0.92, y: height * 0.92)
                }
            }

            Canvas { context, size in
                var path = Path()
                let step: CGFloat = 24
                var x: CGFloat = 0
                while x <= size.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    x += step
                }
                var y: CGFloat = 0
                while y <= size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    y += step
                }
                context.stroke(
                    path,
                    with: .color(Color.primary.opacity(dark ? 0.026 : 0.032)),
                    lineWidth: 0.5
                )
            }
            }
        }
    }
}

struct GlassPillBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        if reduceTransparency {
            Capsule().fill(Color(uiColor: .secondarySystemBackground))
        } else if #available(iOS 26.0, *) {
            Capsule()
                .fill(.clear)
                .glassEffect(.regular, in: Capsule())
        } else {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(AppTheme.glassTint))
                .overlay(
                    Capsule()
                        .strokeBorder(AppTheme.glassStroke, lineWidth: 0.8)
                )
        }
    }
}

/// Same Liquid Glass recipe as the top bar, but for a rounded rectangle.
/// Kept in one place so the composer and the chrome cannot drift apart.
struct GlassRoundedBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var cornerRadius: CGFloat = 22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            shape.fill(Color(uiColor: .secondarySystemBackground))
        } else if #available(iOS 26.0, *) {
            shape
                .fill(.clear)
                .glassEffect(.regular, in: shape)
        } else {
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(AppTheme.glassTint))
                .overlay(
                    shape.strokeBorder(AppTheme.glassStroke, lineWidth: 0.8)
                )
        }
    }
}

/// A glass card for tool calls and terminal output in the feed. These sit in
/// the scroll layer, so they use a cheap translucent fill instead of
/// `glassEffect` rather than re-sampling the backdrop every frame.
struct JuiceCardBackground: View {
    var cornerRadius: CGFloat = 18
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(AppTheme.cardBackground)
            .overlay(
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.035 : 0.12),
                            Color.white.opacity(0.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            )
            .overlay(
                shape.strokeBorder(AppTheme.glassStroke, lineWidth: 0.8)
            )
    }
}

/// The neutral gray circle used by toolbar and composer controls.
struct ChromeCircleBackground: View {
    var diameter: CGFloat = 38
    var floatsOverContent = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if reduceTransparency {
                Circle().fill(Color(uiColor: .secondarySystemBackground))
            } else if floatsOverContent {
                Circle().fill(.regularMaterial)
            }
            Circle().fill(AppTheme.controlFill)
        }
            .overlay(
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.10 : 0.55),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                Circle()
                    .strokeBorder(AppTheme.glassStroke, lineWidth: 0.7)
            )
            .frame(width: diameter, height: diameter)
    }
}

extension View {
    /// The chat is one continuous scroll surface. Both bars float above
    /// scrolling messages, but real safe-area insets reserve room for the
    /// first/last message and adapt to the keyboard and growing composer.
    func chatFloatingChrome<Header: View, Footer: View>(
        keyboardFocused: Bool,
        @ViewBuilder header: () -> Header,
        @ViewBuilder footer: () -> Footer
    ) -> some View {
        self
            .safeAreaInset(edge: .top, spacing: 0) { header() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                footer()
                    .padding(.bottom, keyboardFocused ? 6 : 14)
            }
            .background { AppBackdrop() }
    }

    /// Let the real transcript paint under the glass pills. In iOS 26
    /// remove BOTH automatic edge-effect slabs, not just the top one.
    @ViewBuilder
    func chatTranscriptEdges() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollClipDisabled()
                .scrollEdgeEffectHidden(true, for: .vertical)
        } else if #available(iOS 17.0, *) {
            self.scrollClipDisabled()
        } else {
            self
        }
    }
}
