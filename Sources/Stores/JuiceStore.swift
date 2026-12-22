import Foundation

struct JuiceJob: Codable, Equatable {
    var id: String
    var prompt: String
    var generationID: String?
    var status: String
    var title: String?
    var shareURL: String?
    var error: String?
    var createdAt: Date
    var updatedAt: Date
    var attempt: Int

    var isCompleted: Bool { status == "completed" }
    var isFailed: Bool { ["failed", "canceled", "deleted"].contains(status) }
    var isActive: Bool { !isCompleted && !isFailed }
}

/// Tracks tryjuice.ai generations started from chat markers.
///
/// A design takes one to three minutes, so the job is written to
/// UserDefaults: closing the chat or the app and coming back resumes polling
/// instead of starting (and paying for) a second generation.
@MainActor
final class JuiceStore: ObservableObject {
    static let shared = JuiceStore()

    @Published private(set) var jobs: [String: JuiceJob] = [:]

    private let storageKey = "juice.jobs.v1"
    private var running: Set<String> = []
    private var htmlMemory: [String: String] = [:]
    private let fileManager = FileManager.default

    private init() {
        load()
        prune()
    }

    func job(id: String) -> JuiceJob? {
        jobs[id]
    }

    func run(id: String, prompt: String) async {
        if let existing = jobs[id], existing.prompt != prompt {
            jobs[id] = makeJob(id: id, prompt: prompt)
            save()
        } else if jobs[id] == nil {
            jobs[id] = makeJob(id: id, prompt: prompt)
            save()
        }

        await advance(id: id)
    }

    func retry(id: String) async {
        guard var job = jobs[id] else { return }
        job.generationID = nil
        job.status = "pending"
        job.title = nil
        job.shareURL = nil
        job.error = nil
        job.updatedAt = Date()
        job.attempt += 1
        jobs[id] = job
        save()
        await advance(id: id)
    }

    func share(id: String) async throws -> URL {
        guard let job = jobs[id],
              let generationID = job.generationID,
              job.isCompleted else {
            throw JuiceError.notReady
        }
        guard let key = KeychainStore.read(JuiceCredentials.keychainKey), !key.isEmpty else {
            throw JuiceError.missingKey
        }

        let url = try await JuiceClient().share(id: generationID, apiKey: key)
        if var job = jobs[id] {
            job.shareURL = url.absoluteString
            job.updatedAt = Date()
            jobs[id] = job
            save()
        }
        return url
    }

    func html(id: String) async throws -> String {
        guard let job = jobs[id],
              let generationID = job.generationID,
              job.isCompleted else {
            throw JuiceError.notReady
        }

        if let cached = htmlMemory[generationID] {
            return cached
        }

        let file = cacheFile(generationID: generationID)
        if let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty {
            htmlMemory[generationID] = text
            return text
        }

        guard let key = KeychainStore.read(JuiceCredentials.keychainKey), !key.isEmpty else {
            throw JuiceError.missingKey
        }

        let text = try await JuiceClient().html(id: generationID, apiKey: key)
        htmlMemory[generationID] = text
        try? fileManager.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? text.write(to: file, atomically: true, encoding: .utf8)
        return text
    }

    private func advance(id: String) async {
        guard !running.contains(id) else { return }
        guard let job = jobs[id], job.isActive else { return }
        // A paused integration must not start new billable design requests.
        guard job.generationID != nil || UserDefaults.standard.object(forKey: "integration.juice.enabled") as? Bool != false else { return }

        guard let key = KeychainStore.read(JuiceCredentials.keychainKey), !key.isEmpty else {
            fail(id: id, message: JuiceError.missingKey.localizedDescription)
            return
        }

        running.insert(id)
        defer { running.remove(id) }

        do {
            if jobs[id]?.generationID == nil {
                let created = try await JuiceClient().createGeneration(
                    prompt: job.prompt,
                    apiKey: key,
                    idempotencyKey: "\(id)#\(job.attempt)"
                )
                apply(created, to: id)
            }

            while true {
                guard let current = jobs[id],
                      current.isActive,
                      let generationID = current.generationID else {
                    return
                }

                try await Task.sleep(nanoseconds: 4_000_000_000)
                try Task.checkCancellation()

                let result = try await JuiceClient().generation(
                    id: generationID,
                    apiKey: key
                )
                apply(result, to: id)

                if result.isCompleted || result.isFailed { return }
            }
        } catch is CancellationError {
            return
        } catch {
            fail(id: id, message: error.localizedDescription)
        }
    }

    private func apply(_ result: JuiceGenerationResult, to id: String) {
        guard var job = jobs[id] else { return }
        job.generationID = result.id
        job.status = result.status
        if let title = result.title, !title.isEmpty {
            job.title = title
        }
        if let shareURL = result.shareURL, !shareURL.isEmpty {
            job.shareURL = shareURL
        }
        job.error = result.isFailed
            ? (result.error?.message ?? "tryjuice.ai не смог создать дизайн.")
            : nil
        job.updatedAt = Date()
        jobs[id] = job
        save()
    }

    private func fail(id: String, message: String) {
        guard var job = jobs[id] else { return }
        job.status = "failed"
        job.error = message
        job.updatedAt = Date()
        jobs[id] = job
        save()
    }

    private func makeJob(id: String, prompt: String) -> JuiceJob {
        JuiceJob(
            id: id,
            prompt: prompt,
            generationID: nil,
            status: "pending",
            title: nil,
            shareURL: nil,
            error: nil,
            createdAt: Date(),
            updatedAt: Date(),
            attempt: 0
        )
    }

    private func cacheFile(generationID: String) -> URL {
        fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JuiceDesigns", isDirectory: true)
            .appendingPathComponent("\(generationID).html")
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-14 * 24 * 60 * 60)
        let stale = jobs.filter { $0.value.updatedAt < cutoff }.map { $0.key }
        guard !stale.isEmpty else { return }
        for key in stale {
            jobs.removeValue(forKey: key)
        }
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: JuiceJob].self, from: data) else {
            return
        }
        jobs = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(jobs) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
