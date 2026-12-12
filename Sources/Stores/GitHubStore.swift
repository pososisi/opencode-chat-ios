import Foundation

@MainActor
final class GitHubStore: ObservableObject {
    static let shared = GitHubStore()

    @Published private(set) var token: String?
    @Published private(set) var tokenLabel: String
    @Published private(set) var login: String?
    @Published private(set) var repos: [GitHubRepo] = []
    @Published private(set) var projectRepos: [String: String] = [:]
    @Published var isBusy = false
    @Published var errorMessage: String?

    private let tokenKey = "github.token"
    private let labelKey = "github.token.label"
    private let loginKey = "github.login"
    private let mapKey = "github.project.repos"

    private init() {
        token = KeychainStore.read(tokenKey)
        tokenLabel = UserDefaults.standard.string(forKey: labelKey) ?? "GitHub token"
        login = UserDefaults.standard.string(forKey: loginKey)
        projectRepos = UserDefaults.standard.dictionary(forKey: mapKey) as? [String: String] ?? [:]
    }

    var isConnected: Bool {
        token != nil
    }

    var isConfigured: Bool {
        guard let token else { return false }
        return !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var permissionMessage: String {
        "Нет разрешения в «\(tokenLabel)»"
    }

    private var client: GitHubClient? {
        guard let token else { return nil }
        return GitHubClient(token: token)
    }

    func connect(token rawToken: String, label: String) async -> Bool {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Вставьте GitHub token."
            return false
        }

        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = name.isEmpty ? "GitHub token" : name
        let candidate = GitHubClient(token: trimmed)

        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            let user = try await candidate.user()
            let loadedRepos = try await candidate.repos()
            token = trimmed
            tokenLabel = resolvedLabel
            login = user.login
            repos = loadedRepos
            KeychainStore.save(trimmed, for: tokenKey)
            UserDefaults.standard.set(resolvedLabel, forKey: labelKey)
            UserDefaults.standard.set(user.login, forKey: loginKey)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func disconnect() {
        token = nil
        login = nil
        repos = []
        projectRepos = [:]
        errorMessage = nil
        KeychainStore.delete(tokenKey)
        UserDefaults.standard.removeObject(forKey: labelKey)
        UserDefaults.standard.removeObject(forKey: loginKey)
        UserDefaults.standard.removeObject(forKey: mapKey)
    }

    func refreshRepos() async {
        guard let client else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            repos = try await client.repos()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func repo(for project: Project?) -> String? {
        guard let project else { return nil }
        return projectRepos[project.canonical] ?? projectRepos[project.id]
    }

    func defaultBranch(for repo: String) async -> String {
        if let cached = repos.first(where: { $0.fullName == repo }) {
            return cached.defaultBranch
        }
        guard let client else { return "main" }
        return (try? await client.repo(fullName: repo))?.defaultBranch ?? "main"
    }

    func fileContent(repo: String, path: String, branch: String) async throws -> String? {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.fileContent(fullName: repo, path: path, branch: branch)
    }

    func bind(project: Project, repo: String?) {
        let previous = projectRepos[project.canonical] ?? projectRepos[project.id]
        if let repo, !repo.isEmpty {
            projectRepos[project.canonical] = repo
        } else {
            projectRepos.removeValue(forKey: project.canonical)
            projectRepos.removeValue(forKey: project.id)
        }
        UserDefaults.standard.set(projectRepos, forKey: mapKey)

        if previous != repo {
            CodemagicStore.shared.disconnect(project: project)
        }
    }

    func backupJSON() -> [String: Any] {
        [
            "token": token ?? "",
            "tokenLabel": tokenLabel,
            "login": login ?? "",
            "projectRepos": projectRepos
        ]
    }

    func restore(from payload: [String: Any]) {
        let restoredToken = (payload["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !restoredToken.isEmpty {
            token = restoredToken
            KeychainStore.save(restoredToken, for: tokenKey)
        }
        let label = (payload["tokenLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !label.isEmpty {
            tokenLabel = label
            UserDefaults.standard.set(label, forKey: labelKey)
        }
        let restoredLogin = (payload["login"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !restoredLogin.isEmpty {
            login = restoredLogin
            UserDefaults.standard.set(restoredLogin, forKey: loginKey)
        }
        if let repos = payload["projectRepos"] as? [String: String] {
            projectRepos = repos
            UserDefaults.standard.set(repos, forKey: mapKey)
        }
    }

    func unbind(project: Project) {
        bind(project: project, repo: nil)
    }

    func summary(for fullName: String) async throws -> GitHubRepoSummary {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.summary(fullName: fullName)
    }

    func tree(for fullName: String, branch: String) async throws -> [GitHubTreeEntry] {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.tree(fullName: fullName, branch: branch)
    }

    func commits(for fullName: String, branch: String) async throws -> [GitHubCommit] {
        guard let client else { throw GitHubError.notConfigured }
        return try await client.commits(fullName: fullName, branch: branch)
    }
}
