import Foundation
import AVFoundation

/// This selection is independent of the provider used to speak an agent's
/// reply. TinyASR always supplies the local live transcription and is also
/// the only default. Selecting another provider opts in to a final pass
/// after the user sends a finished recording, never while recording.
enum ClientVoiceProvider: String, CaseIterable, Identifiable, Hashable {
    case tinyASR, openAI, groq, speechmatics, deepgram, assemblyAI

    static let storageKey = "opened.voiceMessage.clientProvider"

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .tinyASR
    }

    var id: String { rawValue }
    var isRemote: Bool { self != .tinyASR }

    var title: String {
        switch self {
        case .tinyASR: return "TinyASR"
        case .openAI: return "OpenAI"
        case .groq: return "Groq Whisper"
        case .speechmatics: return "Speechmatics"
        case .deepgram: return "Deepgram"
        case .assemblyAI: return "AssemblyAI"
        }
    }

    @MainActor func isConfigured(store: AppStore) -> Bool {
        switch self {
        case .tinyASR: return true
        case .openAI: return OpenAIVoiceClient.hasKey
        case .groq: return store.groqKeyPresent
        case .speechmatics: return store.speechmaticsKeyPresent
        case .deepgram: return store.deepgramKeyPresent
        case .assemblyAI: return AssemblyAIClient.hasKey
        }
    }
}

enum ClientVoiceTranscriptionError: LocalizedError {
    case missingKey, invalidKey, invalidRecording, conversionFailed
    case invalidResponse, noSpeech, remoteFailed, timedOut
    case http(Int)

    var errorDescription: String? {
        let message: (String, String, String)
        switch self {
        case .missingKey:
            message = ("Подключите API-ключ выбранного сервиса.", "Connect the selected service's API key.", "Підключіть API-ключ вибраного сервісу.")
        case .invalidKey:
            message = ("Недопустимый формат API-ключа.", "Invalid API key format.", "Неприпустимий формат API-ключа.")
        case .invalidRecording, .conversionFailed:
            message = ("Не удалось подготовить запись.", "Couldn't prepare the recording.", "Не вдалося підготувати запис.")
        case .invalidResponse, .remoteFailed:
            message = ("Сервис не завершил распознавание.", "The service couldn't finish transcription.", "Сервіс не завершив розпізнавання.")
        case .noSpeech:
            message = ("Сервис не распознал речь.", "The service recognized no speech.", "Сервіс не розпізнав мовлення.")
        case .timedOut:
            message = ("Превышено время ожидания расшифровки.", "Transcription timed out.", "Перевищено час очікування розшифровки.")
        case .http(let status):
            message = ("Ошибка сервиса (HTTP \(status)).", "Service error (HTTP \(status)).", "Помилка сервісу (HTTP \(status)).")
        }
        return CatalogLanguage.text(message.0, message.1, message.2)
    }
}

/// Final transcription is a user-initiated operation. Failures are
/// propagated to the composer, preserving the original recording and its
/// local transcript. Never silently switch cloud providers.
@MainActor
enum ClientVoiceTranscription {
    static func refine(_ draft: VoiceMessageDraft, provider: ClientVoiceProvider, store: AppStore,
                       isCurrentScope: @MainActor () -> Bool) async throws -> VoiceMessageDraft {
        func checkScope() throws {
            try Task.checkCancellation()
            guard isCurrentScope() else { throw CancellationError() }
        }
        try checkScope()
        guard provider.isRemote else { return draft }
        guard provider.isConfigured(store: store) else { throw ClientVoiceTranscriptionError.missingKey }
        guard !draft.data.isEmpty, draft.data.count <= 20 * 1024 * 1024,
              draft.duration.isFinite, draft.duration > 0, draft.duration <= 301 else {
            throw ClientVoiceTranscriptionError.invalidRecording
        }

        let text: String
        if provider == .assemblyAI {
            text = try await AssemblyAIClient.transcribe(audio: draft.data)
        } else {
            // Existing clients correctly set WAV MIME but predate the M4A
            // voice-note recorder. Convert the actual recording to WAV, without
            // modifying original audio or placing it in the shared workspace.
            let wav = try await ClientVoiceWAV.make(from: draft.data)
            defer { try? FileManager.default.removeItem(at: wav.deletingLastPathComponent()) }
            // WAV conversion suspends; the active host/thread/provider
            // must still be the one explicitly chosen at send time.
            try checkScope()
            switch provider {
            case .openAI: text = try await OpenAIVoiceClient.transcribe(fileURL: wav)
            case .groq: text = try await store.groqTranscribe(fileURL: wav)
            case .speechmatics: text = try await store.speechmaticsTranscribe(fileURL: wav)
            case .deepgram: text = try await store.deepgramTranscribe(fileURL: wav)
            case .tinyASR, .assemblyAI: throw ClientVoiceTranscriptionError.invalidRecording
            }
        }

        try checkScope()
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.utf8.count <= 128 * 1024 else {
            throw ClientVoiceTranscriptionError.noSpeech
        }
        return VoiceMessageDraft(data: draft.data, transcript: cleaned, duration: draft.duration, filename: draft.filename)
    }
}

private enum ClientVoiceWAV {
    static func make(from data: Data) async throws -> URL {
        let worker = Task.detached(priority: .userInitiated) { try convert(data) }
        return try await withTaskCancellationHandler(operation: {
            try await worker.value
        }, onCancel: { worker.cancel() })
    }

    private static func convert(_ data: Data) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("voice-stt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.protectionKey: FileProtectionType.complete])
        let sourceURL = directory.appendingPathComponent("source.m4a")
        let outputURL = directory.appendingPathComponent("recording.wav")
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: directory) } }

        do {
            try Task.checkCancellation()
            try data.write(to: sourceURL, options: [.atomic, .completeFileProtection])
            let input = try AVAudioFile(forReading: sourceURL, commonFormat: .pcmFormatInt16, interleaved: true)
            let format = input.processingFormat
            let rate = format.sampleRate
            guard rate.isFinite, rate >= 8_000, rate <= 48_000,
                  format.channelCount == 1, input.length > 0,
                  input.length <= AVAudioFramePosition(rate * 301) else {
                throw ClientVoiceTranscriptionError.invalidRecording
            }

            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            do {
                let output = try AVAudioFile(forWriting: outputURL, settings: settings,
                                             commonFormat: .pcmFormatInt16, interleaved: true)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 8_192) else {
                    throw ClientVoiceTranscriptionError.conversionFailed
                }
                var written: AVAudioFramePosition = 0
                while written < input.length {
                    try Task.checkCancellation()
                    try input.read(into: buffer, frameCount: AVAudioFrameCount(min(8_192, input.length - written)))
                    guard buffer.frameLength > 0 else { break }
                    try output.write(from: buffer)
                    written += AVAudioFramePosition(buffer.frameLength)
                }
                guard written > 0 else { throw ClientVoiceTranscriptionError.conversionFailed }
            } // AVAudioFile closes the WAV header here.
            try Task.checkCancellation()
            try FileManager.default.removeItem(at: sourceURL)
            keep = true
            return outputURL
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ClientVoiceTranscriptionError.conversionFailed
        }
    }
}

/// AssemblyAI pre-recorded REST API. Only the provider-owned HTTPS host is
/// contacted; the opaque upload URL is passed back in JSON, never fetched by
/// the app. No redirect, cookie, cache, automatic retry or public media upload.
enum AssemblyAIClient {
    static let keyName = "opened.voice.assemblyai.key"
    static var hasKey: Bool { validKey(KeychainStore.read(keyName) ?? "") }

    static func validKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 512 && key.utf8.allSatisfy { $0 >= 33 && $0 <= 126 }
    }

    private static let host = "api.assemblyai.com"
    private static let baseURL = URL(string: "https://api.assemblyai.com/v2")!
    private static let maximumResponseBytes = 2 * 1024 * 1024
    private static let maximumJobSeconds: TimeInterval = 75

    private struct Upload: Decodable {
        let upload_url: String
    }
    private struct Job: Decodable {
        let id: String
        let status: String
        let text: String?
    }
    private struct Submit: Encodable {
        let audio_url: String
        // STT 3.7 supports Russian and English; Universal-2 extends
        // automatic language selection to Ukrainian and other languages.
        let speech_models = ["assemblyai-stt-3-7", "universal-2"]
        let language_detection = true
    }

    /// Listing just one transcript verifies key access without submitting
    /// sample audio. Ignore all response content (and never log it).
    static func verifyKey(_ key: String) async throws {
        guard validKey(key) else { throw ClientVoiceTranscriptionError.invalidKey }
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        var parts = URLComponents(url: baseURL.appendingPathComponent("transcript"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "limit", value: "1")]
        guard let url = parts.url else { throw ClientVoiceTranscriptionError.invalidResponse }
        _ = try await send(session: session, url: url, method: "GET", key: key, deadline: ProcessInfo.processInfo.systemUptime + 15)
    }

    static func transcribe(audio: Data) async throws -> String {
        guard let key = KeychainStore.read(keyName), validKey(key) else {
            throw ClientVoiceTranscriptionError.missingKey
        }
        guard !audio.isEmpty, audio.count <= 20 * 1024 * 1024 else {
            throw ClientVoiceTranscriptionError.invalidRecording
        }

        let session = makeSession()
        let deadline = ProcessInfo.processInfo.systemUptime + maximumJobSeconds
        var cleanupID: String?
        defer {
            session.invalidateAndCancel()
            // If we received a provider job ID, best-effort deletion of
            // this particular job also removes its uploaded audio. No
            // retry of potentially billable POSTs. On interrupted submits
            // with no known ID, provider retention policies still apply.
            if let cleanupID {
                Task.detached(priority: .utility) { await deleteJob(id: cleanupID, key: key) }
            }
        }

        let uploaded = try await send(session: session, url: baseURL.appendingPathComponent("upload"),
                                      method: "POST", key: key, body: audio, contentType: "application/octet-stream", deadline: deadline)
        guard let upload = try? JSONDecoder().decode(Upload.self, from: uploaded),
              validUploadURL(upload.upload_url) else { throw ClientVoiceTranscriptionError.invalidResponse }

        try Task.checkCancellation()
        let request = try JSONEncoder().encode(Submit(audio_url: upload.upload_url))
        let submitted = try await send(session: session, url: baseURL.appendingPathComponent("transcript"),
                                       method: "POST", key: key, body: request, contentType: "application/json", deadline: deadline)
        guard var job = try? JSONDecoder().decode(Job.self, from: submitted), validID(job.id) else {
            throw ClientVoiceTranscriptionError.invalidResponse
        }
        cleanupID = job.id
        let id = job.id
        let statusURL = baseURL.appendingPathComponent("transcript").appendingPathComponent(id)

        // Poll at a capped rate; total deadline includes upload and submit.
        for _ in 0..<48 {
            try Task.checkCancellation()
            switch job.status {
            case "completed":
                let text = (job.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw ClientVoiceTranscriptionError.noSpeech }
                return text
            case "error": throw ClientVoiceTranscriptionError.remoteFailed
            case "queued", "processing":
                break
            default: throw ClientVoiceTranscriptionError.invalidResponse
            }

            guard ProcessInfo.processInfo.systemUptime + 1.5 < deadline else { throw ClientVoiceTranscriptionError.timedOut }
            try await Task.sleep(nanoseconds: 1_500_000_000)
            let status = try await send(session: session, url: statusURL, method: "GET", key: key, deadline: deadline)
            guard let next = try? JSONDecoder().decode(Job.self, from: status), next.id == id else {
                throw ClientVoiceTranscriptionError.invalidResponse
            }
            job = next
        }
        throw ClientVoiceTranscriptionError.timedOut
    }

    private static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private static func validUploadURL(_ value: String) -> Bool {
        guard value.utf8.count <= 4096,
              let components = URLComponents(string: value),
              components.scheme == "https", components.host == "cdn.assemblyai.com",
              components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil, components.path.hasPrefix("/upload/") else { return false }
        return true
    }

    private static func deleteJob(id: String, key: String) async {
        guard validID(id) else { return }
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let url = baseURL.appendingPathComponent("transcript").appendingPathComponent(id)
        _ = try? await send(session: session, url: url, method: "DELETE", key: key, deadline: ProcessInfo.processInfo.systemUptime + 10)
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 30
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func send(session: URLSession, url: URL, method: String, key: String,
                             body: Data? = nil, contentType: String? = nil, deadline: TimeInterval) async throws -> Data {
        try Task.checkCancellation()
        guard url.scheme == "https", url.host == host, url.port == nil, url.user == nil, url.password == nil else {
            throw ClientVoiceTranscriptionError.invalidResponse
        }
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { throw ClientVoiceTranscriptionError.timedOut }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = max(0.1, min(25, remaining))
        request.setValue(key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        request.httpBody = body

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClientVoiceTranscriptionError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw ClientVoiceTranscriptionError.http(http.statusCode) }
        guard response.expectedContentLength <= Int64(maximumResponseBytes) else {
            throw ClientVoiceTranscriptionError.invalidResponse
        }

        var output = Data()
        for try await byte in bytes {
            guard output.count < maximumResponseBytes else { throw ClientVoiceTranscriptionError.invalidResponse }
            if output.count.isMultiple(of: 1024) {
                try Task.checkCancellation()
                guard ProcessInfo.processInfo.systemUptime < deadline else { throw ClientVoiceTranscriptionError.timedOut }
            }
            output.append(byte)
        }
        return output
    }
}
