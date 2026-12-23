import Foundation
import SwiftUI

struct FeatherGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let origin = CGPoint(
            x: rect.midX - 12 * scale,
            y: rect.midY - 12 * scale
        )

        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }

        let tip = CGPoint(x: 20.8, y: 3.2)
        let end = CGPoint(x: 4.2, y: 19.8)
        let dx = end.x - tip.x
        let dy = end.y - tip.y
        let length = max(sqrt(dx * dx + dy * dy), 1)
        let ux = dx / length
        let uy = dy / length
        let nx = -uy
        let ny = ux

        let start: CGFloat = 2.0
        let stop: CGFloat = 14.6
        let steps = 40

        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for index in 0...steps {
            let fraction = CGFloat(index) / CGFloat(steps)
            let distance = start + (stop - start) * fraction
            let envelope = pow(sin(.pi * fraction), 0.8)
            var notch: CGFloat = 1
            for center in [CGFloat(0.28), 0.52, 0.76] {
                notch -= 0.22 * exp(-pow((fraction - center) / 0.055, 2))
            }
            let width = 4.3 * envelope * max(notch, 0.45)
            let axisX = tip.x + ux * distance
            let axisY = tip.y + uy * distance
            left.append(point(axisX - nx * width, axisY - ny * width))
            right.append(point(axisX + nx * width, axisY + ny * width))
        }

        var path = Path()
        if let first = left.first {
            path.move(to: first)
            for value in left.dropFirst() { path.addLine(to: value) }
            for value in right.reversed() { path.addLine(to: value) }
            path.closeSubpath()
        }

        var stem = Path()
        stem.move(to: point(tip.x + ux * 2.4, tip.y + uy * 2.4))
        stem.addLine(to: point(end.x, end.y))
        let stroke = StrokeStyle(lineWidth: 1.9 * scale, lineCap: .round)
        path.addPath(stem.strokedPath(stroke))

        return path
    }
}

struct FeatherImportLabel: View {
    @Environment(\.paletteRevision) private var paletteRevision
    var body: some View {
        let _ = paletteRevision
        HStack(spacing: 4) {
            FeatherGlyph()
                .fill(AppTheme.accent)
                .frame(width: 12, height: 12)
            Text("В Feather")
                .font(.caption2.weight(.semibold))
        }
    }
}
