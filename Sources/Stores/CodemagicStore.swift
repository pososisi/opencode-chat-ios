import Foundation

@MainActor
final class CodemagicStore: ObservableObject {
    static let shared = CodemagicStore()

    @Published private(set) var token: String?
    @Published private(set) var appID: String
    @Published private(set) var appName: String
    @Published private(set) var workflowID: String
    @Published private(set) var branch: String
    @Published private(set) var apps: [CodemagicApp] = []
    @Published var isBusy = false
    @Published var errorMessage: String?

    private let tokenKey = "codemagic.token"
    private let appIDKey = "codemagic.app.id"
    private let appNameKey = "codemagic.app.name"
    private let workflowKey = "codemagic.workflow.id"
    private let branchKey = "codemagic.branch"

    private init() {
        token = KeychainStore.read(tokenKey)
        appID = UserDefaults.standard.string(forKey: appIDKey) ?? ""
        appName = UserDefaults.standard.string(forKey: appNameKey) ?? ""
        workflowID = UserDefaults.standard.string(forKey: workflowKey) ?? ""
        branch = UserDefaults.standard.string(forKey: branchKey) ?? "main"
    }

    var isConfigured: Bool {
        isConnected
            && !appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !workflowID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isConnected: Bool {
        guard let token else { return false }
        return !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var displayName: String {
        let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return appID.isEmpty ? "Codemagic" : appID
    }

    private var client: CodemagicClient? {
        guard let token else { return nil }
        return CodemagicClient(token: token)
    }

    func connect(
        token rawToken: String,
        appID rawAppID: String,
        workflowID rawWorkflow: String,
        branch rawBranch: String
    ) async -> Bool {
        let trimmedToken = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedApp = rawAppID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedWorkflow = rawWorkflow.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBranch = rawBranch.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedToken.isEmpty else {
            errorMessage = "Вставьте Codemagic API token."
            return false
        }
        guard !trimmedApp.isEmpty else {
            errorMessage = "Укажите App ID приложения Codemagic."
            return false
        }
        guard !trimmedWorkflow.isEmpty else {
            errorMessage = "Укажите workflow ID из codemagic.yaml."
            return false
        }
        guard !trimmedBranch.isEmpty else {
            errorMessage = "Укажите ветку для сборки."
            return false
        }

        let candidate = CodemagicClient(token: trimmedToken)
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            let loadedApps = try await candidate.apps()
            token = trimmedToken
            appID = trimmedApp
            workflowID = trimmedWorkflow
            branch = trimmedBranch
            apps = loadedApps
            appName = loadedApps.first { $0.id == trimmedApp }?.name ?? ""

            KeychainStore.save(trimmedToken, for: tokenKey)
            UserDefaults.standard.set(appID, forKey: appIDKey)
            UserDefaults.standard.set(appName, forKey: appNameKey)
            UserDefaults.standard.set(workflowID, forKey: workflowKey)
            UserDefaults.standard.set(branch, forKey: branchKey)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func loadApps() async {
        guard let client else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            apps = try await client.apps()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func disconnect() {
        token = nil
        appID = ""
        appName = ""
        workflowID = ""
        branch = "main"
        apps = []
        errorMessage = nil
        KeychainStore.delete(tokenKey)
        UserDefaults.standard.removeObject(forKey: appIDKey)
        UserDefaults.standard.removeObject(forKey: appNameKey)
        UserDefaults.standard.removeObject(forKey: workflowKey)
        UserDefaults.standard.removeObject(forKey: branchKey)
    }

    func startBuild() async throws -> CodemagicBuildLink {
        guard isConfigured, let client else {
            throw CodemagicError.notConfigured
        }

        let buildID = try await client.startBuild(
            appID: appID,
            workflowID: workflowID,
            branch: branch
        )
        return CodemagicBuildLink(
            id: buildID,
            url: CodemagicClient.buildURL(appID: appID, buildID: buildID)
        )
    }
}
