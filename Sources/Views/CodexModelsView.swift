import SwiftUI

func codexReasoningTitle(_ value: String) -> String {
    switch value.lowercased() {
    case "none": return L10n.text("Без рассуждения")
    case "minimal": return L10n.text("Минимальный")
    case "low": return L10n.text("Лёгкий")
    case "medium": return L10n.text("Средний")
    case "high": return L10n.text("Сложный")
    case "xhigh": return L10n.text("Очень сложный")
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
        var id: String { card.id }
    }

    private var filteredGroups: [ProviderGroup] {
        let query = CatalogQuery(search)
        return providerCards.compactMap { card -> ProviderGroup? in
            let providerFields = [card.name, card.id]
            let matchesProvider = query.matches(providerFields)
            let catalog = api.catalog(for: card.id)
            let titles = Dictionary(catalog.compactMap { item -> (String, String)? in
                guard let id = item["model"] as? String else { return nil }
                return (id, item["displayName"] as? String ?? item["name"] as? String ?? id)
            }, uniquingKeysWith: { first, _ in first })
            let models = api.IDs(for: card.id).compactMap { id -> ModelEntry? in
                let title = titles[id] ?? id
                guard matchesProvider || query.matches(providerFields + [id, title]) else { return nil }
                return ModelEntry(id: id, title: title)
            }
            guard matchesProvider || !models.isEmpty else { return nil }
            return ProviderGroup(card: card, models: models)
        }
    }

    var body: some View {
        let groups = filteredGroups
        ModelCatalogSurface(search: $search, refresh: refreshModels) {
            if api.busy && modelIDs.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Загружаем модели…").foregroundStyle(.secondary)
                }.listRowBackground(AppTheme.cardBackground)
            }
            if groups.isEmpty {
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
            if api.engineID == "codex" && api.providersSupported && (api.multiProviderSupported || api.customProviders.isEmpty) {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { openEditor(nil) } label: {
                        Image(systemName: "plus.circle")
                    }
                    .accessibilityLabel("Добавить провайдера")
                }
            }
        }
        .sheet(isPresented: $edit, onDismiss: { key = ""; saveError = nil }) {
            editorSheet
        }
        .alert("Удалить провайдера?", isPresented: $confirmDelete) {
            Button("Удалить", role: .destructive) { api.run { try await api.deleteProvider(id: deletingID) } }
            Button("Отмена", role: .cancel) {}
        }
    }

    @MainActor
    private func refreshModels() async {
        guard !api.busy else { return }
        api.busy = true
        defer { api.busy = false }
        do { try await api.loadModels() }
        catch { api.error = error.localizedDescription }
    }

    private func providerSection(_ group: ProviderGroup) -> some View {
        let provider = group.card
        return ModelProviderSection {
            ModelProviderHeader(
                title: provider.name,
                subtitle: api.multiProviderSupported || provider.active
                    ? "\(api.IDs(for: provider.id, visibleOnly: true).count) / \(api.IDs(for: provider.id).count)"
                    : L10n.text("Выберите провайдера, чтобы увидеть модели"),
                active: provider.active,
                onActivation: api.engineID == "codex" && api.providersSupported ? {
                    if api.multiProviderSupported { api.setProviderVisible(provider.id, !provider.active) }
                    else if !provider.active { api.run { try await api.chooseProvider(provider.id) } }
                } : nil
            ) {
                if let info = provider.info {
                    Menu {
                        Button { openEditor(info) } label: {
                            Label("Редактировать провайдера", systemImage: "pencil")
                        }
                        Button { openEditor(info, keyOnly: true) } label: {
                            Label("API-ключи", systemImage: "key.horizontal")
                        }
                        Button(role: .destructive) { deletingID = provider.id; confirmDelete = true } label: {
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
                    subtitle: id == entry.title ? "" : id,
                    isEnabled: enabled,
                    isAvailable: !api.busy,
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
                    LabeledContent(L10n.text("Протокол API"), value: "Responses API")
                        .foregroundStyle(.secondary)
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
                try await api.saveProvider(
                    id: editingID,
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    model: model.trimmingCharacters(in: .whitespacesAndNewlines),
                    baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                    key: secret
                )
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
    var onHistory: (() -> Void)? = nil
    var canChooseProvider = false
    var body: some View {
        Menu {
            if let onHistory {
                Button(action: onHistory) { Label("История процессов", systemImage: "clock.arrow.circlepath") }
                Divider()
            }
            if api.multiProviderSupported && canChooseProvider {
                ForEach(api.providerIDs, id: \.self) { provider in
                    let ids = api.IDs(for: provider, visibleOnly: true)
                    if !ids.isEmpty {
                        Menu(api.providerTitle(provider)) {
                            ForEach(ids, id: \.self) { model in
                                Button { api.selectProviderModel(provider: provider, model: model) } label: {
                                    if provider == api.providerID && model == api.model { Label(model, systemImage: "checkmark") }
                                    else { Text(model) }
                                }
                            }
                        }
                    }
                }
            } else {
                Picker("Модель", selection: Binding(get: { api.model }, set: { api.select($0) })) {
                    ForEach(api.visibleIDs, id: \.self) { Text($0).tag($0) }
                }
            }
            if !api.levels.isEmpty {
                Picker("Рассуждение", selection: Binding(get: { api.effort }, set: { api.setEffort($0) })) {
                    ForEach(api.levels, id: \.self) { Text(codexReasoningTitle($0)).tag($0) }
                }
            }
            if api.supportsFast { Toggle(isOn: Binding(get: { api.fast }, set: { api.setFast($0) })) { Label("Быстрый режим", systemImage: "bolt.fill") } }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(AppTheme.primaryInk)
                .frame(width: 44, height: 44)
                .background(ChromeCircleBackground(diameter: 44)).contentShape(Circle())
        }.accessibilityLabel("Модель и режим").disabled(api.busy)
    }
}
