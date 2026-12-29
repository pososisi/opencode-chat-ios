import SwiftUI

/// Full-width accent actions keep the existing gradient and contrast ink.
/// The standard Button owns activation, scroll cancellation and accessibility.
struct AccentGradientPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(AccentGradientPillSurface(isPressed: configuration.isPressed))
    }
}

/// Also usable on the label of a native Link without replacing its URL action.
struct AccentGradientPillSurface: ViewModifier {
    var isPressed = false
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        let _ = paletteRevision
        let label = content
            .foregroundStyle(AppTheme.actionInk)
            .contentShape(Capsule())

        if #available(iOS 26.0, *), enabled, !reduceMotion, !reduceTransparency {
            // The existing gradient is an underlay behind the system material.
            // An opaque fill over the glass would hide its touch response.
            label
                .glassEffect(.regular.interactive(), in: Capsule())
                .background(AppTheme.actionGradient, in: Capsule())
        } else {
            // Native Button still handles presses on older iOS and when the
            // user opts out of motion/transparency. Scale is visual only.
            label
                .background(AppTheme.actionGradient, in: Capsule())
                .opacity(enabled ? (isPressed ? 0.88 : 1) : 0.45)
                .scaleEffect(x: enabled && isPressed && !reduceMotion ? 1.015 : 1,
                             y: enabled && isPressed && !reduceMotion ? 0.97 : 1)
                .animation(reduceMotion || !enabled ? nil : .spring(response: 0.25, dampingFraction: 0.78),
                           value: isPressed)
        }
    }
}

/// A neutral glass pill keeps its original material and ink on fallbacks.
/// Only its native touch response is added on iOS 26.
struct InteractiveGlassPillSurface: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), enabled, !reduceMotion, !reduceTransparency {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(GlassPillBackground())
        }
    }
}
