import SwiftUI

/// Only the current protocol's verified absent receipt enables the menu
/// action. A user action permits one create after a fresh read-only check.
@MainActor
final class ChatProjectBookMenuState: ObservableObject {
    @Published private(set) var observation: ChatProjectBookObservation?
    @Published var confirmation: ChatProjectBookScope?
    @Published var showingConfirmation = false
    @Published var issue: String?
    @Published private(set) var connecting = false
    private var generation = UUID()
    private var checking: ChatProjectBookScope?
    private var lastChecked: Date?

    typealias Current = @MainActor (ChatProjectBookScope) -> Bool
    typealias Request = @MainActor (ChatProjectBookScope, Bool) async throws -> ProjectBookReceipt

    func reset() {
        generation = UUID(); checking = nil; lastChecked = nil
        observation = nil; cancelConfirmation(); issue = nil; connecting = false
    }

    func append(to tree: inout NativeMenuTree, scope: ChatProjectBookScope?, enabled: Bool, current: @escaping Current) {
        guard let scope, observation?.canConnect(in: scope) == true, !connecting, current(scope) else { return }
        tree.item("project.obsidian.connect", CatalogLanguage.text("Подключить книгу", "Connect book", "Підключити книгу"),
                  symbol: "book.closed", enabled: enabled) { [weak self] in
            guard let self, enabled, current(scope), self.observation?.canConnect(in: scope) == true, !self.connecting else { return }
            self.confirmation = scope
            self.showingConfirmation = true
        }
    }

    func cancelConfirmation() {
        confirmation = nil; showingConfirmation = false
    }

    func refresh(scope: ChatProjectBookScope?, current: @escaping Current, request: @escaping Request, menu: Bool = false) async {
        guard !Task.isCancelled else { return }
        guard let scope else { if !menu { reset() }; return }
        // A cancelled or late task from a prior menu cannot clear the
        // newly selected project's observation or confirmation.
        guard current(scope) else { return }
        if observation?.scope != scope && checking != scope { reset() }
        guard !connecting, checking != scope else { return }
        if menu, observation?.scope == scope, let lastChecked, Date().timeIntervalSince(lastChecked) < 2 { return }
        let token = UUID(); generation = token; checking = scope
        defer { if generation == token { checking = nil } }
        do {
            let result = try await request(scope, false)
            guard generation == token, current(scope), !Task.isCancelled else { return }
            let next = ChatProjectBookObservation(scope: scope, receipt: result)
            if observation != next { observation = next }
            lastChecked = Date()
            if result != .current(.absent) { cancelConfirmation() }
        } catch {
            guard generation == token, current(scope), !Task.isCancelled else { return }
            observation = nil; cancelConfirmation(); lastChecked = nil
        }
    }

    func confirm(_ scope: ChatProjectBookScope, current: @escaping Current, request: @escaping Request) {
        // Consume the one-time scope-bound authorization synchronously,
        // before the system alert dismisses or a second callback can run.
        guard confirmation == scope else { return }
        guard current(scope), !connecting, observation?.canConnect(in: scope) == true else {
            cancelConfirmation(); return
        }
        cancelConfirmation()
        let token = UUID(); generation = token; checking = nil; connecting = true
        Task { @MainActor in
            await create(scope, token: token, current: current, request: request)
        }
    }

    private func create(_ scope: ChatProjectBookScope, token: UUID, current: @escaping Current, request: @escaping Request) async {
        defer { if generation == token { connecting = false } }
        guard generation == token, current(scope), !Task.isCancelled else { return }
        do {
            // Recheck at commit time: another chat, Workspace import or
            // server may already have created the book while the menu was open.
            let status = try await request(scope, false)
            guard generation == token, current(scope), !Task.isCancelled else { return }
            observation = .init(scope: scope, receipt: status); lastChecked = Date()
            guard status == .current(.absent) else { return }
            let result = try await request(scope, true)
            guard generation == token, current(scope), !Task.isCancelled else { return }
            observation = .init(scope: scope, receipt: result); lastChecked = Date()
            if result != .current(.ready) {
                issue = CatalogLanguage.text("Книга проекта не подтверждена. Проверьте сервер.", "The project book was not confirmed. Check the server.", "Книгу проєкту не підтверджено. Перевірте сервер.")
            }
        } catch {
            guard generation == token, current(scope), !Task.isCancelled else { return }
            observation = nil; lastChecked = nil
            issue = CatalogLanguage.text("Не удалось подключить Obsidian. Проверьте сервер или обновите его.", "Could not connect Obsidian. Check or update the server.", "Не вдалося підключити Obsidian. Перевірте або оновіть сервер.")
        }
    }
}

@MainActor
struct ChatProjectBookMenuControls: ViewModifier {
    @ObservedObject var state: ChatProjectBookMenuState
    let scope: ChatProjectBookScope?
    let current: ChatProjectBookMenuState.Current
    let request: ChatProjectBookMenuState.Request

    func body(content: Content) -> some View {
        content
            .task(id: scope) { await state.refresh(scope: scope, current: current, request: request) }
            .onDisappear { state.reset() }
            .alert(CatalogLanguage.text("Создать книгу проекта?", "Create project book?", "Створити книгу проєкту?"),
                   isPresented: $state.showingConfirmation) {
                Button(CatalogLanguage.text("Создать", "Create", "Створити")) {
                    if let expected = state.confirmation {
                        // SwiftUI dismisses alerts automatically; capture the
                        // scope and consume the authorization synchronously.
                        state.confirm(expected, current: current, request: request)
                    }
                }
                Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати"), role: .cancel) { state.cancelConfirmation() }
            } message: {
                Text(CatalogLanguage.text("В корне выбранного проекта будет создан только OPENED-PROJECT-BOOK.md. Существующие файлы и заметки не изменятся.", "Only OPENED-PROJECT-BOOK.md will be created in the selected project. Existing notes and files stay unchanged.", "У корені вибраного проєкту буде створено лише OPENED-PROJECT-BOOK.md. Наявні файли й нотатки не зміняться."))
            }
            .alert("Obsidian", isPresented: Binding(get: { state.issue != nil },
                                                    set: { if !$0 { state.issue = nil } })) {
                Button("OK", role: .cancel) { state.issue = nil }
            } message: { Text(state.issue ?? "") }
    }
}
