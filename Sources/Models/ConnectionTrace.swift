import Foundation

/// A fixed-scale trace of real round-trip samples, not an animated simulated
/// electrical signal. X positions are sample order; no latency is invented.
enum ConnectionTrace {
    static let capacity = 24

    struct Point: Equatable {
        let x: Double
        let y: Double
    }

    static func points(history: [Int], latest: Int?, reachable: Bool) -> [Point] {
        guard reachable, let latest, latest >= 0 else { return [] }
        var samples = Array(history.suffix(capacity)).filter { $0 >= 0 }
        // Compatible with a newly observed profile or an older caller that
        // supplies only the latest actual measurement.
        if samples.last != latest { samples.append(latest) }
        samples = Array(samples.suffix(capacity))
        let offset = capacity - samples.count
        return samples.enumerated().map { index, sample in
            Point(x: Double(offset + index) / Double(capacity - 1),
                  y: height(for: sample))
        }
    }

    /// A fixed logarithmic range makes 100–1400 ms variations visible in the
    /// tiny card without letting a single slow response flatten nearby points.
    /// The textual latency remains the original (unclamped) measured value.
    private static func height(for milliseconds: Int) -> Double {
        let scaled = log1p(Double(min(milliseconds, 6000)) / 100) / log1p(60)
        return 1 - scaled
    }
}
