import SwiftUI

/// The selected project root is the vault; the root book is a small
/// owner-created navigation index, not a new store, account or backup channel.
@MainActor
struct ObsidianSettings: View {
    let api: CodexGateway?
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey("openedchat.selected.project") ?? "openedchat.selected.project") private var selectedProjectID = ""
    @State private var observation: ProjectBookReceipt?
    private var status: ProjectBookReceipt.State? {
        if case let .some(.current(state)) = observation { return state }
        return nil
    }
    @State private var busy = false
    @State private var failed = false
    @State private var receipt = UUID()

    private func tr(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var project: String? {
        if let api {
            guard ProjectLayout.isDirectChild(directory, root: api.cwd), ProjectLayout.path(directory) == directory else { return nil }
            return directory
        }
        if !directory.isEmpty {
            return store.visibleProjects.first(where: { $0.canonical == directory })?.canonical
        }
        let projects = store.visibleProjects
        return (projects.first(where: { $0.id == selectedProjectID }) ?? projects.first)?.canonical
    }
    private var connectionScope: String { api?.nativeAuthScope ?? store.menuReceiptScope }
    private var scope: String { connectionScope + "|" + (project ?? "") }
    private var connected: Bool {
        guard project != nil, !connectionScope.isEmpty else { return false }
        return api.map { $0.ready && $0.isNetworkActive && $0.workspaceToolsSupported } ?? (store.connection != nil && store.isNetworkActive)
    }
    private var stateLabel: String {
        if busy { return tr("Проверяем…", "Checking…", "Перевіряємо…") }
        if project == nil { return tr("Выберите проект", "Select a project", "Оберіть проєкт") }
        if failed { return tr("Не удалось проверить. Проверьте сервер или обновите его.", "Could not verify. Check or update the server.", "Не вдалося перевірити. Перевірте або оновіть сервер.") }
        if observation == .legacy {
            return tr("Сервер поддерживает только старую вложенную папку. Обновите сервер для книги проекта.", "This server only supports the old nested vault. Update it to use the project book.", "Сервер підтримує лише стару вкладену теку. Оновіть сервер для книги проєкту.")
        }
        switch status {
        case .ready: return tr("Книга проекта готова", "Project book ready", "Книга проєкту готова")
        case .absent: return tr("Книга не создана. Нажмите «Подключить книгу» в главном меню «…» списка чатов выбранного проекта.", "Book not created. Tap “Connect book” in the main ellipsis menu on the selected project’s chat list.", "Книгу не створено. Натисніть «Підключити книгу» в головному меню «…» списку чатів вибраного проєкту.")
        case .conflict: return tr("Индекс занят другим файлом или ссылкой. Ничего не изменено.", "The index is occupied by another file or link. Nothing changed.", "Індекс зайнятий іншим файлом або посиланням. Нічого не змінено.")
        default: return tr("Не проверено", "Not verified", "Не перевірено")
        }
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Obsidian",
                                        detail: tr("Весь проект — хранилище Obsidian. Индекс помогает агентам ориентироваться в проекте как в книге: от оглавления к нужным файлам и заметкам. Без приложения, подписки и API-ключей.", "The entire project is the Obsidian vault. Its book index helps agents navigate from the contents to relevant files and notes. No app, subscription or API keys.", "Увесь проєкт — сховище Obsidian. Індекс допомагає агентам орієнтуватися у проєкті як у книзі: від змісту до потрібних файлів і нотаток. Без застосунку, підписки й API-ключів."),
                                        symbol: "note.text", metadata: .service("obsidian"), embeddedInSection: true)
                Label(tr("Встроен и включён по умолчанию во всех движках", "Bundled and enabled by default on all engines", "Вбудований та увімкнений за замовчуванням у всіх рушіях"), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(AppTheme.mint)
                Text(tr("Установка не требуется. На старом сервере обновите движок или каталог OpenCode.", "No separate installation needed. On an older server, update the engine or OpenCode catalog.", "Окреме встановлення не потрібне. На старому сервері оновіть рушій або каталог OpenCode."))
                    .font(.footnote).foregroundStyle(.secondary)
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                if let project {
                    Text(verbatim: ProjectLayout.title(project)).font(.subheadline.weight(.medium))
                    Text(tr("Корень хранилища", "Vault root", "Корінь сховища")).font(.caption.weight(.semibold))
                    Text(verbatim: project).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    Text(tr("Оглавление", "Book index", "Зміст")).font(.caption.weight(.semibold))
                    Text(verbatim: project + "/" + ProjectBookReceipt.indexName)
                        .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Label(stateLabel, systemImage: status == .ready && !failed ? "checkmark.circle.fill" : "info.circle")
                    .font(.subheadline)
                    .foregroundStyle(status == .ready && !failed ? AppTheme.mint : Color.secondary)
            }
            Section(tr("Навыки", "Skills", "Навички")) {
                Text("obsidian-markdown").font(.subheadline.monospaced())
                Text("obsidian-bases").font(.subheadline.monospaced())
                Text("json-canvas").font(.subheadline.monospaced())
            }
            Section {
                Text(tr("В новых проектах книга создаётся автоматически. Для существующего проекта нажмите «Подключить книгу» в главном меню «…» списка чатов выбранного проекта. Агент открывает только нужные главы и файлы. Существующие заметки в obsidian-vault остаются на месте. Новые заметки создаются по просьбе владельца; другие проекты и серверы имеют отдельные хранилища. Обычные настройки резервного копирования (MEGA) действуют и на эти файлы. Не храните секреты в заметках.", "New projects receive a book automatically. For an existing project, choose “Connect book” from the main ellipsis menu on its chat list. Agents open only relevant chapters and files. Existing obsidian-vault notes stay where they are. New notes are created on the owner's request; other projects and servers have separate vaults. Existing project backup settings (MEGA) still apply. Do not store secrets in notes.", "У нових проєктах книга створюється автоматично. Для наявного проєкту натисніть «Підключити книгу» в головному меню «…» списку чатів вибраного проєкту. Агент відкриває лише потрібні розділи й файли. Наявні нотатки в obsidian-vault залишаються на місці. Нові нотатки створюються на прохання власника; інші проєкти й сервери мають окремі сховища. Звичайні налаштування резервного копіювання (MEGA) діють і для цих файлів. Не зберігайте секрети в нотатках."))
                    .font(.footnote).foregroundStyle(.secondary)
                IntegrationDocumentationLink(title: "Obsidian Skills · MIT", destination: URL(string: "https://github.com/obsidianmd/obsidian-skills/tree/43d0e1faa2c671b07264cfd5e2406d6f5745eba5")!)
            }
        }
        .integrationSurface()
        .refreshable { if connected && !busy { await check() } }.navigationTitle("Obsidian").navigationBarTitleDisplayMode(.inline)
        .task(id: scope) {
            receipt = UUID(); busy = false; failed = false; observation = nil
            await check()
        }
    }

    private func check() async {
        guard connected, !busy, let project, !Task.isCancelled else { onObserved?(.unverified); return }
        let expected = scope, auth = connectionScope, current = UUID()
        receipt = current; busy = true; failed = false
        defer { if receipt == current { busy = false } }
        do {
            let result: ProjectBookReceipt
            if let api {
                guard api.nativeAuthScope == auth, scope == expected else { throw CancellationError() }
                let params: CodexJSON = ["project": project, "action": "status"]
                let response = try await api.call("workspace/obsidianVault", params, allowWakeRetry: false)
                guard let parsed = ProjectBookReceipt.parse(project: project, response: response) else { throw WorkspaceError.unavailable }
                result = parsed
            } else {
                result = try await store.obsidianVault(project: project, enable: false, expectedScope: auth)
            }
            guard scope == expected, receipt == current, !Task.isCancelled else { return }
            observation = result
            onObserved?(result == .current(.ready) ? .configured : result == .current(.absent) ? .notConfigured : .unverified)
        } catch {
            guard scope == expected, receipt == current, !Task.isCancelled else { return }
            failed = true; observation = nil; onObserved?(.unverified)
        }
    }
}
