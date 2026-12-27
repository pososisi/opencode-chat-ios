import SwiftUI

func codexReasoningTitle(_ value: String) -> String {
    switch value.lowercased() {
    case "none": return L10n.text("Без рассуждения")
    case "minimal": return L10n.text("Минимальный")
    case "low": return L10n.text("Лёгкий")
    case "medium": return L10n.text("Средний")
    case "high": return L10n.text("Сложный")
    case "xhigh": return L10n.text("Очень сложный")
    case "max", "ultra": return ReasoningDepth.title(value)
    case "pro": return L10n.text("Профессиональный")
    default: return value
    }
}

struct CodexModelsView: View {
    @EnvironmentObject private var api: CodexGateway
    @State private var search = ""
    @State private var name = ""
    @State private var model = ""
    @State private var baseURL = "https://api.openai.com/v1"
    @State private var key = ""
    @State private var edit = false
    @State private var confirmDelete = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var originalURL: String?
    @State private var keyOnly = false
    @State private var editingID: String?
    @State private var deletingID: String?
    @State private var hermesAPIMode = "chat_completions"
    @State private var hermesError: String?
    @State private var ensembleStates: [String: String] = [:]

    private struct ProviderCard: Identifiable {
        let id: String
        let name: String
        let active: Bool
        let info: CodexJSON?
    }

    private var providerCards: [ProviderCard] {
        guard api.engineID == "codex" else {
            return [ProviderCard(id: api.engineID, name: api.engineName, active: true, info: nil)]
        }
        var cards = [
            ProviderCard(id: "chatgpt", name: "ChatGPT", active: api.multiProviderSupported ? !api.IDs(for: "chatgpt", visibleOnly: true).isEmpty : api.providerID == "chatgpt", info: nil)
        ]
        if api.providersSupported {
            for provider in api.customProviders {
                guard let id = provider["id"] as? String else { continue }
                cards.append(ProviderCard(
                    id: id,
                    name: provider["name"] as? String ?? "API",
                    active: api.multiProviderSupported ? !api.IDs(for: id, visibleOnly: true).isEmpty : api.providerID == id,
                    info: provider
                ))
            }
        }
        return cards
    }

    private var modelIDs: [String] {
        api.providerIDs.flatMap { api.IDs(for: $0) }
    }

    private struct ModelEntry: Identifiable {
        let id: String
        let title: String
    }

    private struct ProviderGroup: Identifiable {
        let card: ProviderCard
        let models: [ModelEntry]
        var groupID: String? = nil
        var allIDs: [String]? = nil
        var id: String { groupID ?? card.id }
    }

    private var filteredGroups: [ProviderGroup] {
        let query = CatalogQuery(search)
        if api.engineID == "hermes" {
            let modelsByProvider = Dictionary(grouping: api.hermesCatalogModels, by: \.providerID)
            return api.hermesCatalogProviders.compactMap { provider in
                let all = modelsByProvider[provider.id] ?? []
                let matchesProvider = query.matches([provider.name, provider.id])
                let matching = matchesProvider ? all : all.filter { query.matches([provider.name, $0.name, $0.modelID]) }
                guard matchesProvider || !matching.isEmpty else { return nil }
                let native = api.hermesProviders.first { ($0["id"] as? String) == provider.id }
                let card = ProviderCard(id: api.engineID, name: provider.name,
                                        active: all.isEmpty ? native?["hasKey"] as? Bool == true : all.contains { $0.enabled == true },
                                        info: native)
                let entries = matching.sorted {
                    $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }.map { ModelEntry(id: $0.id, title: $0.name) }
                return ProviderGroup(card: card, models: entries, groupID: provider.id, allIDs: all.map(\.id))
            }
        }
        return providerCards.compactMap { card -> ProviderGroup? in
            let providerFields = [card.name, card.id]
            let matchesProvider = query.matches(providerFields)
            let catalog = api.catalog(for: card.id)
            let titles = Dictionary(catalog.compactMap { item -> (String, String)? in
                guard let id = item["model"] as? String else { return nil }
                return (id, item["displayName"] as? String ?? item["name"] as? String ?? id)
            }, uniquingKeysWith: { first, _ in first })
            let models = api.IDs(for: card.id).compactMap { id -> ModelEntry? in
                let title = api.engineID == "hermes" ? api.modelTitle(id) : (titles[id] ?? id)
                guard matchesProvider || query.matches(providerFields + [id, title]) else { return nil }
                return ModelEntry(id: id, title: title)
            }
            guard matchesProvider || !models.isEmpty else { return nil }
            return ProviderGroup(card: card, models: models)
        }
    }

    private var ensembleRoster: some View {
        let members = [EngineKind.openCode, .claude, .codex, .hermes]
        let catalog = api.catalog(for: api.engineID)
        return Section {
            ForEach(members, id: \.self) { member in
                let program = member == .openCode ? "opencode" : member.rawValue
                let presets = catalog.filter { ($0["openedEnsembleMembers"] as? [String] ?? []).contains(program) }
                DisclosureGroup {
                    if presets.isEmpty {
                        Text(verbatim: member == .hermes
                             ? CatalogLanguage.text("Нативный адаптер Hermes для Ensemble пока не подтверждён.", "A native Hermes adapter for Ensemble has not been verified.", "Нативний адаптер Hermes для Ensemble ще не підтверджено.")
                             : CatalogLanguage.text("Настройте этого агента на том же сервере Ensemble.", "Configure this agent on the same Ensemble server.", "Налаштуйте цього агента на тому ж сервері Ensemble."))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: CatalogLanguage.text("Модель задаётся в конфигурации агента на сервере.", "Its model is configured on the server.", "Модель задається в конфігурації агента на сервері."))
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(presets.compactMap { item -> ModelEntry? in
                            guard let id = item["model"] as? String else { return nil }
                            return ModelEntry(id: id, title: item["displayName"] as? String ?? id)
                        }) { preset in
                            Button { api.select(preset.id) } label: {
                                HStack {
                                    Text(verbatim: preset.title)
                                    Spacer()
                                    if api.model == preset.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
                                }
                            }
                            .disabled(!api.visibleIDs.contains(preset.id))
                        }
                    }
                    if member == .codex || member == .claude {
                        Link(CatalogLanguage.text("Подключить на сервере", "Connect on server", "Підключити на сервері"),
                             destination: URL(string: "https://michelhelsdingen.github.io/ensemble/getting-started")!)
                            .foregroundStyle(AppTheme.accent)
                    }
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(member.title).font(.headline)
                            Text(verbatim: ensembleMemberStatus(program, hasPresets: !presets.isEmpty))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: member.symbol).foregroundStyle(AppTheme.accent) }
                }
                .listRowBackground(AppTheme.cardBackground)
            }
        } header: {
            Text(verbatim: CatalogLanguage.text("Участники Ensemble", "Ensemble members", "Учасники Ensemble"))
        } footer: {
            Text(verbatim: CatalogLanguage.text("Команды доступны по конфигурации сервера; вход и модели каждого участника проверяются отдельно.", "Teams follow the server configuration; each member's login and model are managed separately.", "Команди доступні за конфігурацією сервера; вхід і моделі учасників перевіряються окремо."))
        }
    }

    var body: some View {
        let groups = filteredGroups
        ModelCatalogSurface(search: $search, refresh: refreshModels) {
            if api.engineID == "ensemble" { ensembleRoster }
            if api.engineID == "hermes" {
                if let hermesError { Text(verbatim: hermesError).font(.footnote).foregroundStyle(AppTheme.danger) }
                if !api.hermesProvidersSupported {
                    Text(verbatim: CatalogLanguage.text("Для управления провайдерами обновите сервер Hermes.", "Update the Hermes server to manage providers.", "Для керування провайдерами оновіть сервер Hermes."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            if api.busy && modelIDs.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Загружаем модели…").foregroundStyle(.secondary)
                }.listRowBackground(AppTheme.cardBackground)
            }
            if groups.isEmpty && api.engineID == "hermes" && modelIDs.isEmpty {
                if api.hermesProvidersSupported {
                    Button { openEditor(nil) } label: {
                        Label("Добавить провайдера", systemImage: "plus.circle")
                    }.disabled(api.busy).listRowBackground(AppTheme.cardBackground)
                }
                Text(verbatim: CatalogLanguage.text("Подключите провайдера для выбора модели.", "Connect a provider to choose a model.", "Підключіть провайдера для вибору моделі."))
                    .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
            } else if groups.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.largeTitle).foregroundStyle(.secondary)
                    Text("Ничего не найдено").font(.headline)
                    Text("Попробуйте другое название модели или провайдера.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40)
                .listRowBackground(Color.clear)
            } else {
                ForEach(groups) { group in
                    providerSection(group)
                }
                Section {
                    Text("Отмеченные модели доступны в меню чата. Скрытые здесь можно включить обратно.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if api.providerIDs.allSatisfy({ api.IDs(for: $0, visibleOnly: true).isEmpty }) {
                        Text("Включите модель для отправки запросов.").foregroundStyle(.secondary)
                    }
                    if api.engineID == "codex" && api.providersSupported {
                        Text("Для собственного API нужна поддержка Responses API. Оплата происходит отдельно от подписки ChatGPT. Истории провайдеров разделены.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.listRowBackground(AppTheme.cardBackground)
            }
        }
        .toolbar {
            if (api.engineID == "codex" && api.providersSupported && (api.multiProviderSupported || api.customProviders.isEmpty)) || api.hermesProvidersSupported {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { openEditor(nil) } label: {
                        Image(systemName: "plus.circle")
                    }
                    .accessibilityLabel("Добавить провайдера")
                }
            }
        }
        .task {
            if api.engineID == "ensemble" { await refreshEnsembleStatus() }
            if api.hermesProvidersSupported {
                do { try await api.loadHermesProviders() }
                catch { hermesError = L10n.error(error) }
            }
        }
        .sheet(isPresented: $edit, onDismiss: { key = ""; saveError = nil }) {
            editorSheet
        }
        .alert("Удалить провайдера?", isPresented: $confirmDelete) {
            Button("Удалить", role: .destructive) {
                api.run {
                    if api.engineID == "hermes", let id = deletingID { try await api.deleteHermesProvider(id) }
                    else { try await api.deleteProvider(id: deletingID) }
                }
            }
            Button("Отмена", role: .cancel) {}
        }
    }

    @MainActor
    private func refreshModels() async {
        guard !api.busy else { return }
        api.busy = true
        defer { api.busy = false }
        do { try await api.loadModels(); if api.hermesProvidersSupported { try await api.loadHermesProviders() }; if api.engineID == "ensemble" { await refreshEnsembleStatus() } }
        catch { api.error = error.localizedDescription }
    }

    @MainActor
    private func refreshEnsembleStatus() async {
        guard let result = try? await api.call("ensemble/memberStatus"),
              let rows = result["members"] as? [CodexJSON] else { return }
        ensembleStates = Dictionary(rows.compactMap { row -> (String, String)? in
            guard let program = row["program"] as? String, let state = row["state"] as? String else { return nil }
            return (program, state)
        }, uniquingKeysWith: { first, _ in first })
    }

    private func ensembleMemberStatus(_ program: String, hasPresets: Bool) -> String {
        switch ensembleStates[program] {
        case "authenticated": return CatalogLanguage.text("Вход подтверждён", "Signed in", "Вхід підтверджено")
        case "missingCLI": return CatalogLanguage.text("CLI не установлен", "CLI not installed", "CLI не встановлено")
        case "loginRequired": return CatalogLanguage.text("Требуется вход", "Sign-in required", "Потрібен вхід")
        default: return hasPresets
            ? CatalogLanguage.text("Вход не проверен", "Sign-in not verified", "Вхід не перевірено")
            : CatalogLanguage.text("Не настроен", "Not configured", "Не налаштовано")
        }
    }

    private func providerSection(_ group: ProviderGroup) -> some View {
        let provider = group.card
        let ids = group.allIDs ?? api.IDs(for: provider.id)
        let enabledCount = ids.filter { !api.hiddenIDs(for: provider.id).contains($0) }.count
        return ModelProviderSection(footer: api.engineID == "hermes" && !provider.active && !ids.isEmpty
                                    ? L10n.text("Провайдер выключен — его модели скрыты в выборе модели в чате.") : nil) {
            ModelProviderHeader(
                title: provider.name,
                subtitle: api.engineID == "hermes" || api.multiProviderSupported || provider.active
                    ? "\(enabledCount) / \(ids.count)"
                    : L10n.text("Выберите провайдера, чтобы увидеть модели"),
                active: provider.active,
                onActivation: api.engineID == "hermes" && !ids.isEmpty ? {
                    if let groupID = group.groupID { api.setHermesProviderVisible(groupID, !provider.active) }
                } : (api.engineID == "codex" && api.providersSupported ? {
                    if api.multiProviderSupported { api.setProviderVisible(provider.id, !provider.active) }
                    else if !provider.active { api.run { try await api.chooseProvider(provider.id) } }
                } : nil)
            ) {
                if let info = provider.info, api.engineID != "hermes" || info["editable"] as? Bool == true {
                    Menu {
                        if api.engineID == "hermes", (info["active"] as? Bool) != true,
                           let id = info["id"] as? String {
                            Button {
                                api.run { try await api.selectHermesProvider(id) }
                            } label: {
                                Label(CatalogLanguage.text("Использовать по умолчанию", "Use as default", "Використовувати за замовчуванням"), systemImage: "checkmark.circle")
                            }
                        }
                        Button { openEditor(info) } label: {
                            Label("Редактировать провайдера", systemImage: "pencil")
                        }
                        Button { openEditor(info, keyOnly: true) } label: {
                            Label("API-ключи", systemImage: "key.horizontal")
                        }
                        Button(role: .destructive) { deletingID = info["id"] as? String ?? provider.id; confirmDelete = true } label: {
                            Label("Удалить провайдера", systemImage: "trash")
                        }
                    } label: { ModelProviderMenuIcon() }
                    .buttonStyle(.borderless).accessibilityLabel("Редактировать провайдера")
                }
            }
            .disabled(api.busy)
        } rows: {
            ForEach(group.models) { entry in
                let id = entry.id
                let enabled = !api.hiddenIDs(for: provider.id).contains(id)
                ModelToggleRow(
                    title: entry.title,
                    subtitle: id == entry.title || api.engineID == "hermes" ? "" : id,
                    isEnabled: enabled,
                    isAvailable: !api.busy && (api.engineID != "hermes" || provider.active),
                    onToggle: { api.setModelVisible(id, provider: provider.id, !enabled) }
                )
            }
        }
    }

    private var editorSheet: some View {
        NavigationStack {
            editorForm
                .navigationTitle(L10n.text(keyOnly ? "API-ключи" : (originalURL == nil ? "Новый провайдер" : "Редактировать провайдера")))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Отмена") { edit = false }.disabled(saving) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") { save() }.disabled(!canSave)
                    }
                }
                .interactiveDismissDisabled(saving)
        }
        .presentationDetents(keyOnly ? [.medium] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var canSave: Bool {
        !saving
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!keyOnly && originalURL == baseURL))
    }

    private var editorForm: some View {
        List {
            Section {
                ModelProviderEditorHeading(
                    title: name.isEmpty ? L10n.text("API-провайдер") : name,
                    detail: keyOnly ? baseURL : L10n.text("Свой OpenAI-совместимый провайдер: название, адрес API и ключ.")
                )
            }.listRowBackground(AppTheme.cardBackground)

            if !keyOnly {
                Section {
                    TextField("Название, например «Мой сервер»", text: $name)
                        .textInputAutocapitalization(.words)
                } header: {
                    Text("Провайдер")
                }.listRowBackground(AppTheme.cardBackground)
            }

            Section {
                if !keyOnly {
                    TextField("https://api.example.com/v1", text: $baseURL)
                        .textContentType(.URL).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if api.engineID == "hermes" {
                        Picker("Протокол API", selection: $hermesAPIMode) {
                            Text("Chat Completions").tag("chat_completions")
                            Text("Responses API").tag("codex_responses")
                            Text("Anthropic Messages").tag("anthropic_messages")
                        }
                    } else {
                        LabeledContent(L10n.text("Протокол API"), value: "Responses API").foregroundStyle(.secondary)
                    }
                }
                SecureField(L10n.text(originalURL == nil || keyOnly ? "API-ключ" : "Новый ключ (необязательно)"), text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled().textContentType(.password)
            } header: {
                Text("API")
            } footer: {
                if !keyOnly && originalURL != nil {
                    Text("Оставьте ключ пустым, чтобы сохранить текущий.")
                }
            }.listRowBackground(AppTheme.cardBackground)

            if !keyOnly {
                Section {
                    TextField("model-1.0", text: $model)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: {
                    Text("ID модели")
                }.listRowBackground(AppTheme.cardBackground)
            }

            if let saveError {
                Text(saveError).font(.footnote).foregroundStyle(AppTheme.danger)
                    .listRowBackground(AppTheme.cardBackground)
            }
            Section {
                Text("Ключ хранится на сервере, не в приложении. Запросы к модели поступят только указанному HTTPS-провайдеру. Используйте посвящённый работе ключ и доверенный endpoint.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.listRowBackground(AppTheme.cardBackground)
        }
        .settingsSurface()
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private func openEditor(_ provider: CodexJSON?, keyOnly: Bool = false) {
        self.keyOnly = keyOnly
        editingID = provider?["id"] as? String
        name = provider?["name"] as? String ?? ""
        model = provider?["model"] as? String ?? ""
        originalURL = provider?["baseURL"] as? String
        baseURL = originalURL ?? "https://api.openai.com/v1"
        hermesAPIMode = provider?["apiMode"] as? String ?? "chat_completions"
        key = ""
        saveError = nil
        edit = true
    }

    private func save() {
        guard !saving else { return }
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        saving = true
        saveError = nil
        Task { @MainActor in
            defer { saving = false }
            do {
                if api.engineID == "hermes" {
                    try await api.saveHermesProvider(id: editingID,
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        model: model.trimmingCharacters(in: .whitespacesAndNewlines),
                        baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                        key: secret, apiMode: hermesAPIMode)
                } else {
                try await api.saveProvider(
                    id: editingID,
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    model: model.trimmingCharacters(in: .whitespacesAndNewlines),
                    baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                    key: secret
                )
                }
                key = ""
                edit = false
            } catch {
                saveError = L10n.text("Не удалось сохранить провайдера. Проверьте настройки и подключение.")
            }
        }
    }


}

struct CodexModelMenu: View {
    @EnvironmentObject private var api: CodexGateway
    @State private var reasoningRequest: ReasoningSliderRequest?
    var canChooseProvider = false
    var turnRunning = false
    var canManageChat = false
    @Binding var readOnly: Bool
    private func nativeAccessTitle(_ mode: NativeChatAccessMode) -> String {
        if api.engineID == "hermes" && mode == .confirm {
            return CatalogLanguage.text("Работа", "Work", "Робота")
        }
        return mode.title
    }
    @Binding var nativeMode: NativeChatAccessMode
    var accessLocked = false
    var onRename: () -> Void = {}
    var onRemove: () -> Void = {}

    private var locked: Bool { api.busy || turnRunning }
    private var levels: [String] { ReasoningDepth.ordered(api.levels) }
    private var readAccessTitle: String {
        api.engineID == "claude" ? CatalogLanguage.text("Планирование · Plan", "Planning · Plan", "Планування · Plan")
            : CatalogLanguage.text("Только чтение", "Read-only", "Лише читання")
    }
    private var writeAccessTitle: String {
        api.engineID == "claude" ? CatalogLanguage.text("Редактирование · acceptEdits", "Editing · acceptEdits", "Редагування · acceptEdits")
            : CatalogLanguage.text("Запись в проекте", "Workspace write", "Запис у проєкті")
    }

    private func openReasoningSlider() {
        guard !locked, !api.model.isEmpty else { return }
        let options = levels.map {
            ReasoningSliderOption(value: $0, title: codexReasoningTitle($0))
        }
        guard !options.isEmpty else { return }
        reasoningRequest = ReasoningSliderRequest(
            modelID: api.model, providerID: api.providerID, scope: api.menuReceiptScope,
            modelTitle: api.engineID == "hermes" ? api.modelTitle(api.model) : (api.selected["displayName"] as? String ?? api.model),
            options: options, selectedValue: api.effort
        )
    }

    @ViewBuilder
    private var modelChoices: some View {
        if api.multiProviderSupported && canChooseProvider {
            ForEach(api.providerIDs, id: \.self) { provider in
                let ids = api.IDs(for: provider, visibleOnly: true)
                if !ids.isEmpty {
                    Menu(api.providerTitle(provider)) {
                        ForEach(ids, id: \.self) { model in
                            Button { api.selectProviderModel(provider: provider, model: model, allowRestoredChange: canChooseProvider) } label: {
                                if provider == api.providerID && model == api.model {
                                    Label(model, systemImage: "checkmark")
                                } else { Text(model) }
                            }
                        }
                    }
                }
            }
        } else {
            ForEach(api.visibleIDs, id: \.self) { model in
                Button { api.select(model) } label: {
                    if model == api.model { Label(api.modelTitle(model), systemImage: "checkmark") }
                    else { Text(api.modelTitle(model)) }
                }
            }
        }
    }

    var body: some View {
        Menu {
            if api.engineID == "hermes" {
                let visible = api.hermesCatalogModels.filter { $0.enabled == true }
                let selected = visible.first { $0.id == api.model }
                OpenCodeInlineModelMenu(models: visible, providers: api.hermesCatalogProviders,
                                        current: selected.map { ModelRef(id: $0.id, providerID: $0.providerID) },
                                        title: [api.providerName, api.modelTitle(api.model)].filter { !$0.isEmpty }.joined(separator: " | "),
                                        onPick: { api.select($0.id) },
                                        refresh: { api.run { try await api.loadModels(); try await api.loadHermesProviders() } })
                    .disabled(locked)
            } else {
                Menu {
                    modelChoices
                } label: {
                    Label([api.providerName, api.modelTitle(api.model)].filter { !$0.isEmpty }.joined(separator: " | "), systemImage: "cpu")
                }
                .disabled(locked)
            }
            if !levels.isEmpty {
                Button(action: openReasoningSlider) {
                    Label(ReasoningDepth.title, systemImage: "slider.horizontal.3")
                }
                .disabled(locked)
            }
            if api.supportsFast {
                Toggle(isOn: Binding(get: { api.fast }, set: { value in
                    if !locked { api.setFast(value) }
                })) {
                    Label("Быстрый режим", systemImage: api.fast ? "bolt.fill" : "bolt")
                }
                .disabled(locked)
            }
            Divider()
            Menu {
                if api.nativeAccessRequired {
                    ForEach(NativeChatAccessMode.allCases) { mode in
                        Button { nativeMode = mode } label: {
                            Label(nativeAccessTitle(mode), systemImage: nativeMode == mode ? "checkmark" : mode.symbol)
                        }
                        .disabled(mode == .plan && !api.supportsAdvisoryPlan)
                    }
                    if !api.supportsAdvisoryPlan {
                        Text(verbatim: CatalogLanguage.text("Обновите сервер для Plan", "Update server for Plan", "Оновіть сервер для Plan"))
                    }
                    Text(verbatim: CatalogLanguage.text("Plan не изолирует файлы", "Plan does not isolate files", "Plan не ізолює файли"))
                } else {
                    Button { readOnly = true } label: {
                        Label(readAccessTitle, systemImage: readOnly ? "checkmark" : "eye")
                    }
                    Button { readOnly = false } label: {
                        Label(writeAccessTitle, systemImage: !readOnly ? "checkmark" : "hammer")
                    }
                }
            } label: {
                Label(CatalogLanguage.text("Доступ агента", "Agent access", "Доступ агента") + " · " +
                      (api.nativeAccessRequired ? nativeAccessTitle(nativeMode) : (readOnly ? readAccessTitle : writeAccessTitle)),
                      systemImage: "hand.raised")
            }
            .disabled(locked || accessLocked)
            Divider()
            Button(action: onRename) {
                Label("Переименовать чат", systemImage: "pencil")
            }
            .disabled(!canManageChat || locked)
            Button(role: .destructive, action: onRemove) {
                Label(api.engineID == "codex" ? L10n.text("Удалить чат") :
                      CatalogLanguage.text("Архивировать чат", "Archive chat", "Архівувати чат"),
                      systemImage: api.engineID == "codex" ? "trash" : "archivebox")
            }
            .disabled(!canManageChat || locked)
        } label: {
            ChatHeaderButtonGlyph(symbol: "ellipsis")
        }
        .accessibilityLabel("Модель и режим")
        .sheet(item: $reasoningRequest) { request in
            ReasoningSliderSheet(request: request) { value in
                guard request.scope == api.menuReceiptScope,
                      request.providerID == api.providerID, request.modelID == api.model,
                      !locked, let value, api.levels.contains(value) else { return }
                if value != api.effort { api.setEffort(value) }
            }
        }
    }
}
