import Foundation

/// The image is aspect-fitted into the handset and optionally magnified.
/// Pointer and wheel input always map from that exact image rect to viewport CSS pixels.
enum SteelGestureGeometry {
    static func sameAspect(_ a: CGSize, _ b: CGSize) -> Bool {
        guard validSize(a), validSize(b) else { return false }
        return abs((a.width / a.height) / (b.width / b.height) - 1) < 0.04
    }

    static func validSize(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width >= 1 && size.height >= 1
            && size.width <= 32768 && size.height <= 32768
    }

    static func validPoint(_ point: CGPoint, viewport: CGSize) -> Bool {
        validSize(viewport) && point.x.isFinite && point.y.isFinite
            && point.x >= 0 && point.y >= 0 && point.x < viewport.width && point.y < viewport.height
    }

    static func clamp(_ point: CGPoint, viewport: CGSize) -> CGPoint? {
        guard validSize(viewport), point.x.isFinite, point.y.isFinite else { return nil }
        return CGPoint(x: min(viewport.width - 1, max(0, point.x)), y: min(viewport.height - 1, max(0, point.y)))
    }

    static func frame(image: CGSize, in bounds: CGRect, zoom: CGFloat, offset: CGPoint) -> (CGRect, CGPoint) {
        guard validSize(image), validSize(bounds.size), zoom.isFinite, zoom >= 1, zoom <= 5,
              offset.x.isFinite, offset.y.isFinite else { return (.zero, .zero) }
        let fit = min(bounds.width / image.width, bounds.height / image.height)
        let width = image.width * fit * zoom, height = image.height * fit * zoom
        let limitX = max(0, (width - bounds.width) / 2), limitY = max(0, (height - bounds.height) / 2)
        let clamped = CGPoint(x: min(limitX, max(-limitX, offset.x)), y: min(limitY, max(-limitY, offset.y)))
        return (CGRect(x: bounds.midX - width / 2 + clamped.x, y: bounds.midY - height / 2 + clamped.y,
                       width: width, height: height), clamped)
    }

    static func point(_ p: CGPoint, imageRect: CGRect, viewport: CGSize, clamp: Bool = false) -> CGPoint? {
        guard validSize(imageRect.size), validSize(viewport), p.x.isFinite, p.y.isFinite,
              imageRect.minX.isFinite, imageRect.minY.isFinite, clamp || imageRect.contains(p) else { return nil }
        return CGPoint(x: min(viewport.width - 1, max(0, (p.x - imageRect.minX) / imageRect.width * viewport.width)),
                       y: min(viewport.height - 1, max(0, (p.y - imageRect.minY) / imageRect.height * viewport.height)))
    }

    static func wheel(from previous: CGPoint, to next: CGPoint, imageRect: CGRect, viewport: CGSize) -> CGPoint {
        guard validSize(imageRect.size), validSize(viewport), previous.x.isFinite, previous.y.isFinite,
              next.x.isFinite, next.y.isFinite else { return .zero }
        return CGPoint(x: (previous.x - next.x) * viewport.width / imageRect.width,
                       y: (previous.y - next.y) * viewport.height / imageRect.height)
    }
}

/// Only consecutive motion events may coalesce. Click, release, navigation,
/// keyboard and tab transitions are ordering barriers.
enum SteelQueuedInput {
    case action(@MainActor (String) async throws -> Void)
    case dragBegin(CGPoint)
    case dragMove(CGPoint)
    case dragEnd(CGPoint)
    case wheel(point: CGPoint, delta: CGPoint)
}

struct SteelInputBuffer {
    static let capacity = 48
    private(set) var events: [SteelQueuedInput] = []

    @discardableResult
    mutating func append(_ event: SteelQueuedInput) -> Bool {
        if let last = events.last {
            switch (last, event) {
            case (.dragMove, .dragMove):
                events[events.count - 1] = event
                return true
            case (.wheel(_, let old), .wheel(let point, let next)):
                // Keep accumulated movement bounded; no backlog per touch frame.
                events[events.count - 1] = .wheel(point: point,
                    delta: CGPoint(x: max(-4500, min(4500, old.x + next.x)),
                                   y: max(-4500, min(4500, old.y + next.y))))
                return true
            default: break
            }
        }
        // Reserve a release slot even when other discrete commands fill the
        // ordinary queue. Release must never be dropped after a mouse-down.
        if case .dragEnd = event {
            events.append(event)
            return true
        }
        guard events.count < Self.capacity else { return false }
        events.append(event)
        return true
    }

    mutating func pop() -> SteelQueuedInput? {
        events.isEmpty ? nil : events.removeFirst()
    }

    mutating func removeAll() { events.removeAll(keepingCapacity: true) }
}
