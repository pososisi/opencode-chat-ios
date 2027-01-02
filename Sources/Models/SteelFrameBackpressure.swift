import Foundation

/// Exactly one waiting frame while a decoder works. Intermediate video frames
/// may be discarded; CDP acknowledgments are sent independently for each one.
/// Never store an unbounded queue of compressed images under network pressure.
struct SteelLatestFrameBuffer<Frame> {
    private var newest: Frame?
    var hasFrame: Bool { newest != nil }
    mutating func offer(_ frame: Frame) { newest = frame }
    mutating func take() -> Frame? {
        let selected = newest
        newest = nil
        return selected
    }
    mutating func clear() { newest = nil }
}

/// Cross-thread ingress has one latest packet and at most one scheduled main-actor
/// drain. The socket receive/ACK loop never waits for SwiftUI to finish drawing.
final class SteelFrameIngress<Frame: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var newest: Frame?
    private var drainScheduled = false
    private var scope: String?

    /// Drop a stale page's queued pixels on a target transition. Keep the
    /// existing drain reservation; that one task may deliver the new page's
    /// latest frame, but the obsolete page must never overwrite it.
    func setScope(_ newScope: String?) {
        lock.lock(); defer { lock.unlock() }
        guard scope != newScope else { return }
        scope = newScope; newest = nil
    }

    /// True means the caller is responsible for scheduling exactly one drain.
    func offer(_ frame: Frame, scope frameScope: String? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard scope == frameScope else { return false }
        newest = frame
        guard !drainScheduled else { return false }
        drainScheduled = true
        return true
    }

    func take() -> Frame? {
        lock.lock(); defer { lock.unlock() }
        let frame = newest
        newest = nil; drainScheduled = false
        return frame
    }
}

/// Request IDs are always even; off-main screencast ACKs are always odd.
/// Independent sequence spaces prevent ACK responses from growing pending
/// request state or requiring a main-actor hop.
struct SteelCommandSequence {
    private(set) var last: Int
    init(acknowledgments: Bool = false) { last = acknowledgments ? -1 : 0 }
    mutating func next() -> Int { last += 2; return last }
    static func isAcknowledgment(_ id: Int) -> Bool { id > 0 && id % 2 == 1 }
}

enum SteelFramePacing {
    static let maximumFPS: Double = 30
    static func delay(lastDecodeStart: Double?, now: Double) -> Double {
        guard let lastDecodeStart else { return 0 }
        return max(0, 1 / maximumFPS - (now - lastDecodeStart))
    }
}

/// One ordered connection writer for a click pair: CDP consumes down then up
/// immediately. We still independently check both command acknowledgments.
enum SteelOrderedInput {
    @MainActor
    static func writePair<Message>(_ down: Message, _ up: Message,
                                   write: (Message) async throws -> Void) async throws {
        try await write(down)
        try await write(up)
    }
}
