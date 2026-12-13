import Foundation

enum DeepgramError: LocalizedError {
    case missingKey
    case invalidKey
    case emptyAudio
    case noSpeech
    case unreachable
    case decoding
    case server(String)

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "Подключите Deepgram в разделе «Речь и голос»."
        case .invalidKey:
            return "Deepgram не принял ключ. Проверьте API-ключ в консоли Deepgram."
        case .emptyAudio:
            return "Запись получилась пустой. Попробуйте сказать ещё раз."
        case .noSpeech:
            return "Deepgram не расслышал речь. Попробуйте сказать чуть громче."
        case .unreachable:
            return "Не удалось связаться с Deepgram. Проверьте интернет и попробуйте снова."
        case .decoding:
            return "Deepgram вернул неожиданный ответ."
        case .server(let message):
            return message
        }
    }
}

struct DeepgramClient {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func verifyKey(_ key: String) async throws {
        var request = URLRequest(url: URL(string: "https://api.deepgram.com/v1/auth/token")!)
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        request.setValue("Token \(key)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await send(request)
        try validate(response: response, data: data)
    }

    func transcribe(
        key: String,
        fileURL: URL,
        language: DeepgramLanguage
    ) async throws -> String {
        let audio = try Data(contentsOf: fileURL)
        guard !audio.isEmpty else { throw DeepgramError.emptyAudio }

        var components = URLComponents(
            string: "https://api.deepgram.com/v1/listen"
        )
        components?.queryItems = [
            URLQueryItem(name: "model", value: "nova-3"),
            URLQueryItem(name: "smart_format", value: "true"),
            URLQueryItem(name: "punctuate", value: "true"),
            URLQueryItem(name: "language", value: language.rawValue)
        ]
        guard let url = components?.url else { throw DeepgramError.decoding }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        request.httpBody = audio

        let (data, response) = try await send(request)
        try validate(response: response, data: data)

        let decoded = try? JSONDecoder().decode(ListenResponse.self, from: data)
        let text = decoded?
            .results?
            .channels?
            .first?
            .alternatives?
            .first?
            .transcript?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let text, !text.isEmpty else { throw DeepgramError.noSpeech }
        return text
    }

    func speech(key: String, voice: DeepgramVoice, text: String) async throws -> Data {
        var components = URLComponents(string: "https://api.deepgram.com/v2/speak")
        components?.queryItems = [
            URLQueryItem(name: "model", value: voice.rawValue),
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: "24000"),
            URLQueryItem(name: "container", value: "wav")
        ]
        guard let url = components?.url else { throw DeepgramError.decoding }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["text": text]
        )

        let (data, response) = try await send(request)
        try validate(response: response, data: data)
        guard data.count > 44 else { throw DeepgramError.emptyAudio }
        return data
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw DeepgramError.unreachable
        }
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw DeepgramError.invalidKey
            }
            if http.statusCode == 429 {
                throw DeepgramError.server(
                    "Слишком много запросов к Deepgram. Подождите немного."
                )
            }
            throw DeepgramError.server(
                Self.errorMessage(from: data)
                    ?? "Deepgram вернул ошибку \(http.statusCode)."
            )
        }
    }

    private static func errorMessage(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else { return nil }
        for key in ["err_msg", "message", "error", "detail"] {
            if let value = root[key] as? String, !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private struct ListenResponse: Decodable {
        let results: Results?

        struct Results: Decodable {
            let channels: [Channel]?
        }

        struct Channel: Decodable {
            let alternatives: [Alternative]?
        }

        struct Alternative: Decodable {
            let transcript: String?
        }
    }
}
