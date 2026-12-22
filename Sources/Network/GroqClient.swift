import Foundation

enum GroqError: LocalizedError {
    case missingKey
    case invalidKey
    case emptyAudio
    case unreachable
    case decoding
    case server(String)

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "Подключите Groq в настройках, чтобы пользоваться голосом."
        case .invalidKey:
            return "Groq не принял ключ. Проверьте API-ключ в console.groq.com/keys."
        case .emptyAudio:
            return "Запись получилась пустой. Попробуйте сказать ещё раз."
        case .unreachable:
            return "Не удалось связаться с Groq. Проверьте интернет и попробуйте снова."
        case .decoding:
            return "Groq вернул неожиданный ответ."
        case .server(let message):
            return message
        }
    }
}

struct GroqClient {
    private let baseURL: URL
    private let session: URLSession

    init(session: URLSession = .shared, baseURL: URL = URL(string: "https://api.groq.com/openai/v1")!) {
        self.session = session
        self.baseURL = baseURL
    }

    func fetchModels(key: String) async throws -> [GroqModelInfo] {
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await send(request)
        try validate(response: response, data: data)

        do {
            let decoded = try JSONDecoder().decode(GroqModelsResponse.self, from: data)
            return decoded.data.filter { $0.active ?? true }
        } catch {
            throw GroqError.decoding
        }
    }

    func transcribe(
        key: String,
        model: String,
        fileURL: URL,
        language: String? = nil
    ) async throws -> String {
        let audio = try Data(contentsOf: fileURL)
        guard !audio.isEmpty else { throw GroqError.emptyAudio }

        let boundary = "OpenedChat-\(UUID().uuidString)"
        var body = Data()

        func append(_ text: String) {
            body.append(Data(text.utf8))
        }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"model\"\r\n\r\n")
        append("\(model)\r\n")

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"response_format\"\r\n\r\n")
        append("json\r\n")

        if let language, !language.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"language\"\r\n\r\n")
            append("\(language)\r\n")
        }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\n")
        append("Content-Type: audio/wav\r\n\r\n")
        body.append(audio)
        append("\r\n--\(boundary)--\r\n")

        var request = URLRequest(url: baseURL.appendingPathComponent("audio/transcriptions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(
            "multipart/form-data; boundary=\(boundary)",
            forHTTPHeaderField: "Content-Type"
        )
        request.httpBody = body

        let (data, response) = try await send(request)
        try validate(response: response, data: data)

        struct Transcription: Decodable {
            let text: String
        }

        guard let decoded = try? JSONDecoder().decode(Transcription.self, from: data) else {
            throw GroqError.decoding
        }
        return decoded.text
    }

    func speech(
        key: String,
        model: String,
        voice: String,
        input: String
    ) async throws -> Data {
        let payload: [String: Any] = [
            "model": model,
            "voice": voice,
            "input": input,
            "response_format": "wav"
        ]

        var request = URLRequest(url: baseURL.appendingPathComponent("audio/speech"))
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await send(request)
        try validate(response: response, data: data)
        guard !data.isEmpty else { throw GroqError.emptyAudio }
        return data
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw GroqError.unreachable
        }
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw GroqError.invalidKey
            }
            throw GroqError.server(Self.errorMessage(from: data))
        }
    }

    private static func errorMessage(from data: Data) -> String {
        struct Envelope: Decodable {
            struct Detail: Decodable {
                let message: String?
            }
            let error: Detail?
            let message: String?
        }

        if let decoded = try? JSONDecoder().decode(Envelope.self, from: data) {
            if let message = decoded.error?.message ?? decoded.message,
               !message.isEmpty {
                return message
            }
        }

        let raw = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty, raw.count < 300 {
            return raw
        }
        return "Groq вернул ошибку."
    }
}
