import Foundation

@main struct AppMemoryFootprintTest {
    static func main() {
        precondition(AppMemoryFootprint.displayedMegabytes(bytes: nil) == "RAM —")
        precondition(AppMemoryFootprint.displayedMegabytes(bytes: 0) == "RAM —")
        precondition(AppMemoryFootprint.displayedMegabytes(bytes: 123_456_789) == "RAM 123 MB")
        precondition(AppMemoryFootprint.displayedMegabytes(bytes: 2_048_000_000) == "RAM 2048 MB")
        #if canImport(Darwin)
        // Run against the current process, not a mocked total-memory value.
        precondition((AppMemoryFootprint.bytes() ?? 0) > 0)
        #else
        precondition(AppMemoryFootprint.bytes() == nil)
        #endif
        var gate = AppMemorySamplingGate()
        precondition(gate.begin() == nil)
        gate.start()
        let beforePause = gate.begin()!
        precondition(gate.begin() == nil)
        gate.stop()
        precondition(gate.begin() == nil)
        gate.start()
        precondition(gate.begin() == nil) // no parallel read during foreground transition
        precondition(gate.finish(generation: beforePause, age: 0.1) == .resample)
        let current = gate.begin()!
        precondition(current != beforePause)
        precondition(gate.finish(generation: current, age: 3) == .resample) // UI stalled
        precondition(gate.begin() == current)
        precondition(gate.finish(generation: current, age: 0.1) == .publish)
        precondition(gate.begin() == current)
        gate.stop()
        precondition(gate.finish(generation: current, age: 0.1) == .discard)
        precondition(gate.begin() == nil)
        print("RAM: physical process footprint, honest unavailable state, MB display and foreground sample gate")
    }
}
