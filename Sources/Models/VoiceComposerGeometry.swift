import Foundation

/// Pure presentation math used by the inline composer; no capture or send state.
enum VoiceComposerGeometry {
    static let fieldMinimum: CGFloat = 40
    static let textMaximum: CGFloat = 72
    static let textMinimum: CGFloat = 22
    static let transportHeight: CGFloat = 44
    static let heldOrb: CGFloat = 92
    static let sendOrb: CGFloat = 44
    static let heldInset: CGFloat = 88
    static let sendInset: CGFloat = 54

    static func textHeight(_ measured: CGFloat) -> CGFloat {
        min(textMaximum, max(textMinimum, measured.isFinite ? measured : textMinimum))
    }

    static func waveformBins(_ samples: [CGFloat], count: Int) -> [CGFloat] {
        guard count > 0 else { return [] }
        return (0..<count).map { index in
            let start = index * samples.count / count
            let end = min(samples.count, max(start + 1, (index + 1) * samples.count / count))
            guard start < end else { return 0 }
            return samples[start..<end].reduce(CGFloat(0)) { peak, item in
                max(peak, item.isFinite ? min(1, max(0, item)) : 0)
            }
        }
    }

    static func seekFraction(x: CGFloat, width: CGFloat) -> Double? {
        guard width.isFinite, width > 1, x.isFinite else { return nil }
        return Double(max(0, min(1, x / width)))
    }
}
