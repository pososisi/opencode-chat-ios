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
        // Simulate a stalled main actor: one scheduled drain for a 100k frame burst.
        let ingress = SteelFrameIngress<Int>()
        var drains = 0
        for frame in 0..<100_000 { if ingress.offer(frame) { drains += 1 } }
        precondition(drains == 1 && ingress.take() == 99_999 && ingress.take() == nil)
        precondition(ingress.offer(100_000) && ingress.take() == 100_000)
        precondition(ingress.offer(100_001))
        precondition(!ingress.offer(100_002) && ingress.take() == 100_002)
        // A pending old-target drain is retained, but only new-target frames
        // may fill it after switching. A late obsolete frame cannot erase it.
        ingress.setScope("old")
        precondition(ingress.offer(1, scope: "old"))
        ingress.setScope("new")
        precondition(!ingress.offer(2, scope: "new"))
        precondition(!ingress.offer(3, scope: "old"))
        precondition(ingress.take() == 2)
        // Concurrent burst still schedules one drain (already held by first offer).
        precondition(ingress.offer(-1, scope: "new"))
        DispatchQueue.concurrentPerform(iterations: 50_000) { frame in
            precondition(!ingress.offer(frame, scope: "new"))
        }
        precondition(ingress.take() != nil && ingress.take() == nil)
        ingress.setScope(nil)
        precondition(!ingress.offer(4, scope: "new"))
        var sequence = SteelCommandSequence(), acknowledgments = SteelCommandSequence(acknowledgments: true)
        for _ in 0..<100_000 {
            let request = sequence.next(), ack = acknowledgments.next()
            precondition(request != ack && !SteelCommandSequence.isAcknowledgment(request))
            precondition(SteelCommandSequence.isAcknowledgment(ack))
        }
        precondition(SteelFramePacing.delay(lastDecodeStart: nil, now: 0) == 0)
        precondition(abs(SteelFramePacing.delay(lastDecodeStart: 10, now: 10.01) - (1.0 / 30 - 0.01)) < 0.0001)
        precondition(SteelFramePacing.delay(lastDecodeStart: 10, now: 10.1) == 0)

        // Deterministic decode pacing: the old 20 FPS implementation slept
        // 50 ms *after* each 10 ms decode (effective 16.7 FPS). Starting the
        // 30 FPS interval at decode start eliminates that added decode delay.
        var t = 0.0
        var lastDecodeStart: Double?
        for _ in 0..<30 {
            t += SteelFramePacing.delay(lastDecodeStart: lastDecodeStart, now: t)
            lastDecodeStart = t
            t += 0.01
        }
        precondition(t < 1.0 && t > 0.96)
        print("Synthetic 100,000-frame ingress schedules one main-actor drain; simulated 10ms decode: 16.7 → 30 FPS steady-state")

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
        print(String(format: "Synthetic release dispatch: %.0f ms sequential ACK vs %.0f ms ordered pair; one waiting frame after 100,000 arrivals; 30 FPS decode-start cap",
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
