import SwiftUI
import UIKit

/// Existing SwiftUI label (Liquid Glass glyph/card/etc.) retains its styling.
/// Transparent UIButton is the actual accessible menu control, anchored in
/// precisely the label frame. The menu is UIKit UIMenu, not a custom popup.
struct PersistentNativeMenu<Label: View>: View {
    let scope: String
    let tree: NativeMenuTree
    let accessibilityTitle: String
    var enabled = true
    @ViewBuilder let label: () -> Label

    var body: some View {
        label()
            .accessibilityHidden(true)
            .overlay {
                NativeButton(scope: scope, tree: tree, accessibilityTitle: accessibilityTitle, enabled: enabled)
            }
            .opacity(enabled ? 1 : 0.5)
    }

    private struct NativeButton: UIViewRepresentable {
        let scope: String
        let tree: NativeMenuTree
        let accessibilityTitle: String
        let enabled: Bool

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeUIView(context: Context) -> UIButton {
            let button = UIButton(type: .custom)
            button.showsMenuAsPrimaryAction = true
            button.backgroundColor = .clear
            button.isAccessibilityElement = true
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            button.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            return button
        }

        /// UIButton has no visible title/image of its own, so do not let its
        /// intrinsic zero-width content shrink the transparent touch target.
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
            CGSize(width: proposal.width ?? 44, height: proposal.height ?? 44)
        }

        func updateUIView(_ button: UIButton, context: Context) {
            let driver = context.coordinator.revision
            // Changes in closure values must never recreate UIMenu. No
            // .id(Date/UUID), no refresh/heartbeat value participates here.
            let changed = driver.update(scope: scope, tree: tree, enabled: enabled)
            if changed {
                let generation = driver.generation
                button.menu = UIMenu(children: tree.nodes.map { context.coordinator.element($0, generation: generation) })
            }
            if button.accessibilityLabel != accessibilityTitle { button.accessibilityLabel = accessibilityTitle }
            if button.isEnabled != enabled { button.isEnabled = enabled }
        }

        static func dismantleUIView(_ button: UIButton, coordinator: Coordinator) {
            coordinator.revision.invalidate()
            button.menu = nil
        }

        @MainActor final class Coordinator {
            let revision = NativeMenuRevision()

            func element(_ node: NativeMenuNode, generation: UInt64) -> UIMenuElement {
                switch node {
                case let .action(id, title, symbol, checked, enabled, destructive):
                    var attributes: UIMenuElement.Attributes = []
                    if !enabled { attributes.insert(.disabled) }
                    if destructive { attributes.insert(.destructive) }
                    return UIAction(title: title, image: image(symbol),
                                    attributes: attributes, state: checked ? .on : .off) { [weak self] _ in
                        self?.revision.perform(id, generation: generation)
                    }
                case let .submenu(title, symbol, enabled, children):
                    if !enabled {
                        return UIAction(title: title, image: image(symbol), attributes: .disabled) { _ in }
                    }
                    return UIMenu(title: title, image: image(symbol), children: children.map { element($0, generation: generation) })
                case let .section(title, children):
                    return UIMenu(title: title, options: .displayInline,
                                  children: children.map { element($0, generation: generation) })
                case let .text(title):
                    return UIAction(title: title, attributes: .disabled) { _ in }
                }
            }

            private func image(_ symbol: String?) -> UIImage? { symbol.flatMap { UIImage(systemName: $0) } }
        }
    }
}
