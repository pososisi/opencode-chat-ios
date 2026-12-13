import Foundation

@MainActor
final class SpeechChunkPipeline {
    private var tasks: [Int: Task<Data, Error>] = [:]
    private var buffers: [Int: Data] = [:]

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
            tasks[index] = nil
            return try await task.value
        }

        return try await synthesize(text)
    }

    func cancelAll() {
        for task in tasks.values {
            task.cancel()
        }
        tasks.removeAll()
        buffers.removeAll()
    }
}
