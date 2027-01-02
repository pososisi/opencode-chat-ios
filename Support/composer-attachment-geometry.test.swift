import Foundation

@main
struct Tests {
    static func main() {
        let diameter = ComposerAttachmentGeometry.buttonDiameter
        precondition(diameter == 40)

        // Normal / compact width, keyboard raised, and trailing clamp:
        // use actual source layout coordinates, not inferred row width.
        for (viewport, origin) in [
            (CGSize(width: 393, height: 800), CGPoint(x: 19, y: 740)),
            (CGSize(width: 320, height: 420), CGPoint(x: 19, y: 365)),
            (CGSize(width: 268, height: 480), CGPoint(x: 32, y: 420)),
            (CGSize(width: 180, height: 320), CGPoint(x: 128, y: 264))
        ] {
            let source = CGRect(origin: origin, size: CGSize(width: diameter, height: diameter))
            let layout = ComposerAttachmentGeometry(viewport: viewport, source: source)
            precondition(layout.menuWidth <= 268 && layout.menuWidth <= viewport.width - 24)
            precondition(layout.menuX >= 12 && layout.menuX + layout.menuWidth <= viewport.width - 12)
            precondition(layout.menuHeight == source.minY - 8)
            let pivotInOverlay = CGPoint(x: layout.pivot.x * viewport.width,
                                         y: layout.pivot.y * viewport.height)
            precondition(abs(pivotInOverlay.x - source.midX) < 0.001 &&
                         abs(pivotInOverlay.y - source.midY) < 0.001)
            // A scale transition around this pivot leaves the source center
            // fixed and every menu point approaches it as scale tends to 0.
            let corner = CGPoint(x: layout.menuX, y: layout.menuHeight)
            let scaled = CGPoint(x: pivotInOverlay.x + (corner.x - pivotInOverlay.x) * 0.04,
                                 y: pivotInOverlay.y + (corner.y - pivotInOverlay.y) * 0.04)
            precondition(abs(scaled.x - pivotInOverlay.x) < 12 &&
                         abs(scaled.y - pivotInOverlay.y) < 2)
        }
        let tiny = ComposerAttachmentGeometry(viewport: .zero, source: .zero)
        precondition(tiny.menuWidth == 1 && tiny.menuHeight == 1 && tiny.pivot.x.isFinite)
        print("Attachment geometry: fixed 40pt source, exact center pivot, keyboard and narrow-screen clamp")
    }
}
