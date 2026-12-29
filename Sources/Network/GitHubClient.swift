import Foundation

enum GitHubError: LocalizedError {
    case notConfigured
    case authenticationRequired
    case unauthorized(String)
    case notFound
    case api(Int, String)
    case unreachable
    case decoding

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "GitHub не подключён."
        case .authenticationRequired:
            return "GitHub отклонил авторизацию. Войдите снова."
        case .unauthorized(let message):
            return message.isEmpty ? "GitHub не разрешил доступ к этому репозиторию." : message
        case .notFound:
            return "Репозиторий или файл не найден в GitHub."
        case .api(_, let message):
            return message
        case .unreachable:
            return "Не удалось связаться с GitHub. Проверьте сеть."
        case .decoding:
            return "Не удалось разобрать ответ GitHub."
        }
    }
}

struct GitHubUser: Decodable, Hashable {
    let id: Int
    let login: String
    let name: String?
}

struct GitHubRepo: Decodable, Identifiable, Hashable {
    let id: Int
    let fullName: String
    let name: String
    let isPrivate: Bool
    let defaultBranch: String

    enum CodingKeys: String, CodingKey {
        case id
        case fullName = "full_name"
        case name
        case isPrivate = "private"
        case defaultBranch = "default_branch"
    }

    var displayName: String { fullName }
}

struct GitHubTreeEntry: Decodable, Identifiable, Hashable {
    let path: String
    let type: String
    let size: Int?

    var id: String { path }
    var isDirectory: Bool { type == "tree" }
    var fileName: String { URL(fileURLWithPath: path).lastPathComponent }
    var depth: Int { path.split(separator: "/").count - 1 }
}

struct GitHubTreeResponse: Decodable {
    let tree: [GitHubTreeEntry]
    let truncated: Bool?
}

private struct GitHubFileResponse: Decodable {
    let content: String?
    let encoding: String?
}

struct GitHubCommit: Decodable, Identifiable, Hashable {
    struct Author: Decodable, Hashable {
        let name: String?
        let date: String?
    }

    struct Info: Decodable, Hashable {
        let message: String
        let author: Author?
    }

    let sha: String
    let commit: Info

    var id: String { sha }
    var shortSHA: String { String(sha.prefix(7)) }

    var title: String {
        let first = commit.message.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? commit.message
        return first.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var authorName: String {
        let value = commit.author?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "автор неизвестен" : value
    }

    var date: Date? {
        guard let raw = commit.author?.date else { return nil }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: raw) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: raw)
    }
}

struct GitHubPullRequest: Decodable {
    let number: Int
}

struct GitHubWorkflow: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let path: String
    let state: String?

    var fileName: String { URL(fileURLWithPath: path).lastPathComponent }
}

struct GitHubWorkflowRun: Decodable, Identifiable, Hashable {
    let id: Int
    let status: String?
    let conclusion: String?
    let htmlURL: URL?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case status
        case conclusion
        case htmlURL = "html_url"
        case createdAt = "created_at"
    }

    var isTerminal: Bool { status == "completed" }

    var statusText: String {
        if status == "completed" {
            switch conclusion {
            case "success": return "готово"
            case "failure": return "ошибка"
            case "cancelled", "canceled": return "отменён"
            case "skipped": return "пропущен"
            case "timed_out": return "таймаут"
            default: return conclusion ?? "завершён"
            }
        }
        switch status {
        case "queued": return "в очереди"
        case "in_progress": return "выполняется"
        case "requested": return "ожидание"
        case "waiting": return "ожидание"
        case "pending": return "ожидание"
        default: return status ?? "запущен"
        }
    }

    var date: Date? {
        guard let createdAt else { return nil }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let value = plain.date(from: createdAt) { return value }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: createdAt)
    }
}

struct GitHubArtifact: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let sizeInBytes: Int
    let expired: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case sizeInBytes = "size_in_bytes"
        case expired
    }

    var fileName: String { "\(name).zip" }
}

private struct GitHubWorkflowsResponse: Decodable {
    let workflows: [GitHubWorkflow]
}

private struct GitHubWorkflowRunsResponse: Decodable {
    let workflowRuns: [GitHubWorkflowRun]

    enum CodingKeys: String, CodingKey {
        case workflowRuns = "workflow_runs"
    }
}

private struct GitHubArtifactsResponse: Decodable {
    let artifacts: [GitHubArtifact]
}

struct GitHubRepoSummary {
    let repo: GitHubRepo
    let openChanges: Int?
    let treeEntries: [GitHubTreeEntry]

    var fileCount: Int {
        treeEntries.filter { !$0.isDirectory }.count
    }
}

private struct GitHubAPIError: Decodable {
    let message: String?
}

struct GitHubClient {
    let token: String

    private static let apiBase = URL(string: "https://api.github.com")!
    private static let userAgent = "OpenedChat/0.9.48"

    var isConfigured: Bool {
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func user() async throws -> GitHubUser {
        try await decode(path: "/user")
    }

    func repos() async throws -> [GitHubRepo] {
        try await decode(
            path: "/user/repos?per_page=100&sort=updated&affiliation=owner,collaborator,organization_member"
        )
    }

    func repo(fullName: String) async throws -> GitHubRepo {
        try await decode(path: "/repos/\(fullName)")
    }

    func openPullCount(fullName: String) async throws -> Int {
        let pulls: [GitHubPullRequest] = try await decode(path: "/repos/\(fullName)/pulls?state=open&per_page=100")
        return pulls.count
    }

    func summary(fullName: String) async throws -> GitHubRepoSummary {
        let repo = try await repo(fullName: fullName)
        async let entriesTask = tree(fullName: fullName, branch: repo.defaultBranch)
        async let changesTask = openPullCount(fullName: fullName)
        let entries = try await entriesTask
        let changes = try? await changesTask
        return GitHubRepoSummary(repo: repo, openChanges: changes, treeEntries: entries)
    }

    func fileContent(fullName: String, path: String, branch: String) async throws -> String? {
        let encodedPath = path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { encodePath(String($0)) }
            .joined(separator: "/")
        do {
            let response: GitHubFileResponse = try await decode(
                path: "/repos/\(fullName)/contents/\(encodedPath)?ref=\(encodePath(branch))"
            )
            guard let content = response.content,
                  response.encoding == nil || response.encoding == "base64" else {
                return nil
            }
            let cleaned = content.replacingOccurrences(of: "\n", with: "")
            guard let data = Data(base64Encoded: cleaned) else { return nil }
            return String(data: data, encoding: .utf8)
        } catch GitHubError.notFound {
            return nil
        }
    }

    func tree(fullName: String, branch: String) async throws -> [GitHubTreeEntry] {
        let response: GitHubTreeResponse = try await decode(
            path: "/repos/\(fullName)/git/trees/\(encodePath(branch))?recursive=1"
        )
        return response.tree
    }

    func commits(fullName: String, branch: String) async throws -> [GitHubCommit] {
        try await decode(
            path: "/repos/\(fullName)/commits?sha=\(encodePath(branch))&per_page=30"
        )
    }

    func workflows(fullName: String) async throws -> [GitHubWorkflow] {
        let response: GitHubWorkflowsResponse = try await decode(
            path: "/repos/\(fullName)/actions/workflows?per_page=100"
        )
        return response.workflows
    }

    func workflowRuns(fullName: String, workflowID: Int, limit: Int = 5) async throws -> [GitHubWorkflowRun] {
        let response: GitHubWorkflowRunsResponse = try await decode(
            path: "/repos/\(fullName)/actions/workflows/\(workflowID)/runs?per_page=\(limit)"
        )
        return response.workflowRuns
    }

    func run(fullName: String, runID: Int) async throws -> GitHubWorkflowRun {
        try await decode(path: "/repos/\(fullName)/actions/runs/\(runID)")
    }

    func artifacts(fullName: String, runID: Int) async throws -> [GitHubArtifact] {
        let response: GitHubArtifactsResponse = try await decode(
            path: "/repos/\(fullName)/actions/runs/\(runID)/artifacts?per_page=100"
        )
        return response.artifacts
    }

    func dispatchWorkflow(fullName: String, workflowID: Int, ref: String) async throws {
        do {
            _ = try await perform(
                path: "/repos/\(fullName)/actions/workflows/\(workflowID)/dispatches",
                method: "POST",
                body: ["ref": ref]
            )
        } catch let error as GitHubError {
            if case .unauthorized = error {
                throw GitHubError.unauthorized(
                    "GitHub не разрешил запуск workflow. Токену нужен доступ Actions: read and write (у classic-токена — scope workflow)."
                )
            }
            throw error
        }
    }

    func downloadArtifact(
        fullName: String,
        artifactID: Int,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Data {
        var request = try makeRequest(
            path: "/repos/\(fullName)/actions/artifacts/\(artifactID)/zip",
            method: "GET",
            body: nil
        )
        request.timeoutInterval = 180
        let downloader = ArtifactDownloader(progress: progress ?? { _ in })

        do {
            return try await downloader.download(request)
        } catch let error as GitHubError {
            throw error
        } catch {
            throw GitHubError.unreachable
        }
    }

    func artifactImportURL(fullName: String, artifactID: Int) async throws -> URL {
        var request = try makeRequest(
            path: "/repos/\(fullName)/actions/artifacts/\(artifactID)/zip",
            method: "GET",
            body: nil
        )
        request.timeoutInterval = 30

        do {
            return try await RedirectResolver().resolve(request)
        } catch RedirectResolverError.httpStatus(let status) {
            if status == 401 || status == 403 {
                throw GitHubError.unauthorized(
                    "GitHub не разрешил скачать артефакт. Токену нужен доступ Actions: read."
                )
            }
            if status == 404 {
                throw GitHubError.notFound
            }
            throw GitHubError.unreachable
        } catch {
            throw GitHubError.unreachable
        }
    }

    private func encodePath(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func decode<T: Decodable>(path: String) async throws -> T {
        let data = try await perform(path: path, method: "GET", body: nil)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw GitHubError.decoding
        }
    }

    private func makeRequest(
        path: String,
        method: String,
        body: [String: Any]?
    ) throws -> URLRequest {
        guard isConfigured else { throw GitHubError.notConfigured }
        guard let url = URL(string: path, relativeTo: Self.apiBase), url.scheme == "https", url.host == "api.github.com", url.user == nil, url.password == nil else {
            throw GitHubError.unreachable
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = method == "GET" ? 30 : 45
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        return request
    }

    private func perform(
        path: String,
        method: String,
        body: [String: Any]?
    ) async throws -> Data {
        let request = try makeRequest(path: path, method: method, body: body)

        let data: Data
        let response: URLResponse
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(pin: nil), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw GitHubError.unreachable
        }

        guard let http = response as? HTTPURLResponse else {
            throw GitHubError.unreachable
        }

        guard (200..<300).contains(http.statusCode) else {
            let apiMessage = (try? JSONDecoder().decode(GitHubAPIError.self, from: data))?.message ?? ""
            if http.statusCode == 404 {
                throw GitHubError.notFound
            }
            if http.statusCode == 401 { throw GitHubError.authenticationRequired }
            if http.statusCode == 403 {
                if apiMessage.localizedCaseInsensitiveContains("workflow") {
                    throw GitHubError.unauthorized(
                        "GitHub не разрешил запуск workflow. Токену нужен доступ Actions: read and write (у classic-токена — scope workflow)."
                    )
                }
                throw GitHubError.unauthorized("")
            }
            throw GitHubError.api(
                http.statusCode,
                "GitHub ответил кодом \(http.statusCode)."
            )
        }

        return data
    }
}
