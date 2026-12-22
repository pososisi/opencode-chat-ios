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
    @State private var name = ""
    @State private var model = ""
    @State private var baseURL = "https://api.openai.com/v1"
    @State private var key = ""
    @State private var edit = false
    @State private var confirmDelete = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var originalURL: String?

    var body: some View {
        List {
            providerSection
            availableModelsSection
        }
        .settingsSurface()
        .navigationTitle(Text("Модели"))
        .sheet(isPresented: $edit, onDismiss: { key = ""; saveError = nil }) {
            editorSheet
        }
        .confirmationDialog("Удалить провайдера?", isPresented: $confirmDelete) {
            Button("Удалить", role: .destructive) { api.run { try await api.deleteProvider() } }
        }
    }

    private var providerSection: some View {
        Section("Провайдер") {
            Button {
                api.run { try await api.chooseProvider("chatgpt") }
            } label: {
                providerRow("ChatGPT", L10n.text("Модели подписки OpenAI"), active: api.providerID == "chatgpt", provider: true)
            }.disabled(api.busy || !api.providersSupported)
            customProviderRows
            if !api.visibleIDs.isEmpty { defaultOptions }
            Text("Для собственного API нужна поддержка Responses API. Оплата происходит отдельно от подписки ChatGPT. Истории провайдеров разделены.")
                .font(.footnote).foregroundStyle(.secondary)
        }.listRowBackground(AppTheme.cardBackground)
    }

    @ViewBuilder private var customProviderRows: some View {
        if let provider = api.customProvider {
            Button {
                api.run { try await api.chooseProvider("custom") }
            } label: {
                providerRow(provider["name"] as? String ?? "API", provider["model"] as? String ?? "", active: api.providerID == "custom", provider: true)
            }.disabled(api.busy)
            Menu {
                Button { openEditor(provider) } label: { Label("Редактировать провайдера", systemImage: "pencil") }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить провайдера", systemImage: "trash") }
            } label: {
                Label("Управление провайдером", systemImage: "ellipsis.circle")
            }.disabled(api.busy)
        } else if api.providersSupported {
            Button { openEditor(nil) } label: { Label("Добавить API-провайдер", systemImage: "plus.circle") }
        } else {
            Text("Обновите сервер для подключения собственного API.").foregroundStyle(.secondary)
        }
    }

    private var defaultModel: Binding<String> {
        Binding(get: { api.providerDefaults.model }, set: { api.setDefaults(CodexModelChoice(model: $0)) })
    }

    private var defaultEffort: Binding<String> {
        Binding(get: { api.providerDefaults.effort }, set: {
            var value = api.providerDefaults
            value.effort = $0
            api.setDefaults(value)
        })
    }

    private var defaultFast: Binding<Bool> {
        Binding(get: { api.providerDefaults.fast }, set: {
            var value = api.providerDefaults
            value.fast = $0
            api.setDefaults(value)
        })
    }

    private var defaultOptions: some View {
        DisclosureGroup("Параметры по умолчанию · новые чаты") {
            Picker("Модель", selection: defaultModel) {
                ForEach(api.visibleIDs, id: \.self) { Text($0).tag($0) }
            }
            if !api.defaultLevels.isEmpty {
                Picker("Уровень рассуждения", selection: defaultEffort) {
                    ForEach(api.defaultLevels, id: \.self) { Text(codexReasoningTitle($0)).tag($0) }
                }
            }
            if api.defaultSupportsFast {
                Toggle(isOn: defaultFast) { Label("Быстрый режим", systemImage: "bolt.fill") }
            }
            Text("Эти параметры применяются к новым чатам. Параметры отдельного чата меняются в меню внутри чата.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var modelIDs: [String] {
        Array(Set(api.models.compactMap { $0["model"] as? String })).sorted()
    }

    private var availableModelsSection: some View {
        Section("Доступные модели") {
            ForEach(modelIDs, id: \.self) { id in
                modelRow(id)
            }
            Button("Обновить модели") { api.run { try await api.loadModels() } }.disabled(api.busy)
            Text("Отмеченные модели доступны в меню чата. Скрытые здесь можно включить обратно.")
                .font(.footnote).foregroundStyle(.secondary)
            if api.visibleIDs.isEmpty { Text("Включите модель для отправки запросов.").foregroundStyle(.secondary) }
        }.listRowBackground(AppTheme.cardBackground)
    }

    private func modelRow(_ id: String) -> some View {
        let visible = !api.hiddenModelIDs.contains(id)
        return Button { api.setModelVisible(id, !visible) } label: {
            providerRow(id, "", active: visible)
        }.disabled(api.busy)
        .accessibilityValue(Text(verbatim: L10n.text(visible ? "Показана" : "Скрыта")))
    }

    private var editorSheet: some View {
        NavigationStack {
            editorForm
                .navigationTitle(L10n.text(originalURL == nil ? "Новый провайдер" : "Редактировать провайдера"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Отмена") { edit = false }.disabled(saving) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") { save() }.disabled(!canSave)
                    }
                }
                .interactiveDismissDisabled(saving)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var canSave: Bool {
        !saving && !name.isEmpty && !model.isEmpty && !baseURL.isEmpty && (!key.isEmpty || originalURL == baseURL)
    }

    private var editorForm: some View {
        Form {
            Section {
                TextField("Название", text: $name)
                TextField("https://api.example.com/v1", text: $baseURL)
                    .textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("ID модели", text: $model)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(L10n.text(originalURL == nil ? "API-ключ" : "Новый ключ (необязательно)"), text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.password)
            } header: {
                Text("API-провайдер")
            } footer: {
                Text("Оставьте ключ пустым, чтобы сохранить текущий.")
            }
            if let saveError { Text(saveError).font(.footnote).foregroundStyle(AppTheme.danger) }
            Section {
                Text("Ключ хранится на сервере, не в приложении. Запросы к модели поступят только указанному HTTPS-провайдеру. Используйте посвящённый работе ключ и доверенный endpoint.")
                    .font(.footnote)
            }
        }
    }

    private func openEditor(_ provider: CodexJSON?) {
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
                try await api.saveProvider(name: name, model: model, baseURL: baseURL, key: secret)
                key = ""
                edit = false
            } catch {
                saveError = L10n.text("Не удалось сохранить провайдера. Проверьте настройки и подключение.")
            }
        }
    }

    private func providerRow(_ title: String, _ subtitle: String, active: Bool, provider: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if provider {
                if active { Text("Подключён").font(.caption).foregroundStyle(AppTheme.accent) }
            } else {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? AppTheme.accent : Color.secondary)
            }
        }.foregroundStyle(.primary)
    }
}

struct CodexModelMenu: View {
    @EnvironmentObject private var api: CodexGateway
    var body: some View {
        Menu {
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
