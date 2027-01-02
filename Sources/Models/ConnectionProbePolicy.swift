import Foundation
import Dispatch

/// Real HTTP round trips, not request retries or wall-clock time changes.
enum ConnectionProbePolicy {
    static let interval: UInt64 = 2_500_000_000
    static let failureInterval: UInt64 = 10_000_000_000
    static let historyLimit = 24

    static func tick() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    static func milliseconds(since start: UInt64, at end: UInt64 = tick()) -> Int {
        guard end >= start else { return 0 }
        return Int(clamping: (end - start) / 1_000_000)
    }

    static func appending(_ latency: Int?, previous: [Int]) -> [Int] {
        guard let latency, latency >= 0 else { return [] }
        return Array((previous.suffix(historyLimit - 1) + [latency]).suffix(historyLimit))
    }
}

/// The token is owned by one current transport generation. Finishing a stale
/// or cancelled probe cannot release another request's single-flight slot.
struct ConnectionProbeFlight {
    private(set) var current: UUID?

    mutating func begin() -> UUID? {
        guard current == nil else { return nil }
        let id = UUID()
        current = id
        return id
    }

    func contains(_ id: UUID) -> Bool { current == id }

    mutating func finish(_ id: UUID) {
        if current == id { current = nil }
    }

    mutating func invalidate() { current = nil }
}
