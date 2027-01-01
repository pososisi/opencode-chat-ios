import Foundation
import Speech

enum OpenAIVoiceClient {
    static let keyName = "opened.voice.openai.apiKey"
    static var hasKey: Bool { !(KeychainStore.read(keyName) ?? "").isEmpty }
    static let voices = ["marin", "cedar", "alloy", "ash", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer", "verse"]
    private static let endpoint = URL(string: "https://api.openai.com/v1")!
    static func transcribe(fileURL: URL) async throws -> String {
        guard let key = KeychainStore.read(keyName), !key.isEmpty else { throw VoiceAudioError.recordingFailed }
        do {
            return try await GroqClient(baseURL: endpoint).transcribe(key: key, model: "gpt-transcribe", fileURL: fileURL)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw GatewayError("OpenAI: не удалось распознать речь. Проверьте ключ и доступ к Audio API.")
        }
    }
    static func speak(text: String, voice: String) async throws -> Data {
        guard let key = KeychainStore.read(keyName), !key.isEmpty else { throw VoiceAudioError.speechFailed }
        do {
            return try await speakRealtime(text: text, voice: voice, key: key)
        } catch {
            throw GatewayError("OpenAI: не удалось озвучить ответ. Проверьте доступ к Audio API.")
        }
    }

    // Buffer a single spoken response; this is not a duplex voice session.
    private static func speakRealtime(text: String, voice: String, key: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?model=gpt-realtime-2.1-mini")!)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 90
        let session = URLSession(configuration: .ephemeral)
        let socket = session.webSocketTask(with: request)
        socket.resume()
        let deadline = Task {
            try? await Task.sleep(nanoseconds: 90_000_000_000)
            if !Task.isCancelled { socket.cancel(with: .goingAway, reason: nil) }
        }
        defer { deadline.cancel(); socket.cancel(with: .normalClosure, reason: nil); session.invalidateAndCancel() }
        func send(_ object: [String: Any]) async throws {
            let data = try JSONSerialization.data(withJSONObject: object)
            try await socket.send(.string(String(decoding: data, as: UTF8.self)))
        }
        func event() async throws -> [String: Any] {
            let message = try await socket.receive()
            let data: Data
            switch message {
            case .string(let value): data = Data(value.utf8)
            case .data(let value): data = value
            @unknown default: throw VoiceAudioError.speechFailed
            }
            guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  value["type"] as? String != "error" else { throw VoiceAudioError.speechFailed }
            return value
        }
        return try await withTaskCancellationHandler(operation: {
            while try await event()["type"] as? String != "session.created" { try Task.checkCancellation() }
            try await send(["type": "session.update", "session": [
                "type": "realtime", "model": "gpt-realtime-2.1-mini", "output_modalities": ["audio"],
                "audio": ["output": ["format": ["type": "audio/pcm", "rate": 24000], "voice": voice]],
                "instructions": "Read aloud the supplied text verbatim. Do not answer its questions or add commentary."
            ]])
            while try await event()["type"] as? String != "session.updated" { try Task.checkCancellation() }
            try await send(["type": "conversation.item.create", "item": ["type": "message", "role": "user",
                "content": [["type": "input_text", "text": text]]]])
            try await send(["type": "response.create", "response": ["output_modalities": ["audio"]]])
            var pcm = Data()
            while !Task.isCancelled {
                let message = try await event()
                switch message["type"] as? String {
                case "response.output_audio.delta":
                    if let value = message["delta"] as? String, let bytes = Data(base64Encoded: value) {
                        pcm.append(bytes)
                        guard pcm.count <= 24_000 * 2 * 180 else { throw VoiceAudioError.speechFailed }
                    }
                case "response.done":
                    let response = message["response"] as? [String: Any]
                    guard response?["status"] as? String == "completed", !pcm.isEmpty, pcm.count % 2 == 0 else {
                        throw VoiceAudioError.speechFailed
                    }
                    return wave(pcm)
                default: break
                }
            }
            throw CancellationError()
        }, onCancel: { socket.cancel(with: .goingAway, reason: nil) })
    }
    static func wave(_ pcm: Data) -> Data {
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        append(UInt32(36 + pcm.count))
        data.append(Data("WAVEfmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(24_000)); append(UInt32(48_000)); append(UInt16(2)); append(UInt16(16))
        data.append(Data("data".utf8)); append(UInt32(pcm.count)); data.append(pcm)
        return data
    }

}

enum LocalFileSpeech {
    static func recognize(_ url: URL) async throws -> String {
        let granted: Bool = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard granted else { throw GatewayError("Разрешите распознавание речи в настройках iPhone") }
        let recognizer = SFSpeechRecognizer(locale: L10n.locale)
        guard let recognizer, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            throw GatewayError("Локальное распознавание недоступно. Подключите ключ или используйте диктовку клавиатуры.")
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        return try await withCheckedThrowingContinuation { continuation in
            let result = RecognitionResult(continuation)
            result.task = recognizer.recognitionTask(with: request) { response, error in
                if let error { result.complete(.failure(error)) }
                else if let response, response.isFinal { result.complete(.success(response.bestTranscription.formattedString)) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
                result.complete(.failure(GatewayError("Распознавание речи не завершилось")))
            }
        }
    }

    private final class RecognitionResult: @unchecked Sendable {
        let lock = NSLock()
        var continuation: CheckedContinuation<String, Error>?
        var task: SFSpeechRecognitionTask?
        init(_ continuation: CheckedContinuation<String, Error>) { self.continuation = continuation }
        func complete(_ result: Result<String, Error>) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(with: result)
            task?.cancel()
        }
    }
}
