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
            ProviderCard(id: "chatgpt", name: "ChatGPT", active: api.providerID == "chatgpt", info: nil)
        ]
        if let provider = api.customProvider, api.providersSupported {
            cards.append(ProviderCard(
                id: "custom",
                name: provider["name"] as? String ?? "API",
                active: api.providerID == "custom",
                info: provider
            ))
        }
        return cards
    }

    private var modelIDs: [String] {
        Array(Set(api.models.compactMap { $0["model"] as? String })).sorted()
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func titleForModel(_ id: String) -> String {
        let item = api.models.first { $0["model"] as? String == id }
        return item?["displayName"] as? String ?? item?["name"] as? String ?? id
    }

    private func displayedIDs(_ card: ProviderCard) -> [String] {
        guard card.active else { return [] }
        if query.isEmpty || card.name.localizedCaseInsensitiveContains(query) || card.id.localizedCaseInsensitiveContains(query) {
            return modelIDs
        }
        return modelIDs.filter { $0.localizedCaseInsensitiveContains(query) || titleForModel($0).localizedCaseInsensitiveContains(query) }
    }

    private var filteredCards: [ProviderCard] {
        guard !query.isEmpty else { return providerCards }
        return providerCards.filter { card in
            card.name.localizedCaseInsensitiveContains(query)
                || card.id.localizedCaseInsensitiveContains(query)
                || !displayedIDs(card).isEmpty
        }
    }

    var body: some View {
        ModelCatalogSurface(search: $search, refresh: refreshModels) {
            if api.busy && modelIDs.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Загружаем модели…").foregroundStyle(.secondary)
                }.listRowBackground(AppTheme.cardBackground)
            }
            if filteredCards.isEmpty {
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
                ForEach(filteredCards) { provider in
                    providerSection(provider)
                }
                Section {
                    Text("Отмеченные модели доступны в меню чата. Скрытые здесь можно включить обратно.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if api.visibleIDs.isEmpty {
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
            if api.engineID == "codex" && api.providersSupported && api.customProvider == nil {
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
            Button("Удалить", role: .destructive) { api.run { try await api.deleteProvider() } }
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

    private func providerSection(_ provider: ProviderCard) -> some View {
        ModelProviderSection {
            ModelProviderHeader(
                title: provider.name,
                subtitle: provider.active
                    ? "\(api.visibleIDs.count) / \(modelIDs.count)"
                    : L10n.text("Выберите провайдера, чтобы увидеть модели"),
                active: provider.active,
                onActivation: api.engineID == "codex" && api.providersSupported ? {
                    if !provider.active { api.run { try await api.chooseProvider(provider.id) } }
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
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label("Удалить провайдера", systemImage: "trash")
                        }
                    } label: { ModelProviderMenuIcon() }
                    .buttonStyle(.borderless).accessibilityLabel("Редактировать провайдера")
                }
            }
            .disabled(api.busy)
        } rows: {
            ForEach(displayedIDs(provider), id: \.self) { id in
                let title = titleForModel(id)
                let enabled = !api.hiddenModelIDs.contains(id)
                ModelToggleRow(
                    title: title,
                    subtitle: id == title ? "" : id,
                    isEnabled: enabled,
                    isAvailable: !api.busy,
                    onToggle: { api.setModelVisible(id, !enabled) }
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
                    TextField("gpt-6.3-astra", text: $model)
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
    var body: some View {
        Menu {
            if let onHistory {
                Button(action: onHistory) { Label("История процессов", systemImage: "clock.arrow.circlepath") }
                Divider()
            }
            Picker("Модель", selection: Binding(get: { api.model }, set: { api.select($0) })) {
                ForEach(api.visibleIDs, id: \.self) { Text($0).tag($0) }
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
