import Foundation

/// Geometry of the attachment popup in the chat overlay's coordinate space.
/// The scale transition is applied to this entire space so the point at
/// which it expands/collapses is exactly the actual paperclip's center.
struct ComposerAttachmentGeometry {
    static let buttonDiameter: CGFloat = 40
    let menuWidth: CGFloat
    let menuX: CGFloat
    let menuHeight: CGFloat
    let pivot: CGPoint

    init(viewport: CGSize, source: CGRect) {
        let width = max(1, viewport.width)
        let height = max(1, viewport.height)
        let margin = min(12, max(0, (width - 1) / 2))
        menuWidth = min(268, max(1, width - 2 * margin))
        menuX = max(margin, min(source.minX, width - menuWidth - margin))
        menuHeight = max(1, source.minY - 8)
        // The keyboard can move the source very close to the viewport edge.
        // Never clamp its center to the popup: the source is the pivot.
        pivot = CGPoint(x: source.midX / width, y: source.midY / height)
    }
}
