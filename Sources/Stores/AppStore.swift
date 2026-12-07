import Combine
import Foundation

@MainActor
final class AppStore: ObservableObject {
    @Published var projects: [Project] = [] { didSet { persist() } }
    @Published var providers: [ModelProvider] = [] { didSet { persist() } }
    @Published var cloudEnabled: Bool = false { didSet { persist() } }

    private struct PersistedState: Codable {
        var projects: [Project]
        var providers: [ModelProvider]
        var cloudEnabled: Bool
    }

    private let fileURL: URL

    init() {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        fileURL = directory.appendingPathComponent("opencode-chat-state.json")

        load()

        if projects.isEmpty {
            projects = [Project(name: "Новый чат")]
        }

        if providers.isEmpty {
            providers = [
                ModelProvider(
                    name: "OpenAI",
                    baseURL: "https://api.openai.com/v1",
                    models: ["gpt-4o", "gpt-4o-mini"]
                )
            ]
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data)
        else { return }

        projects = state.projects
        providers = state.providers
        cloudEnabled = state.cloudEnabled
    }

    private func persist() {
        let state = PersistedState(projects: projects, providers: providers, cloudEnabled: cloudEnabled)
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func project(id: UUID) -> Project? {
        projects.first { $0.id == id }
    }

    @discardableResult
    func createProject(name: String = "Новый чат") -> Project {
        let project = Project(name: uniqueName(base: name))
        projects.insert(project, at: 0)
        return project
    }

    private func uniqueName(base: String) -> String {
        var candidate = base
        var index = 2
        while projects.contains(where: { $0.name == candidate }) {
            candidate = "\(base) \(index)"
            index += 1
        }
        return candidate
    }

    func rename(_ projectID: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = projects.firstIndex(where: { $0.id == projectID })
        else { return }

        projects[index].name = trimmed
        projects[index].updatedAt = Date()
    }

    func delete(_ projectID: UUID) {
        projects.removeAll { $0.id == projectID }
    }

    func append(_ message: ChatMessage, to projectID: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[index].messages.append(message)
        projects[index].updatedAt = Date()
        projects.sort { $0.updatedAt > $1.updatedAt }
    }

    func send(text: String, to projectID: UUID) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        append(ChatMessage(role: .user, text: trimmed), to: projectID)

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self else { return }

            let reply = "Это первая версия OpenCode Chat. Провайдеры и облачная память уже в настройках, подключение настоящих API — следующий шаг."
            self.append(ChatMessage(role: .assistant, text: reply), to: projectID)
        }
    }

    func provider(id: UUID) -> ModelProvider? {
        providers.first { $0.id == id }
    }

    @discardableResult
    func addProvider(name: String, baseURL: String = "") -> ModelProvider {
        let provider = ModelProvider(name: name, baseURL: baseURL)
        providers.append(provider)
        return provider
    }

    func update(_ provider: ModelProvider) {
        guard let index = providers.firstIndex(where: { $0.id == provider.id }) else { return }
        providers[index] = provider
    }

    func deleteProvider(_ id: UUID) {
        providers.removeAll { $0.id == id }
    }

    func addModels(_ models: [String], to providerID: UUID) {
        guard let index = providers.firstIndex(where: { $0.id == providerID }) else { return }

        let existing = Set(providers[index].models.map { $0.lowercased() })
        let newModels = models.filter { !existing.contains($0.lowercased()) }
        providers[index].models.append(contentsOf: newModels)
        providers[index].models.sort()
    }

    func removeModel(_ model: String, from providerID: UUID) {
        guard let index = providers.firstIndex(where: { $0.id == providerID }) else { return }
        providers[index].models.removeAll { $0 == model }
    }
}
