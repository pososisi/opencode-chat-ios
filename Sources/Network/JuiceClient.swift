import Foundation

enum JuiceError: LocalizedError {
    case missingKey
    case invalidKey
    case rateLimited
    case notReady
    case unreachable
    case decoding
    case server(String)

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "Подключите tryjuice.ai в разделе «Интеграции», чтобы агент мог создавать дизайн."
        case .invalidKey:
            return "tryjuice.ai не принял API-ключ. Проверьте ключ ms_live_… и попробуйте снова."
        case .rateLimited:
            return "tryjuice.ai ограничил частоту запросов. Подождите немного и попробуйте снова."
        case .notReady:
            return "Дизайн ещё не готов. Проверьте статус через минуту."
        case .unreachable:
            return "Не удалось связаться с tryjuice.ai. Проверьте интернет и попробуйте снова."
        case .decoding:
            return "tryjuice.ai вернул неожиданный ответ."
        case .server(let message):
            return message
        }
    }
}

enum JuiceCredentials {
    static let keychainKey = "juice.api.key"
}

struct JuiceAccount {
    let name: String
    let prefix: String
    let activeJobs: Int
    let maxActiveJobs: Int
}

struct JuiceGenerationResult: Decodable {
    struct GenerationError: Decodable {
        let code: String?
        let message: String?
    }

    let id: String
    let status: String
    let title: String?
    let shareURL: String?
    let error: GenerationError?

    enum CodingKeys: String, CodingKey {
        case id
        case status
        case title
        case shareURL = "share_url"
        case error
    }

    var isCompleted: Bool { status == "completed" }
    var isFailed: Bool { ["failed", "canceled", "deleted"].contains(status) }
    var isActive: Bool { !isCompleted && !isFailed }
}

struct JuiceClient {
    private let baseURL = URL(string: "https://api.tryjuice.ai/v1")!
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func verify(apiKey: String) async throws -> JuiceAccount {
        let data = try await send(path: "/me", method: "GET", apiKey: apiKey)
        guard let decoded = try? JSONDecoder().decode(AccountResponse.self, from: data) else {
            throw JuiceError.decoding
        }
        return JuiceAccount(
            name: decoded.apiKey?.name ?? "tryjuice.ai",
            prefix: decoded.apiKey?.prefix ?? "",
            activeJobs: decoded.activeJobs ?? 0,
            maxActiveJobs: decoded.limits?.maxActiveJobs ?? 12
        )
    }

    func createGeneration(
        prompt: String,
        apiKey: String,
        idempotencyKey: String
    ) async throws -> JuiceGenerationResult {
        let body: [String: Any] = [
            "prompt": prompt,
            "count": 1,
            "wait": "completed",
            "wait_timeout_ms": 60000
        ]
        let data = try await send(
            path: "/generations",
            method: "POST",
            apiKey: apiKey,
            body: body,
            idempotencyKey: idempotencyKey
        )
        return try decodeGeneration(data)
    }

    func generation(id: String, apiKey: String) async throws -> JuiceGenerationResult {
        let data = try await send(
            path: "/generations/\(id)",
            method: "GET",
            apiKey: apiKey
        )
        return try decodeGeneration(data)
    }

    func share(id: String, apiKey: String) async throws -> URL {
        let data = try await send(
            path: "/generations/\(id)/share",
            method: "POST",
            apiKey: apiKey
        )
        guard let decoded = try? JSONDecoder().decode(ShareResponse.self, from: data),
              let url = URL(string: decoded.url) else {
            throw JuiceError.decoding
        }
        return url
    }

    func html(id: String, apiKey: String) async throws -> String {
        let data = try await send(
            path: "/generations/\(id)/html",
            method: "GET",
            apiKey: apiKey
        )
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            throw JuiceError.decoding
        }
        return text
    }

    private func decodeGeneration(_ data: Data) throws -> JuiceGenerationResult {
        do {
            return try JSONDecoder().decode(JuiceGenerationResult.self, from: data)
        } catch {
            throw JuiceError.decoding
        }
    }

    private func send(
        path: String,
        method: String,
        apiKey: String,
        body: [String: Any]? = nil,
        idempotencyKey: String? = nil
    ) async throws -> Data {
        guard let url = URL(string: baseURL.absoluteString + path) else {
            throw JuiceError.decoding
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = method == "POST" && path == "/generations" ? 95 : 30
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("OpenedChat", forHTTPHeaderField: "X-Client-User-Id")
        if let idempotencyKey {
            request.setValue(String(idempotencyKey.prefix(255)), forHTTPHeaderField: "Idempotency-Key")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw JuiceError.unreachable
        }

        try validate(response: response, data: data)
        return data
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard !(200..<300).contains(http.statusCode) else { return }

        let message = Self.errorMessage(from: data)

        switch http.statusCode {
        case 401, 403:
            throw JuiceError.invalidKey
        case 404:
            throw JuiceError.server(message ?? "tryjuice.ai не нашёл этот дизайн.")
        case 409:
            throw JuiceError.notReady
        case 429:
            throw JuiceError.rateLimited
        default:
            throw JuiceError.server(
                message ?? "tryjuice.ai вернул ошибку \(http.statusCode)."
            )
        }
    }

    private static func errorMessage(from data: Data) -> String? {
        guard let decoded = try? JSONDecoder().decode(ErrorEnvelope.self, from: data),
              let message = decoded.error?.message,
              !message.isEmpty else {
            return nil
        }
        return message
    }

    private struct ErrorEnvelope: Decodable {
        struct APIError: Decodable {
            let code: String?
            let message: String?
        }

        let error: APIError?
    }

    private struct AccountResponse: Decodable {
        struct APIKey: Decodable {
            let name: String?
            let prefix: String?
        }

        struct Limits: Decodable {
            let maxActiveJobs: Int?

            enum CodingKeys: String, CodingKey {
                case maxActiveJobs = "max_active_jobs"
            }
        }

        let apiKey: APIKey?
        let activeJobs: Int?
        let limits: Limits?

        enum CodingKeys: String, CodingKey {
            case apiKey = "api_key"
            case activeJobs = "active_jobs"
            case limits
        }
    }

    private struct ShareResponse: Decodable {
        let url: String
    }
}
