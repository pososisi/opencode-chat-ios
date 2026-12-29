import SwiftUI

/// Native Liquid Glass feedback for elongated action buttons. Tint, label,
/// semantic role, sizing and enabled state remain owned by each call site.
private struct NativeStretchActionButtonModifier: ViewModifier {
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), enabled, !reduceMotion, !reduceTransparency {
            if prominent {
                content.buttonStyle(.glassProminent).buttonBorderShape(.capsule)
            } else {
                content.buttonStyle(.glass).buttonBorderShape(.capsule)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        } else {
            content.buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
    }
}

extension View {
    func nativeStretchActionButton(prominent: Bool = true) -> some View {
        modifier(NativeStretchActionButtonModifier(prominent: prominent))
    }
}
