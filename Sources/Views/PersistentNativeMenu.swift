import SwiftUI
import UIKit

/// A native UIMenu backed by one persistent UIButton. Ordinary callers keep
/// their existing SwiftUI label. Chat header callers opt into a visible,
/// native glass button so UIKit can morph the actual source into its menu.
struct PersistentNativeMenu<Label: View>: View {
    let scope: String
    let tree: NativeMenuTree
    let accessibilityTitle: String
    var selectedAccessibilityValue: String? = nil
    var enabled = true
    var glassSymbol: String? = nil
    var onOpen: (() -> Void)? = nil
    @ViewBuilder let label: () -> Label
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var ancestorEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder var body: some View {
        // UIKit menus do not inherit SwiftUI's explicit SwiftUI glyph tint.
        // Observe the existing palette and resolve the same contrast-aware
        // action colour as the chat ellipsis itself, not a hard-coded green.
        let _ = paletteRevision
        // UIViewRepresentable does not automatically propagate SwiftUI's
        // disabled state to UIKit controls. Keep parent permission fences.
        let effectiveEnabled = enabled && ancestorEnabled
        let accent = UIColor(AccentActionForeground.color(
            darkSurface: colorScheme == .dark,
            minimumContrast: contrast == .increased ? 4.5 : 3))
        if #available(iOS 26.0, *), let glassSymbol, !reduceTransparency {
            // Not an invisible overlay: the button owns both the glass and
            // UIMenu. Native iOS 26 presentation animates that very surface
            // and observes the system Reduce Motion preference automatically.
            NativeButton(scope: scope, tree: tree, accessibilityTitle: accessibilityTitle,
                         selectedAccessibilityValue: selectedAccessibilityValue, enabled: effectiveEnabled, onOpen: onOpen, accent: accent,
                         glassSymbol: glassSymbol)
                .frame(width: 44, height: 44)
        } else {
            label()
                .accessibilityHidden(true)
                .overlay {
                    NativeButton(scope: scope, tree: tree, accessibilityTitle: accessibilityTitle,
                                 selectedAccessibilityValue: selectedAccessibilityValue, enabled: effectiveEnabled, onOpen: onOpen, accent: accent,
                                 glassSymbol: nil)
                }
                .opacity(effectiveEnabled ? 1 : 0.5)
        }
    }

    private struct NativeButton: UIViewRepresentable {
        let scope: String
        let tree: NativeMenuTree
        let accessibilityTitle: String
        let selectedAccessibilityValue: String?
        let enabled: Bool
        let onOpen: (() -> Void)?
        let accent: UIColor
        let glassSymbol: String?

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeUIView(context: Context) -> UIButton {
            let button = UIButton(type: .custom)
            button.showsMenuAsPrimaryAction = true
            button.addAction(UIAction { [weak coordinator = context.coordinator] _ in
                coordinator?.onOpen?()
            }, for: .menuActionTriggered)
            button.backgroundColor = .clear
            if #available(iOS 26.0, *), let glassSymbol {
                // Regular (frosted) glass, rather than prominent/tinted or
                // clear glass. Zero insets + fixed square keeps a true circle.
                var configuration = UIButton.Configuration.glass()
                configuration.cornerStyle = .capsule
                configuration.contentInsets = .zero
                configuration.image = UIImage(systemName: glassSymbol,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
                configuration.baseForegroundColor = accent
                button.configuration = configuration
            }
            button.isAccessibilityElement = true
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            button.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            return button
        }

        /// UIButton has no visible title/image of its own, so do not let its
        /// intrinsic zero-width content shrink the transparent touch target.
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
            if glassSymbol != nil { return CGSize(width: 44, height: 44) }
            return CGSize(width: proposal.width ?? 44, height: proposal.height ?? 44)
        }

        func updateUIView(_ button: UIButton, context: Context) {
            context.coordinator.onOpen = onOpen
            let driver = context.coordinator.revision
            // Changes in closure values must never recreate UIMenu. No
            // .id(Date/UUID), no refresh/heartbeat value participates here.
            // Only a genuine palette/appearance change updates menu images.
            // Repeated view updates keep the same UIMenu object and selection.
            let accentChanged = context.coordinator.updateAccent(accent)
            if accentChanged {
                if #available(iOS 26.0, *), glassSymbol != nil,
                   var configuration = button.configuration {
                    // Preserve neutral glass; only the glyph receives the
                    // palette. UIAction images carry their own accent below.
                    configuration.baseForegroundColor = accent
                    button.configuration = configuration
                } else {
                    button.tintColor = accent
                }
            }
            let changed = driver.update(scope: scope, tree: tree, enabled: enabled) || accentChanged
            if changed {
                let generation = driver.generation
                button.menu = UIMenu(children: tree.nodes.map { context.coordinator.element($0, generation: generation) })
            }
            if button.accessibilityLabel != accessibilityTitle { button.accessibilityLabel = accessibilityTitle }
            if button.accessibilityValue != selectedAccessibilityValue { button.accessibilityValue = selectedAccessibilityValue }
            if button.isEnabled != enabled { button.isEnabled = enabled }
        }

        static func dismantleUIView(_ button: UIButton, coordinator: Coordinator) {
            coordinator.revision.invalidate()
            coordinator.onOpen = nil
            button.menu = nil
        }

        @MainActor final class Coordinator {
            let revision = NativeMenuRevision()
            var onOpen: (() -> Void)?
            private var accent: UIColor?

            @discardableResult
            func updateAccent(_ color: UIColor) -> Bool {
                guard accent?.isEqual(color) != true else { return false }
                accent = color
                return true
            }

            func element(_ node: NativeMenuNode, generation: UInt64) -> UIMenuElement {
                switch node {
                case let .action(id, title, symbol, checked, enabled, destructive):
                    var attributes: UIMenuElement.Attributes = []
                    if !enabled { attributes.insert(.disabled) }
                    if destructive { attributes.insert(.destructive) }
                    return UIAction(title: title, image: image(symbol, accentEnabled: enabled && !destructive),
                                    attributes: attributes, state: checked ? .on : .off) { [weak self] _ in
                        self?.revision.perform(id, generation: generation)
                    }
                case let .submenu(title, symbol, enabled, children):
                    if !enabled {
                        return UIAction(title: title, image: image(symbol, accentEnabled: false), attributes: .disabled) { _ in }
                    }
                    return UIMenu(title: title, image: image(symbol, accentEnabled: enabled), children: children.map { element($0, generation: generation) })
                case let .section(title, children):
                    return UIMenu(title: title, options: .displayInline,
                                  children: children.map { element($0, generation: generation) })
                case let .text(title):
                    return UIAction(title: title, attributes: .disabled) { _ in }
                }
            }

            private func image(_ symbol: String?, accentEnabled: Bool) -> UIImage? {
                guard let symbol, let image = UIImage(systemName: symbol) else { return nil }
                // The native renderer owns destructive red and disabled gray.
                // Ordinary icons carry the chosen colour explicitly; using an
                // original-rendering image avoids the system's default white
                // template tint without replacing menus with custom views.
                guard accentEnabled, let accent else { return image.withRenderingMode(.alwaysTemplate) }
                return image.withTintColor(accent, renderingMode: .alwaysOriginal)
            }
        }
    }
}
