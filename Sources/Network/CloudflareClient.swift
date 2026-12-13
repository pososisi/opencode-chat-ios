import Foundation

enum CloudflareError: LocalizedError {
    case missingCredentials
    case invalidAccountID
    case invalidToken
    case accountNotFound
    case rateLimited
    case emptyImage
    case unreachable
    case decoding
    case server(String)

    var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "Подключите Cloudflare в разделе «Интеграции», чтобы генерировать изображения."
        case .invalidAccountID:
            return "Account ID Cloudflare должен состоять из 32 символов: цифр и букв a–f."
        case .invalidToken:
            return "Cloudflare не принял API-токен. Проверьте токен и права Workers AI."
        case .accountNotFound:
            return "Cloudflare не нашёл аккаунт с таким Account ID. Проверьте идентификатор."
        case .rateLimited:
            return "Cloudflare ограничил частоту запросов. Подождите немного и попробуйте снова."
        case .emptyImage:
            return "Cloudflare вернул пустое изображение. Попробуйте другой запрос."
        case .unreachable:
            return "Не удалось связаться с Cloudflare. Проверьте интернет и попробуйте снова."
        case .decoding:
            return "Cloudflare вернул неожиданный ответ."
        case .server(let message):
            return message
        }
    }
}

enum CloudflareImageModel: String, CaseIterable, Identifiable {
    case flux = "@cf/black-forest-labs/flux-1-schnell"
    case lucid = "@cf/leonardo/lucid-origin"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flux:
            return "FLUX.1 schnell"
        case .lucid:
            return "Lucid Origin"
        }
    }

    var subtitle: String {
        switch self {
        case .flux:
            return "Быстрая модель, хорошо понимает русские описания"
        case .lucid:
            return "Детальная модель Leonardo, аккуратно рисует текст"
        }
    }

    var shortTitle: String {
        switch self {
        case .flux:
            return "FLUX.1 schnell"
        case .lucid:
            return "Lucid Origin"
        }
    }
}

struct CloudflareImageResult {
    let data: Data
    let mimeType: String

    var fileExtension: String {
        mimeType.contains("png") ? "png" : "jpg"
    }
}

struct CloudflareClient {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    static func normalizedAccountID(_ raw: String) -> String? {
        let value = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .lowercased()
        guard value.count == 32,
              value.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        return value
    }

    /// Checks the API token itself. Workers AI tokens normally verify at the
    /// user endpoint; account-owned tokens are checked at the account endpoint.
    func verify(apiToken: String, accountID: String) async throws {
        guard let accountID = Self.normalizedAccountID(accountID) else {
            throw CloudflareError.invalidAccountID
        }

        var request = URLRequest(
            url: URL(string: "https://api.cloudflare.com/client/v4/user/tokens/verify")!
        )
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        request.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await send(request)
        do {
            try validate(response: response, data: data)
        } catch let primaryError {
            do {
                try await verifyAccountToken(apiToken: apiToken, accountID: accountID)
            } catch {
                throw primaryError
            }
        }
    }

    private func verifyAccountToken(apiToken: String, accountID: String) async throws {
        var request = URLRequest(
            url: URL(
                string: "https://api.cloudflare.com/client/v4/accounts/\(accountID)/tokens/verify"
            )!
        )
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        request.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await send(request)
        try validate(response: response, data: data)
    }

    func generateImage(
        prompt: String,
        model: CloudflareImageModel,
        apiToken: String,
        accountID: String
    ) async throws -> CloudflareImageResult {
        guard let accountID = Self.normalizedAccountID(accountID) else {
            throw CloudflareError.invalidAccountID
        }
        guard let url = URL(
            string: "https://api.cloudflare.com/client/v4/accounts/\(accountID)/ai/run/\(model.rawValue)"
        ) else {
            throw CloudflareError.decoding
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["prompt": prompt]
        )

        let (data, response) = try await send(request)
        try validate(response: response, data: data)

        let contentType = (response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Type")?
            .lowercased() ?? ""

        if contentType.contains("application/json") || contentType.isEmpty {
            if let decoded = try? JSONDecoder().decode(RunResponse.self, from: data),
               let base64 = decoded.result?.image,
               let image = Data(base64Encoded: base64),
               !image.isEmpty {
                return CloudflareImageResult(data: image, mimeType: "image/jpeg")
            }

            if contentType.contains("application/json") {
                throw CloudflareError.decoding
            }
        }

        if contentType.contains("image") {
            guard !data.isEmpty else { throw CloudflareError.emptyImage }
            return CloudflareImageResult(
                data: data,
                mimeType: contentType.contains("png") ? "image/png" : "image/jpeg"
            )
        }

        // Some models answer with raw bytes without a useful content type.
        if !data.isEmpty, data.first == 0xFF || data.first == 0x89 {
            let isPNG = data.first == 0x89
            return CloudflareImageResult(
                data: data,
                mimeType: isPNG ? "image/png" : "image/jpeg"
            )
        }

        throw CloudflareError.emptyImage
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw CloudflareError.unreachable
        }
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }

        if (200..<300).contains(http.statusCode) {
            if let decoded = try? JSONDecoder().decode(Envelope.self, from: data),
               decoded.success == false {
                throw CloudflareError.server(
                    Self.errorMessage(from: data) ?? "Cloudflare отклонил запрос."
                )
            }
            return
        }

        switch http.statusCode {
        case 400:
            let message = Self.errorMessage(from: data) ?? ""
            let lower = message.lowercased()
            if lower.contains("account id")
                || lower.contains("account identifier")
                || lower.contains("could not route") {
                throw CloudflareError.accountNotFound
            }
            throw CloudflareError.server(
                message.isEmpty ? "Cloudflare отклонил запрос." : message
            )
        case 401, 403:
            throw CloudflareError.invalidToken
        case 404:
            if let message = Self.errorMessage(from: data), !message.isEmpty {
                throw CloudflareError.server(message)
            }
            throw CloudflareError.accountNotFound
        case 429:
            throw CloudflareError.rateLimited
        default:
            throw CloudflareError.server(
                Self.errorMessage(from: data) ?? "Cloudflare вернул ошибку \(http.statusCode)."
            )
        }
    }

    private static func errorMessage(from data: Data) -> String? {
        guard let decoded = try? JSONDecoder().decode(Envelope.self, from: data),
              let message = decoded.errors?.first?.message,
              !message.isEmpty else {
            return nil
        }
        return message
    }

    private struct Envelope: Decodable {
        struct APIError: Decodable {
            let code: Int?
            let message: String?
        }

        let success: Bool?
        let errors: [APIError]?
    }

    private struct RunResponse: Decodable {
        struct Result: Decodable {
            let image: String?
        }

        let result: Result?
        let success: Bool?
    }
}
