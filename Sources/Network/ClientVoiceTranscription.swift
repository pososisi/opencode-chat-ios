import Foundation

/// Voice input is TinyASR-only. Retain legacy raw values for old preferences,
/// receipts, and key-management screens, but never resolve them into an
/// active recognizer. Agent TTS selection and credentials are independent.
enum ClientVoiceProvider: String, CaseIterable, Identifiable, Hashable {
    case tinyASR, openAI, groq, speechmatics, deepgram, assemblyAI, voiceStudio

    static let storageKey = "opened.voiceMessage.clientProvider"

    static let allCases: [Self] = [.tinyASR]

    static var current: Self { .tinyASR }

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
        case .voiceStudio: return "VoiceStudio"
        }
    }

    @MainActor func isConfigured(store: AppStore) -> Bool { self == .tinyASR }
}

enum ClientVoiceTranscriptionError: LocalizedError {
    case missingKey, invalidKey, invalidRecording, conversionFailed
    case invalidResponse, noSpeech, remoteFailed, timedOut, localOnly
    case http(Int)

    var errorDescription: String? {
        let message: (String, String, String)
        switch self {
        case .localOnly:
            message = ("Распознавание выполняется только локально через TinyASR.", "Recognition is local through TinyASR only.", "Розпізнавання виконується лише локально через TinyASR.")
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

/// The recorder already finalized the local transcript. This compatibility
/// entry point cannot convert a recording or send it to any service, including
/// a stale cloud provider selection restored from an older release.
@MainActor
enum ClientVoiceTranscription {
    static func refine(_ draft: VoiceMessageDraft, provider: ClientVoiceProvider, store: AppStore,
                       voiceStudioSnapshot: VoiceStudioPreferences.Snapshot? = nil,
                       isCurrentScope: @escaping @MainActor () -> Bool) async throws -> VoiceMessageDraft {
        try Task.checkCancellation()
        guard isCurrentScope() else { throw CancellationError() }
        guard provider == .tinyASR else { throw ClientVoiceTranscriptionError.localOnly }
        return draft
    }
}

/// Legacy AssemblyAI key-management compatibility only. No recording upload.
enum AssemblyAIClient {
    static let keyName = "opened.voice.assemblyai.key"
    static var hasKey: Bool { validKey(KeychainStore.read(keyName) ?? "") }

    static func validKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 512 && key.utf8.allSatisfy { $0 >= 33 && $0 <= 126 }
    }

    private static let host = "api.assemblyai.com"
    private static let baseURL = URL(string: "https://api.assemblyai.com/v2")!
    private static let maximumResponseBytes = 2 * 1024 * 1024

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

    @available(*, unavailable, message: "Client transcription uses TinyASR only.")
    static func transcribe(audio: Data) async throws -> String {
        throw ClientVoiceTranscriptionError.localOnly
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
