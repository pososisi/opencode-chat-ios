import Foundation

/// The image is aspect-fitted into the handset and optionally magnified.
/// Pointer and wheel input always map from that exact image rect to viewport CSS pixels.
enum SteelGestureGeometry {
    static func sameAspect(_ a: CGSize, _ b: CGSize) -> Bool {
        guard a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return false }
        return abs((a.width / a.height) / (b.width / b.height) - 1) < 0.04
    }

    static func frame(image: CGSize, in bounds: CGRect, zoom: CGFloat, offset: CGPoint) -> (CGRect, CGPoint) {
        guard image.width > 0, image.height > 0, bounds.width > 0, bounds.height > 0 else { return (.zero, .zero) }
        let fit = min(bounds.width / image.width, bounds.height / image.height)
        let width = image.width * fit * zoom, height = image.height * fit * zoom
        let limitX = max(0, (width - bounds.width) / 2), limitY = max(0, (height - bounds.height) / 2)
        let clamped = CGPoint(x: min(limitX, max(-limitX, offset.x)), y: min(limitY, max(-limitY, offset.y)))
        return (CGRect(x: bounds.midX - width / 2 + clamped.x, y: bounds.midY - height / 2 + clamped.y,
                       width: width, height: height), clamped)
    }

    static func point(_ p: CGPoint, imageRect: CGRect, viewport: CGSize, clamp: Bool = false) -> CGPoint? {
        guard imageRect.width > 0, imageRect.height > 0, viewport.width >= 1, viewport.height >= 1,
              clamp || imageRect.contains(p) else { return nil }
        return CGPoint(x: min(viewport.width - 1, max(0, (p.x - imageRect.minX) / imageRect.width * viewport.width)),
                       y: min(viewport.height - 1, max(0, (p.y - imageRect.minY) / imageRect.height * viewport.height)))
    }

    static func wheel(from previous: CGPoint, to next: CGPoint, imageRect: CGRect, viewport: CGSize) -> CGPoint {
        guard imageRect.width > 0, imageRect.height > 0, viewport.width > 0, viewport.height > 0 else { return .zero }
        return CGPoint(x: (previous.x - next.x) * viewport.width / imageRect.width,
                       y: (previous.y - next.y) * viewport.height / imageRect.height)
    }
}
