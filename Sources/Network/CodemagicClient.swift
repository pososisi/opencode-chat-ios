import Foundation

enum CodemagicError: LocalizedError {
    case notConfigured
    case unauthorized
    case api(Int, String)
    case unreachable
    case decoding

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Codemagic не настроен: укажите API token, App ID и workflow."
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
}

struct CodemagicBuildLink: Identifiable, Hashable {
    let id: String
    let url: URL?
}

private struct CodemagicAppsResponse: Decodable {
    let data: [CodemagicApp]
}

private struct CodemagicStartResponse: Decodable {
    struct Payload: Decodable {
        let id: String
    }

    let data: Payload
}

private struct CodemagicErrorResponse: Decodable {
    let detail: String?
}

struct CodemagicClient {
    let token: String

    private static let apiBase = URL(string: "https://api.codemagic.io")!
    private static let userAgent = "OpenedChat/0.7.0"

    var isConfigured: Bool {
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func apps() async throws -> [CodemagicApp] {
        let response: CodemagicAppsResponse = try await request(
            path: "/api/v3/user/apps",
            method: "GET",
            body: nil
        )
        return response.data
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

    private func request<T: Decodable>(
        path: String,
        method: String,
        body: [String: Any]?
    ) async throws -> T {
        guard isConfigured else { throw CodemagicError.notConfigured }
        guard let url = URL(string: path, relativeTo: Self.apiBase) else {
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
            let detail = (try? JSONDecoder().decode(CodemagicErrorResponse.self, from: data))?.detail ?? ""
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
