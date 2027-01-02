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

enum SteelFramePacing {
    static let maximumFPS: Double = 20
    static func delay(lastPresentation: Double?, now: Double) -> Double {
        guard let lastPresentation else { return 0 }
        return max(0, 1 / maximumFPS - (now - lastPresentation))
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
