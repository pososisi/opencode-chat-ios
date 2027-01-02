import Foundation

@main
struct SteelFrameBackpressureTests {
    @MainActor
    static func main() async throws {
        var buffer = SteelLatestFrameBuffer<Int>()
        precondition(!buffer.hasFrame)
        for frame in 0..<100_000 { buffer.offer(frame) }
        precondition(buffer.hasFrame && buffer.take() == 99_999 && !buffer.hasFrame)
        buffer.offer(1); buffer.clear(); precondition(buffer.take() == nil)
        precondition(SteelFramePacing.delay(lastPresentation: nil, now: 0) == 0)
        precondition(abs(SteelFramePacing.delay(lastPresentation: 10, now: 10.01) - 0.04) < 0.0001)
        precondition(SteelFramePacing.delay(lastPresentation: 10, now: 10.1) == 0)

        // A simulated 100 ms acknowledgment RTT plus 10 ms per WebSocket
        // write. Time to *release dispatch* models when Chrome can click.
        // This is not a measurement of a real Steel server.
        var commands: [String] = []
        var dispatchTimes: [Double] = []
        var started = ProcessInfo.processInfo.systemUptime
        func send(_ command: String) async throws {
            try await Task.sleep(nanoseconds: 10_000_000)
            commands.append(command)
            dispatchTimes.append(ProcessInfo.processInfo.systemUptime - started)
        }
        try await send("mousePressed")
        try await Task.sleep(nanoseconds: 100_000_000) // legacy: wait for down ACK
        try await send("mouseReleased")
        let oldRelease = dispatchTimes.last!
        commands.removeAll(); dispatchTimes.removeAll()
        started = ProcessInfo.processInfo.systemUptime
        try await SteelOrderedInput.writePair("mousePressed", "mouseReleased", write: send)
        let release = dispatchTimes.last!
        precondition(commands == ["mousePressed", "mouseReleased"])
        // Timing is informational: loaded CI hosts can deschedule either writer.
        try await Task.sleep(nanoseconds: 100_000_000) // both replies still observed
        print(String(format: "Synthetic release dispatch: %.0f ms sequential ACK vs %.0f ms ordered pair; one waiting frame after 100,000 arrivals; 20 FPS cap",
                     oldRelease * 1000, release * 1000))

        enum Expected: Error { case failure }
        commands.removeAll()
        do {
            try await SteelOrderedInput.writePair("mousePressed", "mouseReleased") { command in
                commands.append(command)
                throw Expected.failure
            }
            fatalError("Failed press write did not abort pair")
        } catch Expected.failure {}
        precondition(commands == ["mousePressed"])
    }
}
