import CryptoKit
import Foundation
import UIKit

/// Keeps generated Cloudflare images on disk and de-duplicates requests.
///
/// Chat rows are recreated while scrolling, so a card must not ask Cloudflare
/// for the same picture twice. The cache key includes the prompt and the model;
/// the file lives in Caches and can always be regenerated.
@MainActor
final class CloudflareImageStore: ObservableObject {
    static let shared = CloudflareImageStore()

    @Published private(set) var generatingKeys: Set<String> = []
    @Published private(set) var failures: [String: String] = [:]

    private var memory: [String: URL] = [:]
    private var tasks: [String: Task<URL, Error>] = [:]
    private let fileManager = FileManager.default

    private let decodedCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 24
        return cache
    }()

    private init() {
        prune()
    }

    /// Decoded images are kept in memory so scrolling a chat with several
    /// pictures does not decode the same JPEG on every row creation.
    func decodedImage(at url: URL) -> UIImage? {
        let key = url.path as NSString
        if let cached = decodedCache.object(forKey: key) {
            return cached
        }
        guard let data = try? Data(contentsOf: url),
              let image = UIImage(data: data) else {
            return nil
        }
        decodedCache.setObject(image, forKey: key)
        return image
    }

    static func key(prompt: String, model: CloudflareImageModel) -> String {
        let input = model.rawValue + "|" + prompt
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func cachedURL(prompt: String, model: CloudflareImageModel) -> URL? {
        let key = Self.key(prompt: prompt, model: model)
        if let url = memory[key], fileManager.fileExists(atPath: url.path) {
            return url
        }

        for ext in ["jpg", "png"] {
            let url = fileURL(key: key, ext: ext)
            if fileManager.fileExists(atPath: url.path) {
                memory[key] = url
                return url
            }
        }
        return nil
    }

    /// Looks for a picture made from this prompt by any model. Switching the
    /// model in Settings must not replace pictures that are already in a chat.
    func cachedURL(prompt: String) -> URL? {
        for model in CloudflareImageModel.allCases {
            if let url = cachedURL(prompt: prompt, model: model) {
                return url
            }
        }
        return nil
    }

    func image(
        prompt: String,
        model: CloudflareImageModel,
        store: AppStore
    ) async throws -> URL {
        let key = Self.key(prompt: prompt, model: model)
        if let cached = cachedURL(prompt: prompt, model: model) {
            return cached
        }

        if let task = tasks[key] {
            return try await task.value
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            let result = try await store.generateCloudflareImage(prompt: prompt)
            let url = self.fileURL(key: key, ext: result.fileExtension)
            try result.data.write(to: url, options: .atomic)
            self.memory[key] = url
            return url
        }

        tasks[key] = task
        generatingKeys.insert(key)
        failures[key] = nil

        defer {
            tasks[key] = nil
            generatingKeys.remove(key)
        }

        do {
            return try await task.value
        } catch {
            failures[key] = error.localizedDescription
            throw error
        }
    }

    @discardableResult
    func regenerate(
        prompt: String,
        model: CloudflareImageModel,
        store: AppStore
    ) async throws -> URL {
        for candidate in CloudflareImageModel.allCases {
            let candidateKey = Self.key(prompt: prompt, model: candidate)
            failures[candidateKey] = nil
            memory[candidateKey] = nil
            for ext in ["jpg", "png"] {
                try? fileManager.removeItem(at: fileURL(key: candidateKey, ext: ext))
            }
        }
        return try await image(prompt: prompt, model: model, store: store)
    }

    private func fileURL(key: String, ext: String) -> URL {
        cacheDirectory.appendingPathComponent("\(key).\(ext)")
    }

    private var cacheDirectory: URL {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let directory = base.appendingPathComponent("CloudflareImages", isDirectory: true)
        if !fileManager.fileExists(atPath: directory.path) {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }

    /// Images are cheap to regenerate, so old cache entries are removed after
    /// two weeks instead of letting the folder grow forever.
    private func prune() {
        let cutoff = Date().addingTimeInterval(-14 * 24 * 60 * 60)
        guard let files = try? fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else {
            return
        }

        for file in files {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            if let date, date < cutoff {
                try? fileManager.removeItem(at: file)
            }
        }
    }
}
