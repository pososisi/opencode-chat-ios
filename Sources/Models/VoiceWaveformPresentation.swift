import Foundation

/// Pure Telegram-style waveform layout: actual peaks only, scaled to the
/// bubble's available width and a monotonic playback position.
enum VoiceWaveformPresentation {
    static func barCount(width: CGFloat, sampleCount: Int) -> Int {
        guard width.isFinite, width > 0, sampleCount > 0 else { return 0 }
        return max(1, min(sampleCount, 64, Int(min(width / 4, 64))))
    }

    static func barHeight(level: CGFloat, available: CGFloat) -> CGFloat {
        guard available.isFinite, available > 0 else { return 0 }
        let safe = level.isFinite ? min(1, max(0, level)) : 0
        let maximum = min(available, 26)
        return min(maximum, max(2, maximum * safe))
    }

    static func isPlayed(index: Int, count: Int, progress: Double) -> Bool {
        guard count > 0, index >= 0, index < count, progress.isFinite, progress > 0 else { return false }
        return (Double(index) + 0.5) / Double(count) <= min(1, progress)
    }
}
