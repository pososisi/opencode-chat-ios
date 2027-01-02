import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Physical memory charged to this process by the kernel, not free/total RAM
/// on the phone. No allocation scanning, logging, persistence or network work.
enum AppMemoryFootprint {
    static func displayedMegabytes(bytes: UInt64?) -> String {
        guard let bytes, bytes > 0 else { return "RAM —" }
        let megabytes = bytes / 1_000_000
        return "RAM \(megabytes) MB"
    }

    nonisolated static func bytes() -> UInt64? {
        #if canImport(Darwin)
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        // phys_footprint is available on every supported iOS release. A
        // failed/empty query is not interpreted as zero memory usage.
        guard result == KERN_SUCCESS, info.phys_footprint > 0 else { return nil }
        return UInt64(info.phys_footprint)
        #else
        return nil
        #endif
    }
}

/// Main-thread admission gate for asynchronous read-only samples. Allow just
/// one outstanding kernel query/update even if a timer fires while scrolling.
/// The generation prevents a sample from before suspension contaminating the
/// new foreground session; a delayed UI update is replaced rather than shown.
struct AppMemorySamplingGate {
    enum Completion: Equatable { case publish, resample, discard }

    private var generation: UInt64 = 0
    private var running = false
    private var inFlight: UInt64?

    mutating func start() {
        guard !running else { return }
        generation &+= 1
        running = true
    }

    mutating func stop() {
        guard running else { return }
        running = false
        generation &+= 1
    }

    mutating func begin() -> UInt64? {
        guard running, inFlight == nil else { return nil }
        inFlight = generation
        return generation
    }

    mutating func finish(generation completed: UInt64, age: TimeInterval) -> Completion {
        guard inFlight == completed else { return .discard }
        inFlight = nil
        guard running else { return .discard }
        return generation == completed && age >= 0 && age < 2 ? .publish : .resample
    }
}
