import AVFoundation
import Speech
import SwiftUI

@MainActor
final class CodexDictation: ObservableObject {
    @Published var recording = false
    @Published var problem: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var installed = false
    private var ticket = UUID()

    func start(_ update: @escaping (String) -> Void) {
        problem = nil
        let token = UUID()
        ticket = token
        recording = true
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard self.ticket == token else { return }
                guard status == .authorized else {
                    self.problem = L10n.text("Разрешите распознавание речи в настройках iPhone")
                    self.stop()
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { allowed in
                    DispatchQueue.main.async {
                        guard self.ticket == token else { return }
                        guard allowed else {
                            self.problem = L10n.text("Разрешите доступ к микрофону")
                            self.stop()
                            return
                        }
                        self.begin(token, update)
                    }
                }
            }
        }
    }

    private func begin(_ token: UUID, _ update: @escaping (String) -> Void) {
        guard let recognizer = SFSpeechRecognizer(locale: L10n.locale),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            problem = L10n.text("Локальная диктовка недоступна для выбранного языка. Используйте микрофон клавиатуры.")
            stop()
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.channelCount > 0 && format.sampleRate > 0 else { throw GatewayError(L10n.text("Микрофон недоступен")) }
            let stream = SFSpeechAudioBufferRecognitionRequest()
            stream.requiresOnDeviceRecognition = true
            stream.shouldReportPartialResults = true
            request = stream
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                stream.append(buffer)
            }
            installed = true
            task = recognizer.recognitionTask(with: stream) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self, self.ticket == token else { return }
                    if let result { update(result.bestTranscription.formattedString) }
                    if let error { self.problem = error.localizedDescription }
                    if error != nil || result?.isFinal == true { self.stop() }
                }
            }
            engine.prepare()
            try engine.start()
        } catch {
            problem = error.localizedDescription
            stop()
        }
    }

    func stop() {
        guard recording else { return }
        ticket = UUID()
        engine.stop()
        if installed { engine.inputNode.removeTap(onBus: 0); installed = false }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        recording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
