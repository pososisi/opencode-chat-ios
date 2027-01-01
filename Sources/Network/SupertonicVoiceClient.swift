import Foundation
import CryptoKit
#if canImport(Supertonic)
import Supertonic
#elseif !DEBUG
#error("Opened Chat Release requires the pinned Supertonic package.")
#endif

/// Model data is an explicit, independent installation. Never invoke the
/// SDK's network-enabled load()/download() APIs from the speech path.
enum SupertonicVoiceClient {
    static let voiceStorageKey = "opened.supertonic.voice"
    static let speedStorageKey = "opened.supertonic.speed"
    static let voices = ["F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"]
    static let revision = "aafc6e32416a594460b32413efc49d7fe4ce6d46"
    static let totalBytes = Int64(SupertonicModelManifest.files.reduce(0) { $0 + $1.size })
    static let licenseURL = URL(string: "https://huggingface.co/supertone-oss-archive/supertonic-3/blob/\(revision)/LICENSE")!
    private static let coordinator = SupertonicCoordinator()

    static var selectedVoice: String {
        let stored = UserDefaults.standard.string(forKey: voiceStorageKey) ?? "F1"
        return voices.contains(stored) ? stored : "F1"
    }

    static var isInstalled: Bool {
        #if canImport(Supertonic)
        SupertonicModelManifest.isComplete
        #else
        false
        #endif
    }

    static var supported: Bool {
        #if canImport(Supertonic)
        true
        #else
        false
        #endif
    }

    static var downloadedBytes: Int64 {
        SupertonicModelManifest.downloadedBytes
    }

    static func supports(language: String) -> Bool {
        #if canImport(Supertonic)
        SynthesisLanguage(languageCode: language) != nil
        #else
        false
        #endif
    }

    static func install(progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try await coordinator.install(progress: progress)
    }

    static func remove() async throws {
        try await coordinator.remove()
    }

    static func synthesize(text: String, voice: String? = nil, language: String? = nil) async throws -> Data {
        guard isInstalled else { throw SupertonicVoiceError.notInstalled }
        let rawSpeed = UserDefaults.standard.object(forKey: speedStorageKey) == nil
            ? 1.05 : UserDefaults.standard.double(forKey: speedStorageKey)
        let speed = rawSpeed.isFinite ? Float(max(0.75, min(1.4, rawSpeed))) : 1.05
        return try await coordinator.synthesize(text: text, voice: voice ?? selectedVoice,
                                               language: language ?? AppLanguage.current.code, speed: speed)
    }
}

private enum SupertonicVoiceError: LocalizedError {
    case unavailable, notInstalled, busy, integrity, download, storage, textTooLong, unsupportedLanguage, unsupportedVoice

    var errorDescription: String? {
        switch self {
        case .unavailable: return CatalogLanguage.text("Supertonic недоступен в этой сборке.", "Supertonic is unavailable in this build.", "Supertonic недоступний у цій збірці.")
        case .notInstalled: return CatalogLanguage.text("Сначала скачайте модель Supertonic.", "Download the Supertonic model first.", "Спочатку завантажте модель Supertonic.")
        case .busy: return CatalogLanguage.text("Дождитесь завершения текущей операции Supertonic.", "Wait for the current Supertonic operation to finish.", "Дочекайтеся завершення поточної операції Supertonic.")
        case .integrity: return CatalogLanguage.text("Не удалось проверить подлинность файлов модели. Повторите установку.", "Model integrity check failed. Reinstall it.", "Не вдалося перевірити цілісність файлів моделі. Повторіть встановлення.")
        case .download: return CatalogLanguage.text("Не удалось скачать модель. Проверьте сеть и повторите.", "Couldn't download the model. Check your network and retry.", "Не вдалося завантажити модель. Перевірте мережу та повторіть.")
        case .storage: return CatalogLanguage.text("Недостаточно свободного места для модели.", "Not enough free storage for the model.", "Недостатньо вільного місця для моделі.")
        case .textTooLong: return CatalogLanguage.text("Слишком длинный текст для локального озвучивания (до 4000 символов).", "Text is too long for one local synthesis (up to 4,000 characters).", "Занадто довгий текст для локального озвучення (до 4000 символів).")
        case .unsupportedLanguage: return CatalogLanguage.text("Этот язык не поддерживается Supertonic.", "This language is not supported by Supertonic.", "Ця мова не підтримується Supertonic.")
        case .unsupportedVoice: return CatalogLanguage.text("Этот голос не поддерживается Supertonic.", "This voice is not supported by Supertonic.", "Цей голос не підтримується Supertonic.")
        }
    }
}

private struct SupertonicModelFile: Sendable {
    let path: String
    let size: Int
    let sha256: String

    var url: URL {
        let endpoint = path.hasSuffix(".onnx") ? "resolve" : "raw"
        return URL(string: "https://huggingface.co/supertone-oss-archive/supertonic-3/\(endpoint)/\(SupertonicVoiceClient.revision)/\(path)")!
    }

    func hasSize(in directory: URL) -> Bool {
        let url = directory.appendingPathComponent(path)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return false }
        return values.fileSize == size
    }

    func verify(in directory: URL, cancelled: () -> Bool = { false }) throws -> Bool {
        guard hasSize(in: directory) else { return false }
        let handle = try FileHandle(forReadingFrom: directory.appendingPathComponent(path))
        defer { try? handle.close() }
        var hash = SHA256()
        var received = 0
        while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            guard !cancelled() else { throw CancellationError() }
            received += bytes.count
            if received > size { return false }
            hash.update(data: bytes)
        }
        return received == size && hash.finalize().map { String(format: "%02x", $0) }.joined() == sha256
    }
}

private enum SupertonicModelManifest {
    // LFS SHA-256 OIDs from the exact model revision; non-LFS blobs downloaded
    // and checked against that revision's Git blob OIDs before hashing SHA-256.
    static let files: [SupertonicModelFile] = [
        .init(path: "LICENSE", size: 15007, sha256: "0d944a9110fed9a9602d60e0423a272903e7bd21ab060490774efc77c2275e9f"),
        .init(path: "onnx/duration_predictor.onnx", size: 3700147, sha256: "c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db"),
        .init(path: "onnx/text_encoder.onnx", size: 36416150, sha256: "c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff"),
        .init(path: "onnx/tts.json", size: 8253, sha256: "42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
        .init(path: "onnx/unicode_indexer.json", size: 277676, sha256: "9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f"),
        .init(path: "onnx/vector_estimator.onnx", size: 256534781, sha256: "883ac868ea0275ef0e991524dc64f16b3c0376efd7c320af6b53f5b780d7c61c"),
        .init(path: "onnx/vocoder.onnx", size: 101424195, sha256: "085de76dd8e8d5836d6ca66826601f615939218f90e519f70ee8a36ed2a4c4ba"),
        .init(path: "voice_styles/F1.json", size: 292046, sha256: "bbdec6ee00231c2c742ad05483df5334cab3b52fda3ba38e6a07059c4563dbc2"),
        .init(path: "voice_styles/F2.json", size: 292423, sha256: "7c722c6a72707b1a77f035d67f0d1351ba187738e06f7683e8c72b1df3477fc6"),
        .init(path: "voice_styles/F3.json", size: 290794, sha256: "12f6ef2573baa2defa1128069cb59f203e3ab67c92af77b42df8a0e3a2f7c6ab"),
        .init(path: "voice_styles/F4.json", size: 291808, sha256: "c2fa764c1225a76dfc3e2c73e8aa4f70d9ee48793860eb34c295fff01c2e032b"),
        .init(path: "voice_styles/F5.json", size: 291479, sha256: "45966e73316415626cf41a7d1c6f3b4c70dbc1ba2bee5c1978ef0ce33244fc8d"),
        .init(path: "voice_styles/M1.json", size: 291748, sha256: "e35604687f5d23694b8e91593a93eec0e4eca6c0b02bb8ed69139ab2ea6b0a5b"),
        .init(path: "voice_styles/M2.json", size: 292055, sha256: "b76cbf62bac707c710cf0ae5aba5e31eea1a6339a9734bfae33ab98499534a50"),
        .init(path: "voice_styles/M3.json", size: 290198, sha256: "ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b"),
        .init(path: "voice_styles/M4.json", size: 291522, sha256: "ca8eefad4fcd989c9379032ff3e50738adc547eeb5e221b82593a6d7b3bac303"),
        .init(path: "voice_styles/M5.json", size: 291469, sha256: "dd22b92740314321f8ae11c5e87f8dd60d060f15dd3a632b5adf77f471f77af2"),
    ]

    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("OpenedChat-Supertonic3", isDirectory: true)
    }
    static var directory: URL { root.appendingPathComponent(SupertonicVoiceClient.revision, isDirectory: true) }
    static var partial: URL { root.appendingPathComponent("partial-" + SupertonicVoiceClient.revision, isDirectory: true) }
    static let markerName = ".verified-sha256-v1"

    private static var markerData: Data {
        Data((SupertonicVoiceClient.revision + "\n" + files.map { "\($0.sha256) \($0.size) \($0.path)" }.joined(separator: "\n")).utf8)
    }

    static var isComplete: Bool {
        let markerURL = directory.appendingPathComponent(markerName)
        let expected = markerData
        guard let values = try? markerURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              values.fileSize == expected.count, values.isRegularFile == true, values.isSymbolicLink != true,
              let marker = try? Data(contentsOf: markerURL), marker == expected else { return false }
        return files.allSatisfy { $0.hasSize(in: directory) }
    }

    static var downloadedBytes: Int64 {
        if isComplete { return SupertonicVoiceClient.totalBytes }
        return Int64(files.filter { $0.hasSize(in: partial) }.reduce(0) { $0 + $1.size })
    }

    static func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var folder = root
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
    }

    static func promote() throws {
        guard files.allSatisfy({ $0.hasSize(in: partial) }) else { throw SupertonicVoiceError.integrity }
        try markerData.write(to: partial.appendingPathComponent(markerName), options: .atomic)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.moveItem(at: partial, to: directory)
    }
}

/// Single-flight installer + serialized model lifecycle. The large model is
/// verified again before opening ONNX sessions, then retained briefly for replies.
private actor SupertonicCoordinator {
    private var installing = false
    private var activeCount = 0
    private var eviction: Task<Void, Never>?
    #if canImport(Supertonic)
    private var engine: Supertonic?
    #endif

    func install(progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        guard SupertonicVoiceClient.supported else { throw SupertonicVoiceError.unavailable }
        guard !installing, activeCount == 0 else { throw SupertonicVoiceError.busy }
        guard !SupertonicVoiceClient.isInstalled else {
            progress(SupertonicVoiceClient.totalBytes, SupertonicVoiceClient.totalBytes)
            return
        }
        installing = true
        defer { installing = false }
        #if canImport(Supertonic)
        engine = nil
        #endif
        eviction?.cancel()
        try SupertonicModelManifest.prepare()
        if let values = try? SupertonicModelManifest.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage,
           capacity < SupertonicVoiceClient.totalBytes - SupertonicModelManifest.downloadedBytes + 24 * 1024 * 1024 {
            throw SupertonicVoiceError.storage
        }
        var completed: Int64 = 0
        let total = SupertonicVoiceClient.totalBytes
        for file in SupertonicModelManifest.files {
            try Task.checkCancellation()
            if (try? file.verify(in: SupertonicModelManifest.partial, cancelled: { Task.isCancelled })) != true {
                try Task.checkCancellation()
                let destination = SupertonicModelManifest.partial.appendingPathComponent(file.path)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                let alreadyCompleted = completed
                let downloader = SupertonicFileDownloader(file: file, destination: destination) { bytes in
                    progress(alreadyCompleted + bytes, total)
                }
                try await downloader.run()
                guard try file.verify(in: SupertonicModelManifest.partial, cancelled: { Task.isCancelled }) else {
                    try? FileManager.default.removeItem(at: destination)
                    throw SupertonicVoiceError.integrity
                }
            }
            completed += Int64(file.size)
            progress(completed, total)
        }
        try Task.checkCancellation()
        try SupertonicModelManifest.promote()
        progress(total, total)
    }

    func remove() throws {
        guard !installing, activeCount == 0 else { throw SupertonicVoiceError.busy }
        eviction?.cancel()
        #if canImport(Supertonic)
        engine = nil
        #endif
        if FileManager.default.fileExists(atPath: SupertonicModelManifest.root.path) {
            try FileManager.default.removeItem(at: SupertonicModelManifest.root)
        }
    }

    func synthesize(text: String, voice: String, language: String, speed: Float) async throws -> Data {
        #if canImport(Supertonic)
        guard !installing else { throw SupertonicVoiceError.busy }
        guard SupertonicModelManifest.isComplete else { throw SupertonicVoiceError.notInstalled }
        let spoken = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty, spoken.unicodeScalars.count <= 4_000, spoken.utf8.count <= 16_000 else {
            throw SupertonicVoiceError.textTooLong
        }
        guard let selectedLanguage = SynthesisLanguage(languageCode: language) else { throw SupertonicVoiceError.unsupportedLanguage }
        guard let selectedVoice = Voice(rawValue: voice) else { throw SupertonicVoiceError.unsupportedVoice }
        try Task.checkCancellation()
        activeCount += 1
        eviction?.cancel()
        defer {
            activeCount -= 1
            if activeCount == 0 { scheduleEviction() }
        }
        if engine == nil {
            for file in SupertonicModelManifest.files {
                try Task.checkCancellation()
                guard try file.verify(in: SupertonicModelManifest.directory, cancelled: { Task.isCancelled }) else {
                    try? FileManager.default.removeItem(at: SupertonicModelManifest.directory.appendingPathComponent(SupertonicModelManifest.markerName))
                    throw SupertonicVoiceError.integrity
                }
            }
            guard ModelAssets.revision == SupertonicVoiceClient.revision else { throw SupertonicVoiceError.integrity }
            // Offline initializer: does not download or make a network request.
            engine = try Supertonic(assets: ModelAssets(directory: SupertonicModelManifest.directory), threads: 2)
        }
        guard let engine else { throw SupertonicVoiceError.unavailable }
        let audio = try await engine.synthesize(spoken, in: selectedLanguage, with: selectedVoice,
                                                options: SynthesisOptions(quality: .balanced, speed: speed))
        try Task.checkCancellation()
        guard !audio.samples.isEmpty, audio.samples.count <= 12_000_000 else { throw SupertonicVoiceError.textTooLong }
        return audio.wavData
        #else
        throw SupertonicVoiceError.unavailable
        #endif
    }

    private func scheduleEviction() {
        eviction?.cancel()
        eviction = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.evict()
        }
    }

    private func evict() {
        guard activeCount == 0, !installing else { return }
        #if canImport(Supertonic)
        engine = nil
        #endif
    }
}

/// Disk-backed downloads (the largest file is 256 MB). Only the pinned
/// first-party archive and its known CDN redirect endpoints are accepted.
private final class SupertonicFileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let file: SupertonicModelFile
    private let destination: URL
    private let progress: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    init(file: SupertonicModelFile, destination: URL, progress: @escaping @Sendable (Int64) -> Void) {
        self.file = file
        self.destination = destination
        self.progress = progress
    }

    func run() async throws {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if cancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.continuation = continuation
                let configuration = URLSessionConfiguration.ephemeral
                configuration.httpCookieStorage = nil
                configuration.httpShouldSetCookies = false
                configuration.urlCredentialStorage = nil
                configuration.urlCache = nil
                configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
                configuration.timeoutIntervalForRequest = 60
                configuration.timeoutIntervalForResource = 1800
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                self.session = session
                let task = session.downloadTask(with: file.url)
                self.task = task
                lock.unlock()
                task.resume()
            }
        }, onCancel: { self.cancel() })
    }

    private func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
        // Let the serial delegate finish/cancel before releasing the installer;
        // no old delegate can write into a retry or removal after this returns.
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    private func complete(_ result: Result<Void, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        self.task = nil
        lock.unlock()
        if case .failure = result { session?.invalidateAndCancel() }
        else { session?.finishTasksAndInvalidate() }
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let allowed = ["huggingface.co", "cdn-lfs.huggingface.co", "cdn-lfs-us-1.huggingface.co",
                       "cdn-lfs-eu-1.huggingface.co", "cas-bridge.xethub.hf.co",
                       "us.aws.cdn.hf.co", "eu.aws.cdn.hf.co"]
        guard let url = request.url, url.scheme == "https", let host = url.host?.lowercased(),
              allowed.contains(host), url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, (request.httpMethod ?? "GET") == "GET" else {
            completionHandler(nil)
            return
        }
        var safe = request
        safe.setValue(nil, forHTTPHeaderField: "Authorization")
        safe.setValue(nil, forHTTPHeaderField: "Proxy-Authorization")
        safe.setValue(nil, forHTTPHeaderField: "Cookie")
        completionHandler(safe)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= Int64(file.size) else {
            complete(.failure(SupertonicVoiceError.integrity))
            return
        }
        if !isCancelled { progress(totalBytesWritten) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard !isCancelled else { throw CancellationError() }
            guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200,
                  let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size == file.size else { throw SupertonicVoiceError.download }
            // The downloader's result stays in the partial directory so an
            // interrupted installation never advertises an installed model.
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            guard !isCancelled else { throw CancellationError() }
            complete(.success(()))
        } catch { complete(.failure(error)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { complete(.failure(isCancelled ? CancellationError() : error)) }
        else { complete(.failure(SupertonicVoiceError.download)) }
    }
}
