import SwiftUI

struct OpenedMenuCard: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let request: OpenedMenuRequest
    let project: Project?
    let api: CodexGateway?
    let directory: String
    let sessionID: String
    let onCatalog: (String) -> Void

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @State private var showSettings = false
    @State private var showBindSheet = false
    @State private var verified: String?
    @State private var previous: String?
    @State private var working = false
    @State private var status: String?
    @State private var complete = false
    @State private var resultForAgent: String?
    @State private var baseline: OpenedMenuReceipt.State?
    @State private var openedScope: String?
    @State private var openedService: String?
    @State private var xtoolObserved: OpenedMenuReceipt.State?
    @State private var matchedPlugin = false
    private var receiptScope: String { api?.menuReceiptScope ?? store.menuReceiptScope }

    private func tr(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    private var includePlugins: Bool { api == nil || api?.engineID == "codex" }
    private var service: String { request.service ?? (request.action == "github-bind" ? "github" : "codemagic") }
    private var title: String {
        if service == "plugins" && !includePlugins { return tr("Недоступное меню", "Unavailable menu", "Недоступне меню") }
        if let plugin = request.plugin { return plugin }
        switch request.action {
        case "list": return tr("Доступные меню", "Available menus", "Доступні меню")
        case "github-bind": return tr("Привязать GitHub", "Link GitHub", "Прив'язати GitHub")
        case "codemagic-bind": return tr("Подключить проект к Codemagic", "Connect project to Codemagic", "Підключити проєкт до Codemagic")
        default: return [
            "telegram": "Telegram", "accounts": tr("Аккаунты", "Accounts", "Акаунти"), "github": "GitHub", "codemagic": "Codemagic", "xtool": "xtool", "context-mode": "Context Mode", "graphify": "Graphify", "obsidian": "Obsidian", "agent-skills": "Agent Skills", "egm-review": "Elephant Goldfish", "context7": "Context7", "playwright-cli": "Playwright CLI", "chrome-devtools": "Chrome DevTools", "cli-hub": "CLI", "open-ui": "Open UI", "exa": "Exa", "brave": "Brave Search",
            "tavily": "Tavily", "perplexity": "Perplexity", "firecrawl": "Firecrawl", "steel": "Steel", "openai": "OpenAI",
            "openai-voice": "OpenAI Voice", "cloudflare": "Cloudflare", "stability": "Stability AI", "recraft": "Recraft",
            "gemini": "Google Gemini", "openrouter-images": "OpenRouter Images", "juice": "Juice", "groq": "Groq",
            "speechmatics": "Speechmatics", "deepgram": "Deepgram", "tinyasr": "TinyASR", "assemblyai": "AssemblyAI", "apple-voice": "Apple", "elevenlabs": "ElevenLabs", "supertonic": "Supertonic 3", "azure-speech": "Azure Speech", "models": tr("Модели", "Models", "Моделі"),
            "integrations": tr("Интеграции", "Integrations", "Інтеграції"), "mcp": tr("Инструменты MCP", "MCP tools", "Інструменти MCP"),
            "plugins": api == nil ? tr("Инструменты MCP", "MCP tools", "Інструменти MCP") : tr("GPT-плагины", "GPT plugins", "GPT-плагіни"), "voice": tr("Голос", "Voice", "Голос"),
            "search": tr("Веб-поиск и браузер", "Web search & browser", "Вебпошук і браузер"), "images": tr("Изображения", "Images", "Зображення"),
            "design": tr("Дизайн", "Design", "Дизайн"), "development": tr("Разработка", "Development", "Розробка"), "builds": tr("Сборка", "Builds", "Збірка")
        ][service] ?? service
        }
    }

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                IntegrationBrandBadge(name: title, symbol: request.action == "list" ? "list.bullet.rectangle" : "puzzlepiece.extension")
                VStack(alignment: .leading, spacing: 4) {
                    ChatWordText(title, field: "menu.\(service).\(request.action).title").font(.headline)
                    ChatWordText(tr("Запрос агента · подтверждение владельца", "Agent proposal · owner confirmation", "Запит агента · підтвердження власника"), field: "menu.\(service).\(request.action).62")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if request.action == "github-bind" {
                Text(verbatim: request.repo ?? "").font(.subheadline.monospaced()).textSelection(.enabled)
                Text(verbatim: project?.canonical ?? tr("Проект не выбран", "No project selected", "Проєкт не вибрано"))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                if let project, let existing = github.repo(for: project) {
                    Text(verbatim: tr("Текущая привязка: ", "Current link: ", "Поточна прив'язка: ") + existing)
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let verified {
                    Text(verbatim: tr("Доступ подтверждён: ", "Access verified: ", "Доступ підтверджено: ") + verified)
                        .font(.caption.weight(.medium)).foregroundStyle(AppTheme.mint)
                    if previous != nil && previous != verified {
                        ChatWordText(tr("Замена привязки также отключит связанную настройку Codemagic.", "Replacing the link also disconnects its Codemagic association.", "Заміна прив'язки також від'єднає пов'язане налаштування Codemagic."), field: "menu.\(service).\(request.action).78")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if request.action == "list" {
                Text(verbatim: OpenedMenuRequest.services.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                Text(verbatim: tr("Разделы: ", "Sections: ", "Розділи: ") +
                     OpenedMenuRequest.settings.filter { includePlugins || $0 != "plugins" }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                ChatWordText(tr("Команды: открыть настройки, подключить сервис, привязать GitHub или Codemagic.", "Actions: open settings, connect a service, link GitHub or Codemagic.", "Команди: відкрити налаштування, підключити сервіс, прив'язати GitHub або Codemagic."), field: "menu.\(service).\(request.action).88")
                    .font(.caption)
                ChatWordText(tr("Список будет добавлен в черновик. Вы отправляете его сами.", "The list is added to your draft. You send it yourself.", "Список буде додано до чернетки. Ви надсилаєте його самі."), field: "menu.\(service).\(request.action).90")
                    .font(.caption)
            } else if request.action == "codemagic-bind" {
                Text(verbatim: project?.canonical ?? tr("Проект не выбран", "No project selected", "Проєкт не вибрано"))
                    .font(.caption).foregroundStyle(.secondary)
                ChatWordText(tr("Откроется настройка проекта. Сборка не запускается.", "Opens project setup without starting a build.", "Відкриється налаштування проєкту. Збірку не запущено."), field: "menu.\(service).\(request.action).95")
                    .font(.caption)
            } else if service == "telegram" {
                Label(tr("Создайте отдельный аккаунт для агента. Не передавайте tdata или коды входа в чат.", "Create a separate account for the agent. Never send tdata or login codes into chat.", "Створіть окремий акаунт для агента. Не передавайте tdata чи коди входу в чат."), systemImage: "exclamationmark.shield")
                    .font(.caption).foregroundStyle(AppTheme.accent)
            } else {
                ChatWordText(tr("Откроются настройки. Ключи и подключения остаются под вашим контролем.", "Opens settings. You control keys and connections.", "Відкриються налаштування. Ключі та підключення під вашим контролем."), field: "menu.\(service).\(request.action).98")
                    .font(.caption)
            }
            if let status { Text(verbatim: status).font(.caption).foregroundStyle(complete ? AppTheme.mint : .secondary) }
            if !complete { buttons }
            if let resultForAgent {
                ChatWordText(tr("Статус сохранён в контексте чата для следующего запроса.", "Status saved to this chat for the next agent turn.", "Статус збережено в контексті чату для наступного запиту."), field: "menu.\(service).\(request.action).104")
                    .font(.caption2).foregroundStyle(.secondary)
                Button {
                    // Optionally prepare a message for an immediate answer;
                    // normal result delivery is session context, not a paid turn.
                    onCatalog(resultForAgent)
                } label: {
                    Label(tr("Передать результат агенту", "Share result with agent", "Передати результат агенту"), systemImage: "text.badge.checkmark")
                        .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity)
                }.nativeStretchActionButton(prominent: false).tint(AppTheme.accent)
            }
        }
        .padding(14)
        .chatIntegrationSurface()
        .sheet(isPresented: $showSettings, onDismiss: finishSettings) {
            NavigationStack {
                OpenedMenuDestination(service: service, api: api, directory: directory, plugin: request.plugin,
                                      onPluginMatched: { state in
                                          if !matchedPlugin { baseline = state }
                                          matchedPlugin = true
                                      },
                                      onXtoolObserved: { xtoolObserved = $0 })
                    .background(AppBackdrop())
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showSettings = false } label: { Text(L10n.text("Закрыть")).accentActionForeground(minimumContrast: 4.5) }
                        }
                    }
            }
        }
        .sheet(isPresented: $showBindSheet, onDismiss: finishSettings) {
            if let project {
                CodemagicConnectSheet(project: project, sessionID: nil, syncOpenCodeInstructions: api == nil)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if request.action == "github-bind" {
            if !github.isConfigured {
                action(tr("Настроить GitHub", "Set up GitHub", "Налаштувати GitHub"), symbol: "gearshape") { beginSettings() }
            } else if verified == nil {
                action(tr("Проверить доступ", "Verify access", "Перевірити доступ"), symbol: "checkmark.shield") { verify() }
                    .disabled(project == nil || working)
            } else {
                action(tr("Подтвердить привязку", "Confirm link", "Підтвердити прив'язку"), symbol: "link") { bind() }
                    .disabled(working)
            }
        } else if request.action == "list" {
            action(tr("Добавить список в черновик", "Add list to draft", "Додати список до чернетки"), symbol: "text.badge.plus") {
                onCatalog(OpenedMenuRequest.catalog(engine: api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode")))
                complete = true
                status = tr("Добавлено в черновик", "Added to draft", "Додано до чернетки")
            }
        } else if request.action == "codemagic-bind" {
            action(tr("Открыть подключение", "Open connection setup", "Відкрити підключення"), symbol: "link") { beginSettings(binding: true) }
                .disabled(project == nil)
        } else if service == "plugins" && !includePlugins {
            Text(verbatim: tr("Недоступно для этого движка", "Unavailable for this engine", "Недоступно для цього рушія"))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            action(tr("Открыть настройки", "Open settings", "Відкрити налаштування"), symbol: "gearshape") { beginSettings() }
        }
        Button {
            complete = true
            status = tr("Пропущено", "Dismissed", "Пропущено")
            if request.action != "list" {
                let target = ["github-bind", "codemagic-bind"].contains(request.action) ? request.action : service
                publishReceipt(service: target, state: .canceled, scope: receiptScope, plugin: target == "cli-hub" ? request.plugin : nil)
            }
        } label: {
            Text(verbatim: tr("Отмена", "Cancel", "Скасувати"))
                .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity)
        }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(working)
    }

    private func action(_ title: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack {
                if working { ProgressView().controlSize(.small) }
                else { Image(systemName: symbol) }
                Text(verbatim: title)
            }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
        }.nativeStretchActionButton().tint(AppTheme.accent).disabled(working)
    }

    private func beginSettings(binding: Bool = false) {
        guard !working else { return }
        status = nil
        resultForAgent = nil
        xtoolObserved = nil
        matchedPlugin = false
        let target = binding ? "codemagic-bind" : service
        baseline = OpenedMenuEvidence.localSnapshot(service: target, project: project, api: api, store: store)?.state
        openedScope = receiptScope
        openedService = target
        if binding { showBindSheet = true }
        else { showSettings = true }
    }

    private func finishSettings() {
        guard let target = openedService, let scope = openedScope else { return }
        openedService = nil
        openedScope = nil
        let before = baseline
        baseline = nil
        working = true
        Task { @MainActor in
            defer { working = false }
            guard scope == receiptScope else {
                status = tr("Соединение изменилось; статус не подтверждён.", "Connection changed; status not verified.", "З’єднання змінилося; статус не підтверджено.")
                return
            }
            if target == "plugins", let slug = request.plugin {
                let live: OpenedMenuReceipt.State?
                if let api { live = await OpenedNamedPluginLookup.state(slug, api: api) }
                else { live = await OpenedNamedOpenCodePluginLookup.state(slug, store: store) }
                guard scope == receiptScope else { return }
                let state = OpenedMenuReceipt.afterDismissal(before: before, after: live ?? .unverified)
                publishReceipt(service: target, state: state, scope: scope, plugin: matchedPlugin || live != nil ? slug : nil)
                return
            }
            let observed = await OpenedMenuEvidence.snapshot(service: target, project: project, api: api, store: store, xtoolObserved: xtoolObserved)
            guard scope == receiptScope else { return }
            let state = OpenedMenuReceipt.afterDismissal(before: before, after: observed.state)
            publishReceipt(service: target, state: state, scope: scope, plugin: target == "cli-hub" ? request.plugin : nil)
            if let count = observed.count, let enabled = observed.enabledCount {
                status = tr("Обнаружено: ", "Observed: ", "Виявлено: ") + String(count) +
                    tr(" · активных: ", " · enabled/connected: ", " · активних: ") + String(enabled)
            }
            // Leave the settings button available for retry, unless the owner
            // just successfully configured the project association.
            if request.action == "codemagic-bind" && state == .configured { complete = true }
        }
    }

    private func publishReceipt(service: String, state: OpenedMenuReceipt.State, scope: String, plugin: String? = nil) {
        let receipt = OpenedMenuReceipt(service: service, state: state, plugin: plugin)
        guard receipt.valid, !scope.isEmpty, scope == receiptScope else { return }
        OpenedMenuReceiptStore.record(receipt, scope: scope, session: sessionID)
        if api == nil {
            Task { @MainActor in await store.syncMenuReceipts(sessionID: sessionID, expectedScope: scope) }
        }
        switch state {
        case .configured: status = tr("Настроено; текущая доступность API не проверена", "Configured; live API access not checked", "Налаштовано; поточний доступ API не перевірено")
        case .enabled: status = tr("Подключение включено; доступность API не проверена", "Enabled; live API access not checked", "Підключення увімкнено; доступ API не перевірено")
        case .verified: status = tr("Доступ или готовность подтверждены", "Access or readiness verified", "Доступ або готовність підтверджено")
        case .disabled: status = tr("Настроено, но выключено", "Configured but disabled", "Налаштовано, але вимкнено")
        case .notConfigured: status = tr("Не настроено", "Not configured", "Не налаштовано")
        case .canceled: status = tr("Закрыто без подключения", "Closed without connecting", "Закрито без підключення")
        case .unverified: status = tr("Не удалось проверить статус", "Status could not be verified", "Не вдалося перевірити статус")
        case .unsupported: status = tr("Недоступно для этого движка", "Unavailable for this engine", "Недоступно для цього рушія")
        case .installed: status = tr("Обнаружены установленные инструменты", "Installed tools observed", "Виявлено встановлені інструменти")
        case .reviewed: status = tr("Раздел просмотрен", "Settings section reviewed", "Розділ переглянуто")
        }
        resultForAgent = "Opened Chat integration status: " + receipt.service + (receipt.plugin.map { " (" + $0 + ")" } ?? "") + " = " + receipt.state.rawValue + ". Historical owner-confirmed observation only."
    }

    private func verify() {
        guard let requested = request.repo, let project else { return }
        working = true
        status = nil
        Task { @MainActor in
            defer { working = false }
            do {
                let result = try await github.verifiedRepo(requested)
                previous = github.repo(for: project)
                verified = result.fullName
            } catch { status = error.localizedDescription }
        }
    }

    private func bind() {
        guard let verified, let project else { return }
        let scope = receiptScope
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                // A second check ensures the key and existing association are still valid.
                let result = try await github.verifiedRepo(verified)
                guard scope == receiptScope else { return }
                guard github.repo(for: project) == previous else {
                    self.verified = nil
                    status = tr("Привязка изменилась. Проверьте снова.", "The current link changed. Verify again.", "Прив'язка змінилася. Перевірте знову.")
                    return
                }
                if previous != result.fullName { github.bind(project: project, repo: result.fullName) }
                complete = true
                status = tr("Репозиторий привязан", "Repository linked", "Репозиторій прив'язано")
                publishReceipt(service: "github-bind", state: .verified, scope: scope)
            } catch { status = error.localizedDescription }
        }
    }
}
