import Foundation

@MainActor
final class SpeechChunkPipeline {
    private var tasks: [Int: Task<Data, Error>] = [:]
    private var buffers: [Int: Data] = [:]
    private var generation = UUID()

    func schedule(
        _ index: Int,
        text: String,
        synthesize: @escaping (String) async throws -> Data
    ) {
        guard tasks[index] == nil, buffers[index] == nil else { return }

        tasks[index] = Task { @MainActor in
            try await synthesize(text)
        }
    }

    func data(
        for index: Int,
        text: String,
        synthesize: @escaping (String) async throws -> Data
    ) async throws -> Data {
        if let buffer = buffers[index] {
            buffers[index] = nil
            return buffer
        }

        if let task = tasks[index] {
            // Keep the current synthesis cancellable until it really returns.
            let captured = generation
            defer { if generation == captured { tasks[index] = nil } }
            let data = try await task.value
            try Task.checkCancellation()
            guard generation == captured else { throw CancellationError() }
            return data
        }

        return try await synthesize(text)
    }

    func cancelAll() {
        generation = UUID()
        for task in tasks.values {
            task.cancel()
        }
        tasks.removeAll()
        buffers.removeAll()
    }
}
