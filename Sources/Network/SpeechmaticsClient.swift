import Foundation

enum SpeechmaticsError: LocalizedError {
    case missingKey
    case invalidKey
    case emptyAudio
    case unreachable
    case decoding
    case rejected(String?)
    case server(String)

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "Подключите Speechmatics в разделе «Речь и голос»."
        case .invalidKey:
            return "Speechmatics не принял ключ. Проверьте API-ключ в личном кабинете."
        case .emptyAudio:
            return "Запись получилась пустой. Попробуйте сказать ещё раз."
        case .unreachable:
            return "Не удалось связаться со Speechmatics. Проверьте интернет и попробуйте снова."
        case .decoding:
            return "Speechmatics вернул неожиданный ответ."
        case .rejected(let message):
            return message ?? "Speechmatics не смог расшифровать запись. Попробуйте ещё раз."
        case .server(let message):
            return message
        }
    }
}

struct SpeechmaticsClient {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func verifyKey(_ key: String, region: SpeechmaticsRegion) async throws {
        var components = URLComponents(
            url: region.baseURL.appendingPathComponent("jobs"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "limit", value: "1")]
        guard let url = components?.url else { throw SpeechmaticsError.decoding }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await send(request)
        try validate(response: response, data: data)
    }

    func transcribe(
        key: String,
        region: SpeechmaticsRegion,
        fileURL: URL,
        language: SpeechmaticsLanguage,
        model: SpeechmaticsModel
    ) async throws -> String {
        let audio = try Data(contentsOf: fileURL)
        guard !audio.isEmpty else { throw SpeechmaticsError.emptyAudio }

        let effectiveModel = language.isMultilingual ? "melia-1" : model.rawValue
        let config: [String: Any] = [
            "type": "transcription",
            "transcription_config": [
                "language": language.rawValue,
                "model": effectiveModel
            ]
        ]
        let configData = try JSONSerialization.data(withJSONObject: config)
        guard let configText = String(data: configData, encoding: .utf8) else {
            throw SpeechmaticsError.decoding
        }

        let boundary = "OpenedChat-\(UUID().uuidString)"
        var body = Data()

        func append(_ text: String) {
            body.append(Data(text.utf8))
        }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"config\"\r\n")
        append("Content-Type: application/json\r\n\r\n")
        append(configText)
        append("\r\n")

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"data_file\"; filename=\"\(fileURL.lastPathComponent)\"\r\n")
        append("Content-Type: audio/wav\r\n\r\n")
        body.append(audio)
        append("\r\n--\(boundary)--\r\n")

        var components = URLComponents(
            url: region.baseURL.appendingPathComponent("jobs"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "wait", value: "60"),
            URLQueryItem(name: "format", value: "txt")
        ]
        guard let url = components?.url else { throw SpeechmaticsError.decoding }

        var request = URLRequest(url: url)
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

        let job = try? JSONDecoder().decode(JobResponse.self, from: data)
        if let text = job?.txt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            if let jobID = job?.id {
                await deleteJob(jobID: jobID, key: key, region: region)
            }
            return text
        }
        if job?.status == "rejected" {
            throw SpeechmaticsError.rejected(Self.errorMessage(from: data))
        }
        guard let jobID = job?.id, !jobID.isEmpty else {
            throw SpeechmaticsError.decoding
        }

        let transcript = try await fetchTranscript(
            jobID: jobID,
            key: key,
            region: region
        )
        await deleteJob(jobID: jobID, key: key, region: region)
        return transcript
    }

    func speech(key: String, voice: SpeechmaticsVoice, text: String) async throws -> Data {
        var components = URLComponents(
            string: "https://preview.tts.speechmatics.com/generate/\(voice.rawValue)"
        )
        components?.queryItems = [
            URLQueryItem(name: "output_format", value: "wav_16000")
        ]
        guard let url = components?.url else { throw SpeechmaticsError.decoding }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 40
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = ["text": text]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await send(request)
        try validate(response: response, data: data)
        guard data.count > 44 else { throw SpeechmaticsError.emptyAudio }
        return data
    }

    private func deleteJob(jobID: String, key: String, region: SpeechmaticsRegion) async {
        var request = URLRequest(
            url: region.baseURL
                .appendingPathComponent("jobs")
                .appendingPathComponent(jobID)
        )
        request.httpMethod = "DELETE"
        request.timeoutInterval = 15
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        _ = try? await session.data(for: request)
    }

    private func fetchTranscript(
        jobID: String,
        key: String,
        region: SpeechmaticsRegion
    ) async throws -> String {
        let deadline = Date().addingTimeInterval(75)

        while Date() < deadline {
            guard !Task.isCancelled else { throw CancellationError() }

            var components = URLComponents(
                url: region.baseURL
                    .appendingPathComponent("jobs")
                    .appendingPathComponent(jobID)
                    .appendingPathComponent("transcript"),
                resolvingAgainstBaseURL: false
            )
            components?.queryItems = [
                URLQueryItem(name: "format", value: "txt"),
                URLQueryItem(name: "wait", value: "20")
            ]
            guard let url = components?.url else { throw SpeechmaticsError.decoding }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 30
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

            let (data, response) = try await send(request)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 404 {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    continue
                }
                if http.statusCode == 410 {
                    throw SpeechmaticsError.rejected(Self.errorMessage(from: data))
                }
            }

            try validate(response: response, data: data)

            let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let text, !text.isEmpty {
                return text
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
        }

        throw SpeechmaticsError.server(
            "Speechmatics не успел расшифровать запись. Попробуйте сказать короче."
        )
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw SpeechmaticsError.unreachable
        }
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw SpeechmaticsError.invalidKey
            }
            if http.statusCode == 429 {
                throw SpeechmaticsError.server(
                    "Слишком много запросов к Speechmatics. Подождите немного."
                )
            }
            throw SpeechmaticsError.server(
                Self.errorMessage(from: data)
                    ?? "Speechmatics вернул ошибку \(http.statusCode)."
            )
        }
    }

    private static func errorMessage(from data: Data) -> String? {
        struct Envelope: Decodable {
            let detail: String?
            let message: String?
            let error: String?
        }

        if let decoded = try? JSONDecoder().decode(Envelope.self, from: data) {
            for value in [decoded.detail, decoded.message, decoded.error] {
                if let value, !value.isEmpty {
                    return value
                }
            }
        }

        let raw = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty, raw.count < 300 {
            return raw
        }
        return nil
    }

    private struct JobResponse: Decodable {
        let id: String
        let status: String?
        let txt: String?
    }
}
