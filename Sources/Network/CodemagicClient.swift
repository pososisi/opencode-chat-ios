import Foundation

enum CodemagicError: LocalizedError {
    case notConfigured
    case githubRequired
    case repositoryRequired
    case missingConfig
    case appNotFound(String)
    case unauthorized
    case api(Int, String)
    case unreachable
    case decoding

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Codemagic не настроен: добавьте API token в настройках."
        case .githubRequired:
            return "Сначала подключите GitHub: Codemagic работает через репозиторий GitHub."
        case .repositoryRequired:
            return "У проекта не выбран репозиторий GitHub. Выберите его в меню «…»."
        case .missingConfig:
            return "В репозитории нет codemagic.yaml с секцией workflows. Попросите агента добавить файл."
        case .appNotFound(let repo):
            return "Приложение \(repo) не найдено в Codemagic и не добавилось автоматически. Добавьте репозиторий на codemagic.io/apps и повторите."
        case .unauthorized:
            return "Codemagic отклонил API token. Проверьте токен в Account settings → API token."
        case .api(_, let message):
            return message
        case .unreachable:
            return "Не удалось связаться с Codemagic. Проверьте сеть."
        case .decoding:
            return "Не удалось разобрать ответ Codemagic."
        }
    }
}

struct CodemagicApp: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let repositoryURL: String?

    init(id: String, name: String, repositoryURL: String? = nil) {
        self.id = id
        self.name = name
        self.repositoryURL = repositoryURL
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case repository
    }

    private struct Repository: Decodable {
        let url: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? id
        repositoryURL = try container.decodeIfPresent(Repository.self, forKey: .repository)?.url
    }
}

struct CodemagicWorkflow: Codable, Identifiable, Hashable {
    let id: String
    let source: String?
    let name: String?

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? id : "\(trimmed) · \(id)"
    }
}

struct CodemagicBuildLink: Identifiable, Hashable {
    let id: String
    let url: URL?
}

struct CodemagicArtifact: Decodable, Identifiable, Hashable {
    let name: String
    let sizeInBytes: Int
    let type: String?
    let downloadURL: URL?

    var id: String { "\(name)-\(sizeInBytes)" }

    enum CodingKeys: String, CodingKey {
        case name
        case sizeInBytes = "size_in_bytes"
        case type
        case downloadURL = "short_lived_download_url"
    }
}

struct CodemagicBuildInfo: Decodable, Hashable {
    let status: String
    let artifacts: [CodemagicArtifact]

    static let terminalStatuses: Set<String> = [
        "finished", "failed", "canceled", "timeout", "skipped"
    ]

    var isTerminal: Bool {
        Self.terminalStatuses.contains(status)
    }

    var statusText: String {
        switch status {
        case "initializing": return "инициализация"
        case "queued": return "в очереди"
        case "waiting": return "ожидание"
        case "preparing": return "подготовка"
        case "fetching": return "загрузка кода"
        case "testing": return "тесты"
        case "building": return "сборка"
        case "publishing": return "публикация"
        case "finishing": return "завершение"
        case "finished": return "готово"
        case "failed": return "ошибка"
        case "canceled": return "отменена"
        case "timeout": return "таймаут"
        case "skipped": return "пропущена"
        default: return status
        }
    }
}

private struct CodemagicAppsResponse: Decodable {
    let data: [CodemagicApp]
    let currentPage: Int?
    let totalPages: Int?

    enum CodingKeys: String, CodingKey {
        case data
        case currentPage = "current_page"
        case totalPages = "total_pages"
    }
}

private struct CodemagicAppResponse: Decodable {
    let data: CodemagicApp?
}

private struct CodemagicStartResponse: Decodable {
    struct Payload: Decodable {
        let id: String
    }

    let data: Payload
}

private struct CodemagicBuildResponse: Decodable {
    let data: CodemagicBuildInfo
}

private struct CodemagicLegacyApp: Decodable {
    let id: String
    let name: String?

    enum CodingKeys: String, CodingKey {
        case id = "_id"
        case name = "appName"
    }
}

private struct CodemagicLegacyAddResponse: Decodable {
    let id: String?
    let name: String?
    let application: CodemagicLegacyApp?

    enum CodingKeys: String, CodingKey {
        case id = "_id"
        case name = "appName"
        case application
    }
}

private struct CodemagicErrorResponse: Decodable {
    let statusCode: Int?
    let detail: String?
    let errors: [CodemagicErrorItem]?

    enum CodingKeys: String, CodingKey {
        case statusCode = "status_code"
        case detail
        case errors
    }

    var message: String? {
        if let detail, !detail.isEmpty { return detail }
        guard let errors, !errors.isEmpty else { return nil }
        return errors.map(\.text).joined(separator: "\n")
    }
}

private struct CodemagicErrorItem: Decodable {
    let message: String?
    let key: String?
    let source: String?

    var text: String {
        let parts = [key ?? source, message].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return parts.isEmpty ? "Неизвестная ошибка" : parts.joined(separator: ": ")
    }
}

struct CodemagicClient {
    let token: String

    private static let apiBase = URL(string: "https://codemagic.io")!
    private static let legacyBase = URL(string: "https://api.codemagic.io")!
    private static let userAgent = "OpenedChat/0.9.4"

    var isConfigured: Bool {
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func apps() async throws -> [CodemagicApp] {
        var all: [CodemagicApp] = []
        var page = 1
        var total = 1

        repeat {
            let response: CodemagicAppsResponse = try await request(
                path: "/api/v3/user/apps?page=\(page)&page_size=100",
                method: "GET",
                body: nil
            )
            all.append(contentsOf: response.data)
            total = max(1, response.totalPages ?? 1)
            page += 1
        } while page <= total

        return all
    }

    func app(id: String) async throws -> CodemagicApp? {
        let response: CodemagicAppResponse = try await request(
            path: "/api/v3/apps/\(id)",
            method: "GET",
            body: nil
        )
        return response.data
    }

    func createApp(repositoryURL: String) async throws -> CodemagicApp {
        let response: CodemagicLegacyAddResponse = try await request(
            base: Self.legacyBase,
            path: "/apps",
            method: "POST",
            body: ["repositoryUrl": repositoryURL]
        )

        let id = response.id ?? response.application?.id ?? ""
        let name = response.name
            ?? response.application?.name
            ?? repositoryURL.split(separator: "/").last.map(String.init)
            ?? "Codemagic app"
        guard !id.isEmpty else { throw CodemagicError.decoding }
        return CodemagicApp(id: id, name: name, repositoryURL: repositoryURL)
    }

    func startBuild(appID: String, workflowID: String, branch: String) async throws -> String {
        let response: CodemagicStartResponse = try await request(
            path: "/api/v3/apps/\(appID)/builds",
            method: "POST",
            body: [
                "workflow_id": workflowID,
                "branch": branch
            ]
        )
        return response.data.id
    }

    static func buildURL(appID: String, buildID: String) -> URL? {
        URL(string: "https://codemagic.io/app/\(appID)/build/\(buildID)")
    }

    func build(id: String) async throws -> CodemagicBuildInfo {
        let response: CodemagicBuildResponse = try await request(
            path: "/api/v3/builds/\(id)",
            method: "GET",
            body: nil
        )
        return response.data
    }

    func downloadArtifact(_ artifact: CodemagicArtifact) async throws -> Data {
        guard let url = artifact.downloadURL else { throw CodemagicError.decoding }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                throw CodemagicError.unreachable
            }
            return data
        } catch let error as CodemagicError {
            throw error
        } catch {
            throw CodemagicError.unreachable
        }
    }

    private func request<T: Decodable>(
        path: String,
        method: String,
        body: [String: Any]?
    ) async throws -> T {
        try await request(base: Self.apiBase, path: path, method: method, body: body)
    }

    private func request<T: Decodable>(
        base: URL,
        path: String,
        method: String,
        body: [String: Any]?
    ) async throws -> T {
        guard isConfigured else { throw CodemagicError.notConfigured }
        guard let url = URL(string: path, relativeTo: base) else {
            throw CodemagicError.unreachable
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 45
        request.setValue(token, forHTTPHeaderField: "x-auth-token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw CodemagicError.unreachable
        }

        guard let http = response as? HTTPURLResponse else {
            throw CodemagicError.unreachable
        }

        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode(CodemagicErrorResponse.self, from: data))?.message ?? ""
            if http.statusCode == 401 || http.statusCode == 403 {
                throw CodemagicError.unauthorized
            }
            throw CodemagicError.api(
                http.statusCode,
                detail.isEmpty ? "Codemagic ответил кодом \(http.statusCode)." : detail
            )
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw CodemagicError.decoding
        }
    }
}
