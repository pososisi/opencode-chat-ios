import Foundation
import SwiftUI
import AVFoundation
import UIKit
#if canImport(TinyASR)
import TinyASR
#elseif !DEBUG
#error("Opened Chat Release requires the pinned TinyASR package.")
#endif

enum VoiceMessageLanguage: String, CaseIterable {
    static let storageKey = "opened.voiceMessage.language"
    case automatic = "auto", ru, uk, en

    var code: String { rawValue }

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .automatic
    }
}

struct VoiceMessageDraft {
    let data: Data
    let transcript: String
    let duration: TimeInterval
    let filename: String
    let mimeType = "audio/mp4"
}

/// The microphone is used only while the composer is actively recording. Raw audio
/// goes to one local M4A file and to the local recognizer, never to an STT API.
@MainActor
final class VoiceMessageRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var isStarting = false
    @Published private(set) var isFinishing = false
    @Published private(set) var transcript = ""
    @Published private(set) var transcriptCommitted = ""
    @Published private(set) var transcriptPartial = ""
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var meter: CGFloat = 0
    @Published private(set) var waveformSamples: [CGFloat] = []
    @Published private(set) var problem: String?

    var busy: Bool { isStarting || isRecording || isFinishing }
    var canResume: Bool { isRecording && isPaused && !reachedLimit }
    private static weak var microphoneOwner: VoiceMessageRecorder?
    static var microphoneInUse: Bool { microphoneOwner != nil }
    private var token = UUID()
    private var engine: AVAudioEngine?
    private var hasTap = false
    private var reachedLimit = false
    private var ownsAudioSession = false
    private var capture: VoiceNoteCapture?
    private var clockTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                              object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isStarting || self.isRecording else { return }
                self.cancel()
            }
        })
        #if canImport(TinyASR)
        observers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                              object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.busy else { return }
                DispatchQueue.global(qos: .utility).async { VoiceTinyASRCache.shared.purge() }
            }
        })
        #endif
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                              object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in
                guard let self, self.isStarting || self.isRecording else { return }
                self.cancel()
                self.problem = CatalogLanguage.text("Запись прервана.", "Recording was interrupted.", "Запис перервано.")
            }
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        clockTask?.cancel()
        engine?.stop()
        if hasTap { engine?.inputNode.removeTap(onBus: 0) }
        capture?.cancel()
        if ownsAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func clearProblem() { problem = nil }

    func begin() async {
        guard !busy else { return }
        guard Self.microphoneOwner == nil else {
            problem = CatalogLanguage.text("Микрофон уже занят записью.",
                                           "The microphone is already recording.",
                                           "Мікрофон уже зайнятий записом.")
            return
        }
        Self.microphoneOwner = self
        token = UUID()
        let current = token
        isStarting = true
        problem = nil
        elapsed = 0
        meter = 0
        waveformSamples = []
        clearTranscript()
        isPaused = false
        reachedLimit = false
        let session = AVAudioSession.sharedInstance()
        let permission: Bool
        switch session.recordPermission {
        case .granted: permission = true
        case .denied: permission = false
        case .undetermined:
            permission = await withCheckedContinuation { continuation in
                session.requestRecordPermission { continuation.resume(returning: $0) }
            }
        @unknown default: permission = false
        }
        guard token == current, isStarting else { return }
        guard !Task.isCancelled, UIApplication.shared.applicationState != .background else {
            cancel()
            return
        }
        guard permission else {
            isStarting = false
            Self.microphoneOwner = nil
            problem = CatalogLanguage.text("Разрешите доступ к микрофону в настройках iPhone.",
                                           "Allow microphone access in iPhone Settings.",
                                           "Дозвольте доступ до мікрофона в налаштуваннях iPhone.")
            return
        }
        do {
            NotificationCenter.default.post(name: Notification.Name("openedchat.voice-note.playback.stop"), object: nil)
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
            ownsAudioSession = true
            let engine = AVAudioEngine()
            self.engine = engine
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceNoteError.capture }
            let capture = try VoiceNoteCapture(format: format, language: VoiceMessageLanguage.current.code,
                onTranscript: { [weak self] committed, partial in
                    Task { @MainActor in
                        guard let self, self.token == current, self.busy else { return }
                        self.transcriptCommitted = committed
                        self.transcriptPartial = partial
                        self.transcript = committed + partial
                    }
                }, onLevel: { [weak self] level in
                    Task { @MainActor in
                        guard let self, self.token == current, self.isRecording, !self.isPaused else { return }
                        self.meter = CGFloat(level)
                        // One peak per quarter-second of captured time. Retain
                        // the full clip, not just a recent decorative equalizer.
                        let index = min(1200, max(0, Int(self.elapsed * 4)))
                        while self.waveformSamples.count <= index { self.waveformSamples.append(0) }
                        self.waveformSamples[index] = max(self.waveformSamples[index], CGFloat(level))
                    }
                }, onASRProblem: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.token == current, self.busy else { return }
                        self.problem = Self.recognitionUnavailable
                        self.clearTranscript()
                    }
                }, onCaptureFailure: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.token == current, self.isRecording || self.isStarting else { return }
                        self.cancel()
                        self.problem = CatalogLanguage.text("Запись не удалась. Попробуйте ещё раз.",
                                                            "Recording failed. Please try again.",
                                                            "Не вдалося записати. Спробуйте ще раз.")
                    }
                }, onLimit: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.token == current, self.isRecording else { return }
                        // Keep the captured clip available to the user's send or cancel action.
                        self.stopMicrophone()
                        self.reachedLimit = true
                        self.isPaused = true
                        self.elapsed = VoiceNoteCapture.maximumDuration
                        self.meter = 0
                        self.problem = CatalogLanguage.text("Достигнут лимит записи — 5 минут.",
                                                            "Recording limit reached — 5 minutes.",
                                                            "Досягнуто ліміту запису — 5 хвилин.")
                    }
                })
            self.capture = capture
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
                capture.enqueue(buffer)
            }
            hasTap = true
            engine.prepare()
            try engine.start()
            isStarting = false
            isRecording = true
            startClock()
        } catch {
            cancel()
            problem = CatalogLanguage.text("Не удалось начать запись.", "Couldn't start recording.", "Не вдалося почати запис.")
        }
    }

    private func startClock() {
        clockTask?.cancel()
        let current = token
        let start = ProcessInfo.processInfo.systemUptime
        let offset = elapsed
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self, self.token == current,
                      self.isRecording, !self.isPaused else { break }
                self.elapsed = min(VoiceNoteCapture.maximumDuration,
                                   offset + ProcessInfo.processInfo.systemUptime - start)
            }
        }
    }

    func pause() {
        guard isRecording, !isPaused, let engine else { return }
        isPaused = true
        engine.pause()
        clockTask?.cancel()
        clockTask = nil
        meter = 0
    }

    func resume() {
        guard isRecording, isPaused, !reachedLimit, let engine,
              UIApplication.shared.applicationState == .active else { return }
        do {
            try engine.start()
            isPaused = false
            startClock()
        } catch {
            cancel()
            problem = CatalogLanguage.text("Не удалось продолжить запись.",
                                           "Couldn't resume recording.",
                                           "Не вдалося продовжити запис.")
        }
    }

    func finish() async -> VoiceMessageDraft? {
        guard isRecording, let capture else {
            if isStarting { cancel() }
            return nil
        }
        let current = token
        isRecording = false
        isPaused = false
        isFinishing = true
        stopMicrophone()
        if Self.microphoneOwner === self { Self.microphoneOwner = nil }
        meter = 0
        let result = await capture.finish()
        guard token == current else { return nil }
        self.capture = nil
        isFinishing = false
        if Task.isCancelled {
            cancel()
            return nil
        }
        guard let result else {
            problem = CatalogLanguage.text("Запись слишком короткая или не сохранилась.",
                                           "Recording was too short or couldn't be saved.",
                                           "Запис занадто короткий або не збережений.")
            clearTranscript()
            return nil
        }
        transcriptCommitted = result.transcript
        transcriptPartial = ""
        transcript = result.transcript
        elapsed = result.duration
        if result.transcript.isEmpty {
            problem = Self.recognitionUnavailable
        } else {
            problem = nil
        }
        return result
    }

    func cancel() {
        token = UUID()
        stopMicrophone()
        capture?.cancel()
        capture = nil
        isStarting = false
        isRecording = false
        isPaused = false
        isFinishing = false
        reachedLimit = false
        meter = 0
        elapsed = 0
        waveformSamples = []
        clearTranscript()
        problem = nil
        if Self.microphoneOwner === self { Self.microphoneOwner = nil }
    }

    private func clearTranscript() {
        transcript = ""
        transcriptCommitted = ""
        transcriptPartial = ""
    }

    private func stopMicrophone() {
        clockTask?.cancel()
        clockTask = nil
        engine?.stop()
        if hasTap { engine?.inputNode.removeTap(onBus: 0); hasTap = false }
        engine = nil
        if ownsAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsAudioSession = false
        }
    }

    private static var recognitionUnavailable: String {
        CatalogLanguage.text("TinyASR не смог распознать речь. Можно отправить аудио.",
                             "TinyASR couldn't transcribe the speech. You can send the audio.",
                             "TinyASR не розпізнав мовлення. Можна надіслати аудіо.")
    }
}

private enum VoiceNoteError: Error { case capture, modelMissing }

/// Capture work is serialized on a background queue. The tap never does disk
/// I/O or inference; it hands off a private copy through a bounded queue.
/// Recognition has its own queue so a slow ASR model doesn't drop recorded audio.
private final class VoiceNoteCapture: @unchecked Sendable {
    static let maximumDuration: TimeInterval = 300
    private static let sampleRate = 16_000.0
    private static let maximumFrames = Int(sampleRate * maximumDuration)
    private let queue = DispatchQueue(label: "opened.voice.capture", qos: .userInitiated)
    private let gate = NSLock()
    private let slots = DispatchSemaphore(value: 24)
    private var accepting = true
    private var cancelled = false
    private var failed = false
    private var frameCount = 0
    private var file: AVAudioFile?
    private let converter: AVAudioConverter
    private let pcm: AVAudioFormat
    private let url: URL
    private let recognition: VoiceNoteRecognition
    private let onLevel: (Float) -> Void
    private let onCaptureFailure: () -> Void
    private let onLimit: () -> Void

    init(format: AVAudioFormat, language: String,
         onTranscript: @escaping (String, String) -> Void, onLevel: @escaping (Float) -> Void,
         onASRProblem: @escaping () -> Void, onCaptureFailure: @escaping () -> Void,
         onLimit: @escaping () -> Void) throws {
        let id = UUID().uuidString.lowercased()
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(id).m4a")
        url = fileURL
        guard let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate,
                                      channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: pcm) else { throw VoiceNoteError.capture }
        self.pcm = pcm
        self.converter = converter
        self.onLevel = onLevel
        self.onCaptureFailure = onCaptureFailure
        self.onLimit = onLimit
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        do {
            self.file = try AVAudioFile(forWriting: fileURL, settings: settings,
                                        commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            throw error
        }
        self.recognition = VoiceNoteRecognition(language: language, onTranscript: onTranscript, onProblem: onASRProblem)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func enqueue(_ source: AVAudioPCMBuffer) {
        gate.lock()
        guard accepting else { gate.unlock(); return }
        guard slots.wait(timeout: .now()) == .success else {
            accepting = false
            queue.async { [self] in fail() }
            gate.unlock()
            return
        }
        if source.frameLength == 0 {
            slots.signal()
            gate.unlock()
            return
        }
        guard let copy = Self.copy(source) else {
            accepting = false
            slots.signal()
            queue.async { [self] in fail() }
            gate.unlock()
            return
        }
        queue.async { [self] in
            defer { slots.signal() }
            guard !failed, !isCancelled else { return }
            do { try convert(copy) }
            catch { fail() }
        }
        gate.unlock()
    }

    private static func copy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard source.frameLength > 0, let buffer = AVAudioPCMBuffer(pcmFormat: source.format,
                                                                     frameCapacity: source.frameLength) else { return nil }
        buffer.frameLength = source.frameLength
        let from = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let to = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        guard from.count == to.count else { return nil }
        for index in from.indices {
            let bytes = Int(from[index].mDataByteSize)
            guard bytes <= Int(to[index].mDataByteSize),
                  let src = from[index].mData, let dst = to[index].mData else { return nil }
            memcpy(dst, src, bytes)
        }
        return buffer
    }

    private var isCancelled: Bool {
        gate.lock(); defer { gate.unlock() }
        return cancelled
    }

    private func fail() {
        guard !failed else { return }
        failed = true
        gate.lock()
        accepting = false
        gate.unlock()
        recognition.cancel()
        onCaptureFailure()
    }

    private func convert(_ input: AVAudioPCMBuffer) throws {
        let outputCapacity = AVAudioFrameCount(ceil(Double(input.frameLength) * Self.sampleRate / input.format.sampleRate)) + 128
        guard let output = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: outputCapacity) else { throw VoiceNoteError.capture }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return input
        }
        if status == .error { if let error { throw error }; throw VoiceNoteError.capture }
        try append(output)
    }

    private func flush() throws {
        guard frameCount < Self.maximumFrames else { return }
        // Drain any delayed sample-rate converter output after the tap has been stopped.
        for _ in 0..<8 {
            guard let output = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 4096) else { throw VoiceNoteError.capture }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                state.pointee = .endOfStream
                return nil
            }
            if status == .error { if let error { throw error }; throw VoiceNoteError.capture }
            try append(output)
            if status == .endOfStream || output.frameLength == 0 { break }
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) throws {
        let remaining = Self.maximumFrames - frameCount
        guard remaining > 0, buffer.frameLength > 0, let channel = buffer.floatChannelData?.pointee else { return }
        if Int(buffer.frameLength) > remaining { buffer.frameLength = AVAudioFrameCount(remaining) }
        let count = Int(buffer.frameLength)
        // Guard numerical edge cases before AAC and TinyASR; no out-of-range or NaN samples.
        for i in 0..<count { channel[i] = channel[i].isFinite ? max(-1, min(1, channel[i])) : 0 }
        guard let file else { throw VoiceNoteError.capture }
        try file.write(from: buffer)
        frameCount += count
        let samples = Array(UnsafeBufferPointer(start: channel, count: count))
        let energy = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(count)
        let peak = max(0, min(1, (10 * log10(max(energy, 0.000_000_01)) + 55) / 55))
        onLevel(peak)
        recognition.append(samples)
        if frameCount >= Self.maximumFrames {
            gate.lock()
            let notify = accepting
            accepting = false
            gate.unlock()
            if notify { onLimit() }
        }
    }

    func finish() async -> VoiceMessageDraft? {
        await withCheckedContinuation { continuation in
            gate.lock()
            accepting = false
            queue.async { [self] in
                guard !failed, !isCancelled else {
                    file = nil
                    recognition.cancel()
                    try? FileManager.default.removeItem(at: url)
                    continuation.resume(returning: nil)
                    return
                }
                do { try flush() } catch { failed = true }
                file = nil // closes the MPEG4 container before read / final recognition
                let duration = Double(frameCount) / Self.sampleRate
                guard !failed, duration >= 0.2,
                      let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                      size > 0, size <= 5 * 1024 * 1024,
                      let data = try? Data(contentsOf: url) else {
                    recognition.cancel()
                    try? FileManager.default.removeItem(at: url)
                    continuation.resume(returning: nil)
                    return
                }
                recognition.finish(fileURL: url) { [self] text in
                    defer { try? FileManager.default.removeItem(at: url) }
                    guard !isCancelled else { continuation.resume(returning: nil); return }
                    continuation.resume(returning: VoiceMessageDraft(data: data, transcript: text,
                                                                     duration: duration, filename: url.lastPathComponent))
                }
            }
            gate.unlock()
        }
    }

    func cancel() {
        gate.lock()
        accepting = false
        cancelled = true
        gate.unlock()
        recognition.cancel()
        // Do not delete a file under a concurrent file-recognizer read: cancel
        // first, then remove after the capture queue no longer writes it.
        queue.async { [self] in
            file = nil
            recognition.cleanup(fileURL: url)
        }
    }
}

#if canImport(TinyASR)
/// Single cached model (not one model per tick/recording) and a separate live
/// session for each note. Model load and all inference happen off main.
private final class VoiceTinyASRCache: @unchecked Sendable {
    static let shared = VoiceTinyASRCache()
    private let lock = NSLock()
    private var model: TinyASR.Model?
    private var languageDetector: TinyASRLocalLanguageDetector?

    func purge() {
        lock.lock(); defer { lock.unlock() }
        model = nil
        languageDetector = nil
    }

    func loadedLanguageDetector() throws -> TinyASRLocalLanguageDetector {
        lock.lock(); defer { lock.unlock() }
        if let languageDetector { return languageDetector }
        func resource(_ name: String, _ ext: String) -> URL? {
            Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "TinyASRModels")
            ?? Bundle.main.url(forResource: name, withExtension: ext)
        }
        guard let lid = resource("tinylid", "bin"), let vad = resource("silero_vad", "onnx") else {
            throw VoiceNoteError.modelMissing
        }
        let loaded = try TinyASRLocalLanguageDetector(modelURL: lid, vadURL: vad)
        self.languageDetector = loaded
        return loaded
    }

    func loadedModel() throws -> TinyASR.Model {
        lock.lock(); defer { lock.unlock() }
        if let model { return model }
        func resource(_ name: String, _ ext: String) -> URL? {
            Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "TinyASRModels")
            ?? Bundle.main.url(forResource: name, withExtension: ext)
        }
        guard let asr = resource("en-ru-uk", "tzf"), let vad = resource("silero_vad", "onnx") else {
            throw VoiceNoteError.modelMissing
        }
        let model = try TinyASR.Model(asrURL: asr, vadURL: vad, threads: 2)
        // The bundled multilingual model must actually expose all the exact
        // recognizer codes we route; never silently substitute another language.
        guard Set(TinyASRAutomaticLanguage.supported).isSubset(of: Set(model.languages.map { $0.lowercased() })) else {
            throw VoiceNoteError.modelMissing
        }
        self.model = model
        return model
    }
}
#endif

private final class VoiceNoteRecognition: @unchecked Sendable {
    private let queue = DispatchQueue(label: "opened.voice.tinyasr", qos: .userInitiated)
    private let gate = NSLock()
    private let slots = DispatchSemaphore(value: 80) // <= ~1.3 MiB copied float PCM
    private var cancelled = false
    private var overflow = false
    private let language: String
    private let onTranscript: (String, String) -> Void
    private let onProblem: () -> Void
    #if canImport(TinyASR)
    private var model: TinyASR.Model?
    private var recognizer: TinyASR.StreamingRecognizer?
    private var languageDetector: TinyASRLocalLanguageDetector?
    private var languageRouter = TinyASRAutomaticLanguage()
    private var recognizedLanguage: String?
    private var priorCommitted: [TinyASR.Word] = []
    private var committed: [TinyASR.Word] = []
    private var partial: [TinyASR.Word] = []
    #endif
    private var failed = false
    private var reported = false
    private var lastPublish = ""
    private var lastCommitted = ""
    private var lastPublishTime: TimeInterval = 0

    init(language: String, onTranscript: @escaping (String, String) -> Void, onProblem: @escaping () -> Void) {
        self.language = language
        self.onTranscript = onTranscript
        self.onProblem = onProblem
        queue.async { [self] in
            guard !isCancelled else { return }
            #if canImport(TinyASR)
            do {
                let model = try VoiceTinyASRCache.shared.loadedModel()
                guard !isCancelled else { return }
                self.model = model
                if language == VoiceMessageLanguage.automatic.rawValue {
                    languageDetector = try VoiceTinyASRCache.shared.loadedLanguageDetector()
                } else {
                    recognizer = try model.makeStreamingRecognizer(language: language)
                    recognizedLanguage = language
                }
            } catch {
                failed = true
                reportProblem()
            }
            #else
            failed = true
            reportProblem()
            #endif
        }
    }

    private var isCancelled: Bool {
        gate.lock(); defer { gate.unlock() }
        return cancelled
    }

    private var didOverflow: Bool {
        gate.lock(); defer { gate.unlock() }
        return overflow
    }

    private func reportProblem() {
        if !reported, !isCancelled { reported = true; onProblem() }
    }

    func append(_ samples: [Float]) {
        gate.lock()
        guard !cancelled, !overflow else { gate.unlock(); return }
        guard slots.wait(timeout: .now()) == .success else {
            overflow = true
            gate.unlock()
            return
        }
        queue.async { [self] in
            defer { slots.signal() }
            guard !failed, !isCancelled, !didOverflow else { return }
            #if canImport(TinyASR)
            do {
                if language == VoiceMessageLanguage.automatic.rawValue {
                    guard let languageDetector else { throw VoiceNoteError.modelMissing }
                    let segments = try languageRouter.append(samples, detect: languageDetector.detect)
                    try feedAutomatic(segments)
                } else {
                    guard let recognizer else { return }
                    consume(try recognizer.push(samples))
                }
            } catch {
                failed = true
                reportProblem()
            }
            #endif
        }
        gate.unlock()
    }

    #if canImport(TinyASR)
    private func feedAutomatic(_ segments: [TinyASRAutomaticLanguage.Segment]) throws {
        guard let model else { throw VoiceNoteError.modelMissing }
        for segment in segments {
            guard !isCancelled else { return }
            if recognizedLanguage != segment.language {
                if let recognizer {
                    consume(try recognizer.finish())
                    priorCommitted += committed
                    committed = []; partial = []
                }
                recognizer = try model.makeStreamingRecognizer(language: segment.language)
                recognizedLanguage = segment.language
            }
            if let recognizer { consume(try recognizer.push(segment.samples)) }
        }
    }

    private func consume(_ events: [TinyASR.RecognitionEvent], final: Bool = false) {
        for event in events {
            switch event.type {
            case "commit":
                committed += event.words ?? []
                partial = []
            case "replace":
                committed = event.words ?? []
                partial = []
            case "partial":
                partial = (event.open ?? []) + (event.tail ?? [])
            default: break
            }
        }
        let stable = TinyASR.Word.render(priorCommitted + committed)
        let text = TinyASR.Word.render(priorCommitted + committed + (final ? [] : partial))
        let now = ProcessInfo.processInfo.systemUptime
        if (text != lastPublish || stable != lastCommitted) &&
            (final || now - lastPublishTime >= 0.12) && !isCancelled {
            lastPublish = text
            lastCommitted = stable
            lastPublishTime = now
            onTranscript(stable, String(text.dropFirst(stable.count)))
        }
    }
    #endif

    func finish(fileURL: URL, completion: @escaping (String) -> Void) {
        queue.async { [self] in
            guard !isCancelled else { completion(""); return }
            var final = ""
            #if canImport(TinyASR)
            do {
                if !failed, !didOverflow {
                    if language == VoiceMessageLanguage.automatic.rawValue {
                        guard let languageDetector else { throw VoiceNoteError.modelMissing }
                        let segments = try languageRouter.finish(detect: languageDetector.detect)
                        try feedAutomatic(segments)
                    }
                    if let recognizer { consume(try recognizer.finish(), final: true) }
                    final = TinyASR.Word.render(priorCommitted + committed)
                } else if let model, !isCancelled {
                    // Live inference can fall behind on slow devices; recover a
                    // complete transcript from the local file, not a partial guess.
                    final = try recoverTranscript(model: model, fileURL: fileURL)
                }
            } catch {
                if let model, !isCancelled,
                   let recovered = try? recoverTranscript(model: model, fileURL: fileURL) {
                    final = recovered
                } else { reportProblem() }
            }
            recognizer = nil
            model = nil
            languageDetector = nil
            languageRouter = TinyASRAutomaticLanguage()
            recognizedLanguage = nil
            priorCommitted = []
            committed = []
            partial = []
            #endif
            final = final.trimmingCharacters(in: .whitespacesAndNewlines)
            completion(isCancelled ? "" : final)
        }
    }

    #if canImport(TinyASR)
    /// The recorded container is already 16 kHz mono AAC. Re-read it in
    /// bounded decoded PCM chunks so cancellation can interrupt final recovery
    /// instead of waiting for an entire multi-minute file transcription.
    private func recoverTranscript(model: TinyASR.Model, fileURL: URL) throws -> String {
        let file = try AVAudioFile(forReading: fileURL, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard format.channelCount == 1, format.sampleRate == 16_000,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
            throw VoiceNoteError.capture
        }
        let automatic = language == VoiceMessageLanguage.automatic.rawValue
        let detector = automatic ? try VoiceTinyASRCache.shared.loadedLanguageDetector() : nil
        var router = TinyASRAutomaticLanguage()
        var currentLanguage: String? = automatic ? nil : language
        var fileRecognizer = automatic ? nil : try model.makeFileRecognizer(language: language)
        var words: [TinyASR.Word] = []
        func feed(_ segments: [TinyASRAutomaticLanguage.Segment]) throws {
            for segment in segments {
                guard !isCancelled else { return }
                if currentLanguage != segment.language {
                    if let fileRecognizer { words += try fileRecognizer.finish() }
                    fileRecognizer = try model.makeFileRecognizer(language: segment.language)
                    currentLanguage = segment.language
                }
                if let fileRecognizer { words += try fileRecognizer.push(segment.samples) }
            }
        }
        while file.framePosition < file.length {
            guard !isCancelled else { return "" }
            buffer.frameLength = 0
            try file.read(into: buffer, frameCount: AVAudioFrameCount(min(4096, file.length - file.framePosition)))
            guard buffer.frameLength > 0, let channel = buffer.floatChannelData?.pointee else { break }
            let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)).map {
                $0.isFinite ? max(-1, min(1, $0)) : 0
            }
            if let detector {
                try feed(router.append(samples, detect: detector.detect))
            } else if let fileRecognizer {
                words += try fileRecognizer.push(samples)
            }
        }
        guard !isCancelled else { return "" }
        if let detector { try feed(router.finish(detect: detector.detect)) }
        guard !isCancelled else { return "" }
        if let fileRecognizer { words += try fileRecognizer.finish() }
        return TinyASR.Word.render(words)
    }
    #endif

    func cleanup(fileURL: URL) {
        // Serialized behind any in-flight final file recognition.
        queue.async { try? FileManager.default.removeItem(at: fileURL) }
    }

    func cancel() {
        gate.lock()
        cancelled = true
        gate.unlock()
        #if canImport(TinyASR)
        queue.async { [self] in
            recognizer = nil
            model = nil
            languageDetector = nil
            languageRouter = TinyASRAutomaticLanguage()
            recognizedLanguage = nil
            priorCommitted = []
            committed = []
            partial = []
        }
        #endif
    }
}
