import SwiftUI
import UIKit

/// Use the user's existing accent for custom action labels that bypass the
/// system Button tint (e.g. plain icon buttons, glass chrome and media tools).
/// The application's root tint continues to style native buttons and menus.
/// Never recolor data, provider branding, role-based danger or toggle state.
enum AccentActionForeground {
    static func color(darkSurface: Bool, minimumContrast: Double = 3) -> Color {
        let traits = UITraitCollection(userInterfaceStyle: darkSurface ? .dark : .light)
        let surface = UIColor(AppTheme.chatBackground).resolvedColor(with: traits)
        // Use the exact selected accent whenever readable. If a custom colour
        // or a preset fails contrast, try its existing brighter tone, then a
        // neutral label. This changes neither the palette nor the fill/gradient.
        // Glass over real media is dynamic; the app surface is an approximation.
        guard let background = luminance(surface) else { return AppTheme.accent }
        for candidate in [AppTheme.accent, AppTheme.accentBright] {
            let resolved = UIColor(candidate).resolvedColor(with: traits)
            if let foreground = luminance(resolved),
               (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05) >= minimumContrast {
                return Color(uiColor: resolved)
            }
        }
        return darkSurface ? .white : .black
    }

    private static func luminance(_ color: UIColor) -> Double? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        func linear(_ component: CGFloat) -> Double {
            let c = Double(component)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}

private struct AccentActionForegroundModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    var semanticTint: Color?
    var onDarkSurface: Bool
    var minimumContrast: Double

    func body(content: Content) -> some View {
        let _ = paletteRevision
        return content.foregroundStyle(enabled
            ? (semanticTint ?? AccentActionForeground.color(
                darkSurface: onDarkSurface || colorScheme == .dark,
                minimumContrast: contrast == .increased ? max(minimumContrast, 4.5) : minimumContrast))
            : Color.secondary)
    }
}

extension View {
    /// Colour only: leaves the existing label geometry, glass/material,
    /// accessibility traits, callbacks, and menu identity unchanged.
    func accentActionForeground(semanticTint: Color? = nil, onDarkSurface: Bool = false, minimumContrast: Double = 3) -> some View {
        modifier(AccentActionForegroundModifier(semanticTint: semanticTint, onDarkSurface: onDarkSurface, minimumContrast: minimumContrast))
    }
}
