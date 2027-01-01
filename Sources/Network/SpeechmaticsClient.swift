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

    init(session: URLSession = VoiceProviderHTTPS.session) {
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

        guard let job = try? JSONDecoder().decode(JobResponse.self, from: data),
              Self.validJobID(job.id) else {
            throw SpeechmaticsError.decoding
        }
        let jobID = job.id
        // Delete only this newly submitted transcript, including on a failed
        // or cancelled poll. Cleanup is best effort; the provider's retention
        // policy applies when the cleanup request cannot complete.
        defer {
            Task.detached(priority: .utility) {
                await self.deleteJob(jobID: jobID, key: key, region: region)
            }
        }
        try Task.checkCancellation()
        if job.status == "rejected" { throw SpeechmaticsError.rejected(nil) }
        if let text = job.txt?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        return try await fetchTranscript(jobID: jobID, key: key, region: region)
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

    private static func validJobID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private func deleteJob(jobID: String, key: String, region: SpeechmaticsRegion) async {
        guard Self.validJobID(jobID) else { return }
        var request = URLRequest(
            url: region.baseURL
                .appendingPathComponent("jobs")
                .appendingPathComponent(jobID)
        )
        request.httpMethod = "DELETE"
        request.timeoutInterval = 15
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        _ = try? await send(request)
    }

    private func fetchTranscript(
        jobID: String,
        key: String,
        region: SpeechmaticsRegion
    ) async throws -> String {
        guard Self.validJobID(jobID) else { throw SpeechmaticsError.decoding }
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
                    try await Task.sleep(nanoseconds: 700_000_000)
                    continue
                }
                if http.statusCode == 410 {
                    throw SpeechmaticsError.rejected(nil)
                }
            }

            try validate(response: response, data: data)

            let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let text, !text.isEmpty {
                return text
            }
            try await Task.sleep(nanoseconds: 700_000_000)
        }

        throw SpeechmaticsError.server(
            "Speechmatics не успел расшифровать запись. Попробуйте сказать короче."
        )
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await VoiceProviderHTTPS.data(for: request,
                allowedHosts: ["eu1.asr.api.speechmatics.com", "us1.asr.api.speechmatics.com",
                               "au1.asr.api.speechmatics.com", "preview.tts.speechmatics.com"],
                session: session)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw SpeechmaticsError.unreachable
        }
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw SpeechmaticsError.decoding }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw SpeechmaticsError.invalidKey
            }
            if http.statusCode == 429 {
                throw SpeechmaticsError.server(
                    "Слишком много запросов к Speechmatics. Подождите немного."
                )
            }
            throw SpeechmaticsError.server("Speechmatics вернул ошибку HTTP \(http.statusCode).")
        }
    }

    private struct JobResponse: Decodable {
        let id: String
        let status: String?
        let txt: String?
    }
}
