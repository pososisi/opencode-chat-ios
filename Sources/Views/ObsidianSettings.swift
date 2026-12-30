import SwiftUI

/// A fixed folder inside the currently selected project, not a global memory
/// store, desktop app, Obsidian account or new backup channel.
@MainActor
struct ObsidianSettings: View {
    let api: CodexGateway?
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil

    @EnvironmentObject private var store: AppStore
    @AppStorage(EngineRegistry.shared.activeProfile?.storageKey("openedchat.selected.project") ?? "openedchat.selected.project") private var selectedProjectID = ""
    @State private var status: String?
    @State private var busy = false
    @State private var failed = false
    @State private var receipt = UUID()
    @State private var confirmationScope: String?
    @State private var confirm = false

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
        switch status {
        case "ready": return tr("Папка найдена", "Vault folder found", "Теку знайдено")
        case "absent": return tr("Папка не создана", "Vault folder not created", "Теку не створено")
        case "conflict": return tr("Имя занято файлом или ссылкой. Ничего не изменено.", "Name occupied by a file or link. Nothing changed.", "Назва зайнята файлом або посиланням. Нічого не змінено.")
        default: return tr("Не проверено", "Not verified", "Не перевірено")
        }
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Obsidian",
                                        detail: tr("Общая записная книжка агентов одного проекта. Работает на сервере без приложения, подписки и API-ключей.", "A shared notebook for agents in one project. Runs on the server without an app, subscription or API keys.", "Спільний записник агентів одного проєкту. Працює на сервері без застосунку, підписки й API-ключів."),
                                        symbol: "note.text", metadata: .service("obsidian"))
            }
            Section {
                if let project {
                    Text(verbatim: ProjectLayout.title(project)).font(.subheadline.weight(.medium))
                    Text(verbatim: project + "/obsidian-vault/").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Label(stateLabel, systemImage: status == "ready" && !failed ? "checkmark.circle.fill" : "info.circle")
                    .font(.subheadline)
                    .foregroundStyle(status == "ready" && !failed ? AppTheme.mint : Color.secondary)
                if status == "absent", !failed {
                    Button {
                        confirmationScope = scope
                        confirm = true
                    } label: {
                        IntegrationCredentialActionLabel(title: tr("Создать папку Obsidian", "Create Obsidian folder", "Створити теку Obsidian"), busy: busy)
                    }.nativeStretchActionButton().tint(AppTheme.accent).disabled(!connected || busy)
                }
                Button { Task { await check(enable: false) } } label: {
                    Label(tr("Проверить состояние", "Check status", "Перевірити стан"), systemImage: "arrow.clockwise")
                }.disabled(!connected || busy)
            }
            Section(tr("Навыки", "Skills", "Навички")) {
                Text("obsidian-markdown").font(.subheadline.monospaced())
                Text("obsidian-bases").font(.subheadline.monospaced())
                Text("json-canvas").font(.subheadline.monospaced())
            }
            Section {
                Text(tr("Заметки создаются по просьбе владельца. Агент читает только нужные записи. Другие проекты и серверы имеют отдельные папки. Обычные настройки резервного копирования проекта (MEGA) действуют и на эти файлы. Не храните секреты в заметках.", "Notes are saved on the owner's request; agents read only relevant notes. Other projects and servers have separate folders. Existing project backup settings (MEGA) also apply to these files. Do not store secrets in notes.", "Нотатки створюються на прохання власника. Агент читає лише потрібні записи. Інші проєкти й сервери мають окремі теки. Звичайні налаштування резервного копіювання проєкту (MEGA) діють і для цих файлів. Не зберігайте секрети в нотатках."))
                    .font(.footnote).foregroundStyle(.secondary)
                IntegrationDocumentationLink(title: "Obsidian Skills · MIT", destination: URL(string: "https://github.com/obsidianmd/obsidian-skills/tree/43d0e1faa2c671b07264cfd5e2406d6f5745eba5")!)
            }
        }
        .integrationSurface().navigationTitle("Obsidian").navigationBarTitleDisplayMode(.inline)
        .task(id: scope) {
            receipt = UUID(); busy = false; failed = false; status = nil
            confirmationScope = nil
            await check(enable: false)
        }
        .alert(tr("Создать папку Obsidian?", "Create Obsidian folder?", "Створити теку Obsidian?"), isPresented: $confirm) {
            Button(tr("Создать", "Create", "Створити")) {
                let expected = confirmationScope
                confirmationScope = nil
                if expected == scope { Task { await check(enable: true, confirmedScope: expected) } }
            }
            Button(tr("Отмена", "Cancel", "Скасувати"), role: .cancel) { confirmationScope = nil }
        } message: {
            Text(tr("Будет создана только пустая папка obsidian-vault в выбранном проекте. Существующие файлы не изменяются.", "Only an empty obsidian-vault folder in the selected project will be created. Existing files are not changed.", "Буде створено лише порожню теку obsidian-vault в обраному проєкті. Наявні файли не змінюються."))
        }
    }

    private func check(enable: Bool, confirmedScope: String? = nil) async {
        guard connected, !busy, let project, !Task.isCancelled else { onObserved?(.unverified); return }
        let expected = scope, auth = connectionScope, current = UUID()
        guard !enable || (confirmedScope == expected && status == "absent") else { return }
        receipt = current; busy = true; failed = false
        defer { if receipt == current { busy = false } }
        do {
            let result: String
            if let api {
                guard api.nativeAuthScope == auth, scope == expected else { throw CancellationError() }
                var params: CodexJSON = ["project": project, "action": enable ? "enable" : "status"]
                if enable { params["confirmed"] = true }
                let response = try await api.call("workspace/obsidianVault", params, allowWakeRetry: false)
                guard response["project"] as? String == project, response["path"] as? String == project + "/obsidian-vault",
                      let value = response["state"] as? String else { throw WorkspaceError.unavailable }
                result = value
            } else {
                result = try await store.obsidianVault(project: project, enable: enable, expectedScope: auth)
            }
            guard scope == expected, receipt == current, !Task.isCancelled else { return }
            guard ["ready", "absent", "conflict"].contains(result) else { throw WorkspaceError.unavailable }
            status = result
            onObserved?(result == "ready" ? .configured : result == "absent" ? .notConfigured : .unverified)
        } catch {
            guard scope == expected, receipt == current, !Task.isCancelled else { return }
            failed = true; status = nil; onObserved?(.unverified)
        }
    }
}
