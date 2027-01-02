import SwiftUI

/// Bundled reference catalog only. No credentials, installer or remote hooks.
struct AgentSkillsSettings: View {
    let api: CodexGateway?
    let directory: String
    @EnvironmentObject private var store: AppStore

    private var experimentalEGM: Bool {
        !["codex", "claude"].contains(api?.engineID ?? "opencode")
    }

    private func tr(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    private var groups: [(String, [String])] {
        [
            (tr("Дополнительные навыки", "Additional skills", "Додаткові навички"), ["unslop", "elephant-goldfish-model", "skill-creator"]),
            (tr("Выбор навыка", "Skill selection", "Вибір навички"), ["using-agent-skills"]),
            (tr("Требования и план", "Requirements & planning", "Вимоги та план"), ["interview-me", "idea-refine", "spec-driven-development", "constraint-driven-development", "planning-and-task-breakdown"]),
            (tr("Разработка", "Implementation", "Розробка"), ["incremental-implementation", "test-driven-development", "context-engineering", "source-driven-development", "doubt-driven-development", "frontend-ui-engineering", "api-and-interface-design"]),
            (tr("Проверка", "Verification", "Перевірка"), ["browser-testing-with-devtools", "debugging-and-error-recovery"]),
            (tr("Ревью и безопасность", "Review & security", "Рев’ю та безпека"), ["code-review-and-quality", "code-simplification", "security-and-hardening", "performance-optimization", "accessibility-engineering"]),
            (tr("Подготовка к релизу", "Release preparation", "Підготовка до релізу"), ["git-workflow-and-versioning", "ci-cd-and-automation", "deprecation-and-migration", "documentation-and-adrs", "observability-and-instrumentation", "shipping-and-launch"])
        ]
    }

    private func skillRow(_ skill: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: skill == "elephant-goldfish-model" ? "Elephant Goldfish" : skill).font(.subheadline.monospaced())
                .fixedSize(horizontal: false, vertical: true)
            if skill == "elephant-goldfish-model", experimentalEGM {
                Spacer(minLength: 4)
                Text(verbatim: tr("Экспериментально", "Experimental", "Експериментально"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Agent Skills", detail: tr("29 навыков и методик. Агент видит краткий каталог и запрашивает полный текст только нужного навыка.", "29 skills and reference workflows. The agent sees a short catalog and reads only the selected skill.", "29 навичок і методик. Агент бачить короткий каталог і запитує повний текст лише потрібної навички."), symbol: "list.bullet.rectangle", metadata: .service("agent-skills"), embeddedInSection: true)
                Text(verbatim: tr("Без API-ключей, глобальных хуков и автоматических пушей. Доступно после обновления сервера или каталога OpenCode.", "No API keys, global hooks or automatic pushes. Available after updating the server or OpenCode catalog.", "Без API-ключів, глобальних хуків та автоматичних пушів. Доступно після оновлення сервера або каталогу OpenCode."))
                    .font(.footnote).foregroundStyle(.secondary)
            }.listRowBackground(AppTheme.cardBackground)
            ForEach(groups.indices, id: \.self) { index in
                DisclosureGroup {
                    ForEach(groups[index].1, id: \.self) { skill in
                        if skill == "elephant-goldfish-model", let api, ["codex", "claude", "ensemble"].contains(api.engineID) {
                            NavigationLink {
                                EGMIntegrationSettings(api: api)
                            } label: { skillRow(skill) }
                        } else {
                            skillRow(skill)
                        }
                    }
                } label: {
                    LabeledContent(groups[index].0, value: String(groups[index].1.count))
                }
            }
            Section {
                Text(verbatim: tr("Unslop и Skill Creator: исходные файлы навыков, без дополнительных скриптов. EGM: в Codex и Claude доступна отдельная установка официального плагина. Ensemble включает адаптацию с независимым вторым участником. В остальных движках доступна экспериментальная методика самопроверки.", "Unslop and Skill Creator: original skill files, no additional scripts. EGM: optional official plugin installation for Codex and Claude. Ensemble includes the independent second-member adaptation. Other engines offer experimental self-review guidance.", "Unslop і Skill Creator: оригінальні файли навичок, без додаткових скриптів. EGM: окреме встановлення офіційного плагіна для Codex і Claude. Ensemble містить адаптацію незалежного рев’ю другого учасника. Інші рушії мають експериментальну методику самоперевірки.")).font(.footnote).foregroundStyle(.secondary)
                IntegrationDocumentationLink(title: "Unslop · Damir Sokolovsky · CC BY 4.0", destination: URL(string: "https://github.com/heydamir/unslop/tree/86c7e48a902b3ebab404a79489efdf16ae068773")!)
                IntegrationDocumentationLink(title: "EGM · Apache-2.0", destination: URL(string: "https://github.com/google/elephant-goldfish-model/tree/95a088f4348798a1e0053d026d27d9b4b81ec613")!)
                IntegrationDocumentationLink(title: "Skill Creator · Apache-2.0", destination: URL(string: "https://github.com/anthropics/skills/tree/719bc4d770751e89b8937629f83a2f87bcdef070/skills/skill-creator")!)
                IntegrationDocumentationLink(title: "GitHub · MIT", destination: URL(string: "https://github.com/addyosmani/agent-skills/tree/702dac3bb2282d8c88c003acb15070e21331cd08")!)
            }
        }
        .integrationSurface().navigationTitle("Agent Skills").navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
struct EGMIntegrationSettings: View {
    @ObservedObject var api: CodexGateway
    @State private var state = ""
    @State private var canToggle = false
    @State private var error: String?
    @State private var busy = false
    @State private var confirm = false
    @State private var installScope = ""
    @State private var operationID = UUID()
    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var stateTitle: String {
        switch state {
        case "installed": return t("Установлено и включено", "Installed and enabled", "Встановлено й увімкнено")
        case "disabled": return t("Установлено и отключено", "Installed and disabled", "Встановлено й вимкнено")
        case "notInstalled": return t("Не установлено", "Not installed", "Не встановлено")
        case "installing": return t("Установка…", "Installing…", "Встановлення…")
        case "external": return t("Обнаружена другая установка. Не изменяем её автоматически.", "Another installation detected. It will not be overwritten.", "Знайдено інше встановлення. Не змінюємо його автоматично.")
        case "unsupported": return t("Не удалось подтвердить совместимость CLI.", "Could not verify CLI compatibility.", "Не вдалося підтвердити сумісність CLI.")
        default: return t("Проверяем…", "Checking…", "Перевіряємо…")
        }
    }
    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Elephant Goldfish", detail: t("Независимое ревью плана и архитектуры.", "Independent plan and architecture review.", "Незалежне рев’ю плану й архітектури."), symbol: "checkmark.shield", metadata: .service("egm-review"))
            }
            if api.egmNativeSupported && api.integrationIsolationSupported && canToggle && ["installed", "disabled"].contains(state) {
                Section {
                    Toggle(isOn: Binding(get: { state == "installed" }, set: { wanted in Task { await toggle(wanted) } })) {
                        Label(t("Включено для агента", "Enabled for agent", "Увімкнено для агента"), systemImage: "switch.2")
                    }.tint(AppTheme.accent).disabled(busy || !api.isNetworkActive)
                    if state == "disabled" {
                        Text(verbatim: t("Файлы остаются на сервере.", "Files remain on the server.", "Файли залишаються на сервері.")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                if api.engineID == "ensemble" {
                    Text(verbatim: t("Экспериментально", "Experimental", "Експериментально")).font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: api.egmBundled
                         ? t("В комплекте с движком", "Bundled with the engine", "У комплекті з рушієм")
                         : t("Обновите сервер", "Update the server", "Оновіть сервер"))
                    Text(verbatim: t("Пара движков выбирается во вкладке моделей. В меню «…» чата выбираются модели обоих участников. Независимый текстовый запрос использует выбранную API-модель второго участника. Обычная совместная работа команды не является независимым ревью.", "Choose the engine pair in Models settings. The chat menu selects both role models. A separate text review uses the second member’s selected API model. Ordinary team execution is not independent review.", "Пара рушіїв обирається у вкладці моделей. Меню чату обирає моделі обох учасників. Окреме текстове рев’ю використовує обрану API-модель другого учасника. Звичайна робота команди не є незалежним рев’ю.")).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(verbatim: t("Официальный плагин · 0.2.0", "Official plugin · 0.2.0", "Офіційний плагін · 0.2.0"))
                    Text(verbatim: api.egmNativeSupported ? stateTitle : t("Обновите сервер", "Update the server", "Оновіть сервер")).font(.footnote).foregroundStyle(.secondary)
                    if busy { ProgressView() }
                    if api.egmNativeSupported && api.integrationIsolationSupported && state == "notInstalled" {
                        Button(t("Установить", "Install", "Встановити")) { installScope = api.nativeAuthScope; confirm = true }.disabled(busy)
                    }
                    if api.egmNativeSupported {
                        Button(t("Обновить", "Refresh", "Оновити")) { Task { await refresh() } }.disabled(busy)
                    }
                    Text(verbatim: t("После подтверждённой установки выбор модели ревьюера появится в «…» чата. Opened Chat запускает отдельный независимый текстовый запрос только после подтверждения; основной агент не меняется. Это адаптация интерфейса, не автоматический цикл нативных субагентов.", "After verified installation, reviewer model selection appears in the chat menu. Opened Chat starts a fresh independent text review only after confirmation; the main agent is unchanged. This is an interface adaptation, not an automatic native subagent loop.", "Після підтвердженого встановлення вибір моделі рев’юера з’явиться в меню чату. Opened Chat запускає окреме незалежне текстове рев’ю лише після підтвердження; основний агент незмінний. Це адаптація інтерфейсу, не автоматичний цикл нативних субагентів.")).font(.footnote).foregroundStyle(.secondary)
                    if let error { Text(verbatim: error).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            IntegrationDocumentationLink(title: "GitHub · Apache-2.0", destination: URL(string: "https://github.com/google/elephant-goldfish-model/tree/95a088f4348798a1e0053d026d27d9b4b81ec613")!)
        }
        .integrationSurface().navigationTitle("Elephant Goldfish").navigationBarTitleDisplayMode(.inline)
        .task(id: api.nativeAuthScope) { state = ""; canToggle = false; busy = false; confirm = false; installScope = ""; operationID = UUID(); error = nil; await refresh() }
        .confirmationDialog(t("Установить официальный плагин?", "Install the official plugin?", "Встановити офіційний плагін?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(t("Установить", "Install", "Встановити")) { let expected = installScope; Task { await install(expectedScope: expected) } }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: t("Закреплённая версия загружается с GitHub в выбранный сервер. Запросы к модели не запускаются.", "Pinned version is downloaded from GitHub to the selected server. No model requests are started.", "Закріплена версія завантажується з GitHub на вибраний сервер. Запити до моделі не запускаються."))
        }
    }
    private func refresh() async {
        guard api.egmNativeSupported, api.isNetworkActive, !busy else { return }
        let scope = api.nativeAuthScope, operation = UUID(); operationID = operation; busy = true; error = nil
        defer { if api.nativeAuthScope == scope, operationID == operation { busy = false } }
        do {
            let response = try await api.call("egm/pluginStatus", allowWakeRetry: false)
            guard !Task.isCancelled, api.nativeAuthScope == scope, operationID == operation else { return }
            state = response["state"] as? String ?? "unsupported"
            canToggle = response["canToggle"] as? Bool == true
        } catch {
            if !Task.isCancelled, api.nativeAuthScope == scope, operationID == operation { state = "unsupported" }
        }
    }
    private func toggle(_ wanted: Bool) async {
        guard canToggle, ["installed", "disabled"].contains(state), api.isNetworkActive, !busy else { return }
        let scope = api.nativeAuthScope, operation = UUID(); operationID = operation; busy = true; error = nil
        defer { if api.nativeAuthScope == scope, operationID == operation { busy = false } }
        do {
            let result = try await api.call("egm/pluginToggle", ["confirmed": true, "enabled": wanted], allowWakeRetry: false)
            guard !Task.isCancelled, api.nativeAuthScope == scope, operationID == operation else { return }
            guard result["state"] as? String == (wanted ? "installed" : "disabled") else { throw GatewayError("Plugin activation unverified") }
            state = wanted ? "installed" : "disabled"
            canToggle = result["canToggle"] as? Bool == true
        } catch {
            if api.nativeAuthScope == scope, operationID == operation {
                canToggle = false; state = "unsupported"
                self.error = t("Изменение не подтверждено. Обновите статус.", "Change not confirmed. Refresh status.", "Зміну не підтверджено. Оновіть стан.")
            }
        }
    }
    private func install(expectedScope: String) async {
        guard api.nativeAuthScope == expectedScope, api.egmNativeSupported, api.isNetworkActive, !busy, state == "notInstalled" else { return }
        let scope = api.nativeAuthScope, operation = UUID(); operationID = operation; busy = true; state = "installing"; error = nil
        defer { if api.nativeAuthScope == scope, operationID == operation { busy = false } }
        do {
            let response = try await api.call("egm/pluginInstall", ["confirmed": true], allowWakeRetry: false)
            guard api.nativeAuthScope == scope, operationID == operation, !Task.isCancelled else { return }
            state = response["state"] as? String ?? "unsupported"
            canToggle = response["canToggle"] as? Bool == true
        } catch {
            if api.nativeAuthScope == scope, operationID == operation, !Task.isCancelled {
                state = "unsupported"
                self.error = t("Установка не подтверждена. Обновите статус перед повтором.", "Installation not confirmed. Refresh status before retrying.", "Встановлення не підтверджено. Оновіть стан перед повтором.")
            }
        }
    }
}

@MainActor
struct EGMReviewSettings: View {
    @ObservedObject var api: CodexGateway
    let directory: String
    var chat: String? = nil
    var preferredReviewer: String? = nil
    var teamSelection: String? = nil
    var ensembleReviewerModel: String? = nil
    private struct Reviewer: Identifiable {
        let id: String
        let label: String
        let model: String
        let host: String
    }
    @State private var routes: [Reviewer] = []
    @State private var selected = ""
    @State private var evidence = ""
    @State private var jobID: String?
    @State private var status = ""
    @State private var result = ""
    @State private var reviewedBy = ""
    @State private var requestedModel = ""
    @State private var failureReason = ""
    @State private var busyID: UUID?
    private var busy: Bool { busyID != nil }
    @State private var remoteBusy = false
    @State private var error: String?
    @State private var confirm = false
    @State private var confirmCancel = false
    @State private var cancelScope = ""
    @State private var cancelJobID: String?
    @State private var confirmedScope = ""
    @State private var confirmedEvidence = ""
    @State private var confirmedReviewer = ""
    @State private var confirmedRequestID = ""
    @State private var confirmedDestination = ""
    @State private var pollGeneration = UUID()

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var team: String { api.engineID == "ensemble" ? (teamSelection ?? "") : "" }
    private var scope: String { api.nativeAuthScope + "|" + directory + "|" + team + "|" + (chat ?? "") + "|" + (ensembleReviewerModel ?? "") }
    private var params: CodexJSON {
        var p: CodexJSON = ["cwd": directory]
        if api.engineID == "ensemble" { p["team"] = team }
        if let chat { p["chat"] = chat }
        if let ensembleReviewerModel, api.engineID == "ensemble" { p["reviewerModel"] = ensembleReviewerModel }
        return p
    }
    private var transportReady: Bool { api.isNetworkActive && directory.hasPrefix("/") && directory != "/" && directory != api.cwd && (api.engineID != "ensemble" || (!team.isEmpty && api.model == team)) }
    private var connected: Bool { api.ready && transportReady }
    private var running: Bool { status == "running" }
    private var canStart: Bool {
        connected && !busy && !running && !remoteBusy && routes.contains { $0.id == selected } &&
        !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && evidence.utf8.count <= 32000
    }
    var body: some View {
        List {
            Section {
                if api.engineID == "ensemble" {
                    Text(verbatim: t("Экспериментально", "Experimental", "Експериментально"))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                Text(verbatim: t("Независимый текстовый запрос без истории автора. Ревью выполняется отдельно по выбранной модели и предоставленным материалам; не изменяет проект и не запускает тесты.", "Independent text review without the author's chat history. Runs separately on the selected model and supplied evidence; does not edit the project or run tests.", "Незалежне текстове рев’ю без історії автора. Виконується окремо на вибраній моделі та матеріалах; не змінює проєкт і не запускає тести."))
                    .font(.footnote).foregroundStyle(.secondary)
                if !team.isEmpty { Text(verbatim: team).font(.caption.monospaced()) }
                else if api.engineID == "ensemble" {
                    Text(verbatim: t("Выберите команду Ensemble в меню моделей чата.", "Select an Ensemble team in the chat model menu.", "Виберіть команду Ensemble в меню моделей чату."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if directory.hasPrefix("/") && directory != "/" && directory != api.cwd {
                    Text(verbatim: directory).font(.caption.monospaced()).textSelection(.enabled)
                } else {
                    Text(verbatim: t("Выберите проект в Workspace и откройте интеграцию снова.", "Select a project in Workspace and reopen this integration.", "Виберіть проєкт у Workspace та відкрийте інтеграцію знову."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                if routes.isEmpty {
                    Text(verbatim: t("Нет доступного ревьюера. Требуется поддерживаемый настроенный API-провайдер; для Ensemble — API-модель второго участника команды.", "No available reviewer. Configure a supported API provider; in Ensemble, configure the second member's API model.", "Немає доступного рев’юера. Потрібен підтримуваний налаштований API-провайдер; для Ensemble — API-модель другого учасника команди."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    if let route = routes.first(where: { $0.id == selected }) {
                        LabeledContent(t("Ревьюер", "Reviewer", "Рев’юер"), value: route.label + " / " + route.model)
                        Text(verbatim: route.host).font(.caption.monospaced()).foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: t("Выбранный ревьюер недоступен. Выберите модель в меню чата.", "Selected reviewer unavailable. Choose a model in the chat menu.", "Вибраний рев’юер недоступний. Виберіть модель у меню чату.")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button(t("Обновить", "Refresh", "Оновити")) { Task { if running, let id = jobID { await refreshStatus(id) } else { await load() } } }
                    .disabled(busy || !transportReady)
                if busy { ProgressView() }
                if remoteBusy && !running && error == nil {
                    Text(verbatim: t("На этом сервере выполняется другое ревью.", "Another review is running on this server.", "На цьому сервері виконується інше рев’ю."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                TextEditor(text: $evidence).frame(minHeight: 180)
                    .disabled(busy || running)
                Text(verbatim: "\(evidence.utf8.count) / 32000").font(.caption.monospaced()).foregroundStyle(.secondary)
                Text(verbatim: t("Вставьте только план и нужные выдержки. Не включайте ключи, секреты и лишние личные данные.", "Paste only the plan and relevant excerpts. Do not include keys, secrets or unnecessary personal data.", "Вставте лише план і потрібні витяги. Не додавайте ключі, секрети та зайві особисті дані."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(t("Начать независимое ревью", "Start independent review", "Почати незалежне рев’ю")) {
                    guard let route = routes.first(where: { $0.id == selected }) else { return }
                    confirmedDestination = route.host + " / " + route.model
                    confirmedScope = scope; confirmedEvidence = evidence; confirmedReviewer = selected; confirmedRequestID = UUID().uuidString; confirm = true
                }.disabled(!canStart)
            } header: { Text(verbatim: t("План и материалы", "Plan and evidence", "План і матеріали")) }
            if running {
                Section {
                    ProgressView(t("Ревью выполняется", "Review in progress", "Рев’ю виконується"))
                    Button(t("Отменить", "Cancel", "Скасувати"), role: .destructive) { cancelScope = scope; cancelJobID = jobID; confirmCancel = true }
                        .disabled(busy || !transportReady)
                }
            } else if status == "failed" || status == "cancelled" {
                Text(verbatim: status == "failed" ? failureDescription : t("Ревью отменено", "Review cancelled", "Рев’ю скасовано"))
            }
            if !result.isEmpty {
                Section {
                    if !reviewedBy.isEmpty && !requestedModel.isEmpty {
                        Text(verbatim: reviewedBy + " / " + requestedModel + " · " + t("Запрошенная модель", "Requested model", "Запитана модель"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(verbatim: result).textSelection(.enabled)
                } header: { Text(verbatim: t("Независимое ревью", "Independent review", "Незалежне рев’ю")) }
            }
            if let error { Text(verbatim: error).font(.footnote).foregroundStyle(.secondary) }
        }
        .integrationSurface().navigationTitle("Elephant Goldfish").navigationBarTitleDisplayMode(.inline)
        .task(id: scope) {
            routes = []; selected = ""; evidence = ""; jobID = nil; result = ""; status = ""; busyID = nil; remoteBusy = false; confirm = false; confirmCancel = false; cancelScope = ""; cancelJobID = nil
            await load()
        }
        .task(id: (jobID ?? "") + pollGeneration.uuidString) {
            guard let id = jobID, !id.isEmpty else { return }
            let original = scope, generation = pollGeneration
            while running && scope == original && transportReady && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard running, scope == original, generation == pollGeneration, transportReady, !Task.isCancelled else { return }
                if busy { continue }
                do {
                    var payload = params; payload["id"] = id
                    let response = try await api.call("egm/status", payload, allowWakeRetry: false)
                    guard running, scope == original, generation == pollGeneration, jobID == id, !busy, !Task.isCancelled else { continue }
                    apply(response)
                } catch {
                    guard scope == original, generation == pollGeneration, !Task.isCancelled else { return }
                    self.error = t("Статус не получен. Обновите экран после восстановления соединения.", "Status unavailable. Refresh after reconnecting.", "Статус недоступний. Оновіть екран після відновлення з’єднання.")
                    return
                }
            }
        }
        .confirmationDialog(t("Отправить этот план ревьюеру?", "Send this plan to the reviewer?", "Надіслати цей план рев’юеру?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(t("Подтвердить", "Confirm", "Підтвердити")) {
                let approved = confirmedEvidence, reviewer = confirmedReviewer, current = confirmedScope, requestID = confirmedRequestID
                confirmedEvidence = ""
                Task { await start(approved, reviewer: reviewer, requestID: requestID, expectedScope: current) }
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) { confirmedEvidence = "" }
        } message: {
            Text(verbatim: confirmedDestination + "\n" + t("План будет передан выбранному API-провайдеру. Запрос может расходовать токены. Без автоматических повторов и выполнения найденных правок.", "The plan will be sent to the selected API provider. This may consume tokens. No automatic retries or application of findings.", "План буде передано вибраному API-провайдеру. Запит може витрачати токени. Без автоматичних повторів і виконання знайдених виправлень."))
        }
        .confirmationDialog(t("Отменить ревью?", "Cancel review?", "Скасувати рев’ю?"), isPresented: $confirmCancel, titleVisibility: .visible) {
            Button(t("Отменить ревью", "Cancel review", "Скасувати рев’ю"), role: .destructive) { let expected = cancelScope, id = cancelJobID; Task { await cancel(expectedScope: expected, expectedID: id) } }
            Button(t("Назад", "Back", "Назад"), role: .cancel) {}
        } message: { Text(verbatim: t("Провайдер может списать токены уже начатого запроса.", "The provider may charge for a request already in progress.", "Провайдер може списати токени вже розпочатого запиту.")) }
    }
    private var failureDescription: String {
        if failureReason.hasPrefix("provider_http_"), let code = Int(failureReason.dropFirst("provider_http_".count)), (400...599).contains(code) {
            return t("Провайдер вернул HTTP", "Provider returned HTTP", "Провайдер повернув HTTP") + " " + String(code)
        }
        switch failureReason {
        case "timeout": return t("Время ожидания ревью истекло.", "Review timed out.", "Час очікування рев’ю минув.")
        case "reviewer_unavailable": return t("Ревьюер недоступен или конфигурация изменилась.", "Reviewer unavailable or configuration changed.", "Рев’юер недоступний або налаштування змінилося.")
        case "invalid_endpoint": return t("Неподдерживаемый HTTPS-адрес провайдера.", "Unsupported HTTPS provider address.", "Непідтримувана HTTPS-адреса провайдера.")
        case "invalid_credentials": return t("Неверная настройка модели или ключа.", "Invalid model or key configuration.", "Неправильне налаштування моделі або ключа.")
        case "unsupported_protocol": return t("Протокол модели не поддерживается.", "Model protocol unsupported.", "Протокол моделі не підтримується.")
        case "response_invalid", "response_too_large", "tool_output", "no_findings": return t("Провайдер не вернул допустимое текстовое ревью.", "Provider did not return a valid text review.", "Провайдер не повернув допустиме текстове рев’ю.")
        default: return t("Соединение с провайдером не удалось.", "Provider connection failed.", "Не вдалося підключитися до провайдера.")
        }
    }
    private func apply(_ data: CodexJSON) {
        jobID = data["id"] as? String
        status = data["state"] as? String ?? ""
        failureReason = data["reason"] as? String ?? ""
        result = data["result"] as? String ?? ""
        reviewedBy = data["reviewer"] as? String ?? ""
        requestedModel = data["requestedModel"] as? String ?? ""
        remoteBusy = running
    }
    private func applyOptions(_ response: CodexJSON) {
        routes = (response["routes"] as? [CodexJSON] ?? []).compactMap { row in
            guard let id = row["id"] as? String, let label = row["label"] as? String, let model = row["model"] as? String, let host = row["host"] as? String,
                  !host.isEmpty, host.range(of: #"^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$"#, options: .regularExpression) != nil else { return nil }
            return Reviewer(id: id, label: label, model: model, host: host)
        }
        if let preferredReviewer { selected = routes.contains(where: { $0.id == preferredReviewer }) ? preferredReviewer : "" }
        else { selected = routes.count == 1 ? routes.first?.id ?? "" : "" }
        remoteBusy = response["busy"] as? Bool ?? false
        if let current = response["current"] as? CodexJSON { apply(current); pollGeneration = UUID() }
        else { jobID = nil; status = ""; result = "" }
        if response["routesUnavailable"] as? Bool == true {
            error = t("Не удалось получить список ревьюеров. Статус уже запущенного ревью можно проверить.", "Reviewer list unavailable. Existing review status remains accessible.", "Не вдалося отримати список рев’юерів. Стан уже запущеного рев’ю доступний.")
        }
    }
    private func load() async {
        guard transportReady, !busy else { return }
        let original = scope, operation = UUID(); busyID = operation; error = nil
        defer { if scope == original && busyID == operation { busyID = nil } }
        do {
            let response = try await api.call("egm/options", params, allowWakeRetry: false)
            guard scope == original, busyID == operation, !Task.isCancelled else { return }
            applyOptions(response)
        } catch {
            guard scope == original, busyID == operation, !Task.isCancelled else { return }
            routes = []
            self.error = t("Ревью недоступно. Проверьте настройку и версию сервера.", "Review unavailable. Check configuration and server version.", "Рев’ю недоступне. Перевірте налаштування та версію сервера.")
        }
    }
    private func refreshStatus(_ id: String) async {
        guard transportReady, jobID == id, !busy else { return }
        let original = scope, operation = UUID(); busyID = operation; error = nil
        defer { if scope == original && busyID == operation { busyID = nil } }
        do {
            var payload = params; payload["id"] = id
            let response = try await api.call("egm/status", payload, allowWakeRetry: false)
            guard scope == original, busyID == operation, jobID == id, !Task.isCancelled else { return }
            apply(response); pollGeneration = UUID()
        } catch {
            guard scope == original, busyID == operation, !Task.isCancelled else { return }
            // The in-memory job may have disappeared on server restart.
            // Recover only by reading options, never by submitting new work.
            do {
                let options = try await api.call("egm/options", params, allowWakeRetry: false)
                guard scope == original, busyID == operation, !Task.isCancelled else { return }
                applyOptions(options)
                if jobID == nil { self.error = t("Предыдущий запуск больше не найден на сервере.", "Previous review no longer exists on the server.", "Попередній запуск більше не знайдено на сервері.") }
            } catch {
                guard scope == original, busyID == operation, !Task.isCancelled else { return }
                self.error = t("Статус не получен.", "Status unavailable.", "Статус недоступний.")
            }
        }
    }
    private func start(_ approved: String, reviewer: String, requestID: String, expectedScope: String) async {
        guard scope == expectedScope, reviewer == selected, approved == evidence, canStart else { return }
        let operation = UUID(); busyID = operation; error = nil
        defer { if scope == expectedScope && busyID == operation { busyID = nil } }
        var payload = params
        payload["reviewerId"] = reviewer; payload["requestId"] = requestID; payload["evidence"] = approved; payload["confirmed"] = true
        do {
            let response = try await api.call("egm/start", payload, allowWakeRetry: false)
            guard scope == expectedScope, busyID == operation, !Task.isCancelled else { return }
            apply(response); pollGeneration = UUID()
        } catch {
            guard scope == expectedScope, busyID == operation, !Task.isCancelled else { return }
            self.error = t("Не удалось подтвердить запуск. Обновите статус перед повтором.", "Start not confirmed. Refresh status before retrying.", "Не вдалося підтвердити запуск. Оновіть статус перед повтором.")
            remoteBusy = true
        }
    }
    private func cancel(expectedScope: String, expectedID: String?) async {
        guard scope == expectedScope, let id = jobID, id == expectedID, running, transportReady, !busy else { return }
        let original = scope, operation = UUID(); busyID = operation
        defer { if scope == original && busyID == operation { busyID = nil } }
        var payload = params; payload["id"] = id; payload["confirmed"] = true
        do {
            let response = try await api.call("egm/cancel", payload, allowWakeRetry: false)
            guard scope == original, busyID == operation, jobID == id, !Task.isCancelled else { return }
            apply(response); pollGeneration = UUID()
        } catch {
            if scope == original && busyID == operation && !Task.isCancelled { self.error = t("Отмена не подтверждена.", "Cancellation not confirmed.", "Скасування не підтверджено.") }
        }
    }
}
