import AVFoundation
import Foundation

enum VoiceAudioError: LocalizedError {
    case recordingFailed
    case playbackFailed
    case speechFailed
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .recordingFailed:
            return "Не удалось начать запись. Проверьте доступ к микрофону."
        case .playbackFailed:
            return "Не удалось воспроизвести голос агента."
        case .speechFailed:
            return "Не удалось синтезировать речь на устройстве."
        case .exportFailed:
            return "Не удалось подготовить голосовое сообщение для скачивания."
        }
    }
}

final class VoiceAudioEngine: NSObject, ObservableObject {
    @Published private(set) var userLevel: CGFloat = 0
    @Published private(set) var agentLevel: CGFloat = 0
    @Published private(set) var isRecording = false
    @Published private(set) var isPlaying = false

    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var meterTimer: Timer?
    private var recordingURL: URL?
    private var speechSynthesizer: AVSpeechSynthesizer?
    private var speechRenderer: SpeechRenderer?
    private var playbackCompletion: (() -> Void)?

    func requestPermission() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await withCheckedContinuation { continuation in
                session.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }

    func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, .allowBluetooth, .duckOthers]
        )
        try? session.setActive(true)
    }

    func startRecording() throws {
        stopPlayback()
        discardRecording()

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openedchat-voice-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]

        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        recorder.prepareToRecord()

        guard recorder.record() else {
            try? FileManager.default.removeItem(at: url)
            throw VoiceAudioError.recordingFailed
        }

        self.recorder = recorder
        recordingURL = url
        isRecording = true
        userLevel = 0
        startMeters()
    }

    func stopRecording() -> URL? {
        guard let recorder else { return nil }

        recorder.stop()
        recorder.isMeteringEnabled = false
        self.recorder = nil
        isRecording = false
        userLevel = 0
        stopMetersIfIdle()

        let url = recordingURL
        recordingURL = nil
        return url
    }

    func discardRecording() {
        if let url = stopRecording() { try? FileManager.default.removeItem(at: url) }
    }

    func play(data: Data, completion: @escaping () -> Void) throws {
        stopPlayback()

        let player = try AVAudioPlayer(data: data)
        player.isMeteringEnabled = true
        player.delegate = self
        player.prepareToPlay()

        self.player = player
        playbackCompletion = completion
        guard player.play() else {
            self.player = nil
            playbackCompletion = nil
            throw VoiceAudioError.playbackFailed
        }
        isPlaying = true
        agentLevel = 0
        startMeters()
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        isPlaying = false
        agentLevel = 0
        playbackCompletion = nil
        stopMetersIfIdle()
    }

    func stopAll(releaseAudioSession: Bool = true) {
        stopPlayback()
        discardRecording()
        // The write callback need not deliver a terminal buffer when stopped.
        // Cancel the pending continuation as well as the synthesizer.
        speechRenderer?.cancel()
        speechRenderer = nil
        speechSynthesizer?.stopSpeaking(at: .immediate)
        speechSynthesizer = nil
        playbackCompletion = nil
        meterTimer?.invalidate()
        meterTimer = nil
        if releaseAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    @MainActor func synthesizeSystemSpeech(text: String, voice: AVSpeechSynthesisVoice? = nil, rate: Float? = nil) async throws -> Data {
        try Task.checkCancellation()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openedchat-tts-\(UUID().uuidString).caf")
        let synthesizer = AVSpeechSynthesizer()
        speechSynthesizer = synthesizer

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice ?? SystemVoicePreferences.voice(language: SystemVoicePreferences.language(for: text))
        utterance.rate = rate ?? SystemVoicePreferences.rate
        utterance.preUtteranceDelay = 0
        utterance.postUtteranceDelay = 0

        let renderer = SpeechRenderer(url: url)
        speechRenderer = renderer
        defer {
            if speechRenderer === renderer {
                speechRenderer = nil
                speechSynthesizer = nil
            }
            try? FileManager.default.removeItem(at: url)
        }

        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard renderer.begin(continuation) else { return }
                synthesizer.write(utterance) { buffer in
                    renderer.consume(buffer)
                }
            }
        }, onCancel: {
            // The renderer lock releases the continuation exactly once even
            // if the synth never emits a terminal buffer on cancellation.
            renderer.cancel()
            Task { @MainActor in synthesizer.stopSpeaking(at: .immediate) }
        })

        try Task.checkCancellation()
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { throw VoiceAudioError.speechFailed }
        return data
    }

    private func startMeters() {
        meterTimer?.invalidate()

        let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            self?.tickMeters()
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func tickMeters() {
        if let recorder {
            guard recorder.isRecording else {
                isRecording = false
                userLevel = 0
                return
            }
            recorder.updateMeters()
            let level = normalized(recorder.averagePower(forChannel: 0))
            userLevel = userLevel * 0.55 + level * 0.45
        }

        if let player {
            if isPlaying && !player.isPlaying {
                // Some audio-session interruptions stop a player without a
                // normal delegate finish. Resolve once rather than trapping
                // the dialogue in its speaking state.
                completePlayback(player)
                return
            }
            player.updateMeters()
            let level = normalized(player.averagePower(forChannel: 0))
            agentLevel = agentLevel * 0.55 + level * 0.45
        }
    }

    private func stopMetersIfIdle() {
        guard !isRecording, !isPlaying else { return }
        meterTimer?.invalidate()
        meterTimer = nil
        userLevel = 0
        agentLevel = 0
    }

    private func normalized(_ decibels: Float) -> CGFloat {
        guard decibels.isFinite else { return 0 }
        let value = (decibels + 55) / 50
        return CGFloat(max(0, min(1, value)))
    }


}

extension VoiceAudioEngine: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in self?.completePlayback(player) }
    }

    private func completePlayback(_ completedPlayer: AVAudioPlayer) {
        // Both the timer and delegate may report completion. The current
        // player identity makes delivery exactly once, and stopping by hand
        // invalidates the callback before it can restart the microphone.
        guard player === completedPlayer else { return }
        player = nil
        isPlaying = false
        agentLevel = 0
        stopMetersIfIdle()
        let completion = playbackCompletion
        playbackCompletion = nil
        completion?()
    }
}

private final class SpeechRenderer: @unchecked Sendable {
    private let url: URL
    private var file: AVAudioFile?
    private var finished = false
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(url: URL) {
        self.url = url
    }

    func begin(_ value: CheckedContinuation<Void, Error>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { value.resume(throwing: CancellationError()); return false }
        continuation = value
        return true
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        finish(CancellationError())
    }

    func consume(_ buffer: AVAudioBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, let pcm = buffer as? AVAudioPCMBuffer else { return }

        if pcm.frameLength == 0 {
            finish(nil)
            return
        }

        do {
            if file == nil {
                file = try AVAudioFile(
                    forWriting: url,
                    settings: pcm.format.settings
                )
            }
            try file?.write(from: pcm)
        } catch {
            finish(error)
        }
    }

    private func finish(_ error: Error?) {
        guard !finished else { return }
        finished = true
        file = nil

        if let error {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
        continuation = nil
    }
}
