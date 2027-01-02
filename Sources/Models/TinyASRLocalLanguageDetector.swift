import Foundation
#if canImport(CTinyASR)
import CTinyASR

/// Native TinyASR's own C language-identification API, bundled in the pinned
/// CTinyASR XCFramework. No speech data leaves the device.
final class TinyASRLocalLanguageDetector: @unchecked Sendable {
    enum Failure: Error { case invalidModel, invalidVAD, detectionFailed }
    private let model: OpaquePointer
    private let languages: [String]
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
        let count = tinylid_num_languages(native)
        guard count > 0, count <= 256 else {
            tinylid_free(native); throw Failure.invalidModel
        }
        let codes = (0..<count).compactMap { index in
            tinylid_language(native, index).flatMap { String(validatingUTF8: $0) }?.lowercased()
        }
        guard codes.count == Int(count), Set(codes).count == codes.count,
              TinyASRAutomaticLanguage.supported.allSatisfy(codes.contains) else {
            tinylid_free(native); throw Failure.invalidModel
        }
        tinylid_set_threads(native, 2)
        self.languages = codes
        self.model = native
    }

    deinit { tinylid_free(model) }

    func detect(_ samples: [Float]) throws -> TinyASRAutomaticLanguage.Observation? {
        guard !samples.isEmpty, samples.count <= TinyASRAutomaticLanguage.maxProbeSamples else { return nil }
        lock.lock(); defer { lock.unlock() }
        // tinylid_detect restricts/redistributes the 79 output classes among
        // candidates, hiding the competing RU/UK probability and the amount of
        // speech in a short PCM window. Use the same native VAD and model but
        // retain raw scores; never translate or fall back to app locale.
        var voiced = [Float](repeating: 0, count: samples.count)
        let speech = samples.withUnsafeBufferPointer { pcm in
            voiced.withUnsafeMutableBufferPointer { output in
                tinylid_speech(model, pcm.baseAddress, pcm.count, output.baseAddress)
            }
        }
        guard speech >= 0, speech <= Int64(samples.count) else { throw Failure.detectionFailed }
        guard speech > 0 else { return nil }
        var probs = [Float](repeating: 0, count: languages.count)
        let status = voiced.withUnsafeBufferPointer { speechPCM in
            probs.withUnsafeMutableBufferPointer { output in
                // Fast mode uses real speech, not a padded 30-second decode.
                tinylid_predict_parallel(model, speechPCM.baseAddress, Int(speech), 16_000, 0, output.baseAddress)
            }
        }
        guard status == 0, probs.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }),
              let globalTop = probs.max() else { throw Failure.detectionFailed }
        let choices = languages.indices
            .filter { TinyASRAutomaticLanguage.supported.contains(languages[$0]) }
            .sorted { probs[$0] == probs[$1] ? $0 < $1 : probs[$0] > probs[$1] }
        guard choices.count == TinyASRAutomaticLanguage.supported.count else { throw Failure.invalidModel }
        let best = choices[0], runner = choices[1]
        let result = TinyASRAutomaticLanguage.Observation(language: languages[best], probability: probs[best],
            runnerUpProbability: probs[runner], globalTopProbability: globalTop, speechSamples: Int(speech))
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
