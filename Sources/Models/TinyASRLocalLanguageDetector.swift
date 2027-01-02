import Foundation
#if canImport(CTinyASR)
import CTinyASR

/// Native TinyASR's own C language-identification API, bundled in the pinned
/// CTinyASR XCFramework. No speech data leaves the device.
final class TinyASRLocalLanguageDetector: @unchecked Sendable {
    enum Failure: Error { case invalidModel, invalidVAD, detectionFailed }
    private let model: OpaquePointer
    private let lock = NSLock()

    init(modelURL: URL, vadURL: URL) throws {
        let bytes = try Data(contentsOf: modelURL, options: .mappedIfSafe)
        let vad = try Data(contentsOf: vadURL, options: .mappedIfSafe)
        guard bytes.count <= 16 * 1024 * 1024, vad.count <= 16 * 1024 * 1024,
              let native = bytes.withUnsafeBytes({ raw in
                  tinylid_load(raw.bindMemory(to: UInt8.self).baseAddress, raw.count)
              }) else { throw Failure.invalidModel }
        let status = vad.withUnsafeBytes { raw in
            tinylid_set_vad(native, raw.bindMemory(to: UInt8.self).baseAddress, raw.count)
        }
        guard status == 0 else {
            tinylid_free(native)
            throw Failure.invalidVAD
        }
        tinylid_set_threads(native, 2)
        self.model = native
    }

    deinit { tinylid_free(model) }

    func detect(_ samples: [Float]) throws -> TinyASRAutomaticLanguage.Observation? {
        guard !samples.isEmpty, samples.count <= TinyASRAutomaticLanguage.windowSamples else { return nil }
        var answer = [CChar](repeating: 0, count: 32)
        var probability: Float = 0
        let candidates = TinyASRAutomaticLanguage.supported.joined(separator: ",")
        lock.lock(); defer { lock.unlock() }
        let status = samples.withUnsafeBufferPointer { pcm in
            candidates.withCString { langs in
                answer.withUnsafeMutableBufferPointer { code in
                    tinylid_detect(model, pcm.baseAddress, pcm.count, langs, code.baseAddress, code.count, &probability)
                }
            }
        }
        guard status >= 0 else { throw Failure.detectionFailed }
        guard status == 1, let code = answer.withUnsafeBufferPointer({ ptr in
            ptr.baseAddress.flatMap { String(validatingUTF8: $0) }
        }) else { return nil }
        let result = TinyASRAutomaticLanguage.Observation(language: code.lowercased(), probability: probability)
        return result.valid ? result : nil
    }
}
#elseif !DEBUG
#error("Opened Chat Release requires the pinned CTinyASR language-identification module.")
#else
/// Debug-only builds without the pinned native module fail closed in Auto.
final class TinyASRLocalLanguageDetector {
    enum Failure: Error { case unavailable }
    init(modelURL: URL, vadURL: URL) throws { throw Failure.unavailable }
    func detect(_ samples: [Float]) throws -> TinyASRAutomaticLanguage.Observation? { throw Failure.unavailable }
}
#endif
