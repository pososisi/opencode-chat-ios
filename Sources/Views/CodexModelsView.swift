import SwiftUI

func codexReasoningTitle(_ value: String) -> String {
    switch value.lowercased() {
    case "none": return "Без рассуждения"
    case "minimal": return "Минимальный"
    case "low": return "Лёгкий"
    case "medium": return "Средний"
    case "high": return "Сложный"
    case "xhigh": return "Очень сложный"
    case "pro": return "Профессиональный"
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

    var body: some View {
        List {
            Section("Провайдер") {
                Button {
                    api.run { try await api.chooseProvider("chatgpt") }
                } label: {
                    providerRow("ChatGPT", "Модели подписки OpenAI", active: api.providerID == "chatgpt")
                }.disabled(api.busy || !api.providersSupported)
                if let provider = api.customProvider {
                    Button {
                        api.run { try await api.chooseProvider("custom") }
                    } label: {
                        providerRow(provider["name"] as? String ?? "API", provider["model"] as? String ?? "", active: api.providerID == "custom")
                    }.disabled(api.busy)
                    Button("Заменить API-провайдер") { edit = true }.disabled(api.busy)
                    Button("Удалить API-ключ", role: .destructive) { confirmDelete = true }.disabled(api.busy)
                } else if api.providersSupported {
                    Button { edit = true } label: { Label("Добавить API-провайдер", systemImage: "plus.circle") }
                } else {
                    Text("Обновите сервер для подключения собственного API.").foregroundStyle(.secondary)
                }
                Text("Для собственного API нужна поддержка Responses API. Оплата происходит отдельно от подписки ChatGPT. Истории провайдеров разделены.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Доступные модели") {
                ForEach(api.models.compactMap { item in item["model"] as? String }, id: \.self) { id in
                    Button { api.select(id) } label: { providerRow(id, "", active: api.model == id) }.disabled(api.busy)
                }
                Button("Обновить модели") { api.run { try await api.loadModels() } }.disabled(api.busy)
            }
            Section("Параметры") {
                if !api.levels.isEmpty {
                    Picker("Уровень рассуждения", selection: $api.effort) {
                        ForEach(api.levels, id: \.self) { Text(codexReasoningTitle($0)).tag($0) }
                    }
                }
                if api.supportsFast { Toggle(isOn: $api.fast) { Label("Быстрый режим", systemImage: "bolt.fill") } }
                if api.levels.isEmpty && !api.supportsFast {
                    Text("Провайдер не сообщает дополнительные возможности модели.").foregroundStyle(.secondary)
                }
            }.disabled(api.busy)
        }
        .settingsSurface().navigationTitle("Модели")
        .sheet(isPresented: $edit, onDismiss: { key = "" }) {
            NavigationStack {
                Form {
                    Section("API-провайдер") {
                        TextField("Название", text: $name)
                        TextField("https://api.example.com/v1", text: $baseURL)
                            .textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("ID модели", text: $model)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("API-ключ", text: $key)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Section {
                        Text("Ключ хранится на сервере, не в приложении. Запросы к модели поступят только указанному HTTPS-провайдеру. Используйте посвящённый работе ключ и доверенный endpoint.")
                        Button("Сохранить") {
                            let secret = key
                            key = ""
                            edit = false
                            api.run { try await api.saveProvider(name: name, model: model, baseURL: baseURL, key: secret) }
                        }.disabled(name.isEmpty || model.isEmpty || key.isEmpty || baseURL.isEmpty)
                    }
                }.navigationTitle("Новый провайдер")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { edit = false } } }
            }
        }
        .confirmationDialog("Удалить ключ API с сервера?", isPresented: $confirmDelete) {
            Button("Удалить", role: .destructive) { api.run { try await api.deleteProvider() } }
        }
    }

    private func providerRow(_ title: String, _ subtitle: String, active: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
        }.foregroundStyle(.primary)
    }
}

struct CodexModelMenu: View {
    @EnvironmentObject private var api: CodexGateway
    var body: some View {
        Menu {
            Picker("Модель", selection: Binding(get: { api.model }, set: { api.select($0) })) {
                ForEach(api.models.compactMap { $0["model"] as? String }, id: \.self) { Text($0).tag($0) }
            }
            if !api.levels.isEmpty {
                Picker("Рассуждение", selection: $api.effort) {
                    ForEach(api.levels, id: \.self) { Text(codexReasoningTitle($0)).tag($0) }
                }
            }
            if api.supportsFast { Toggle(isOn: $api.fast) { Label("Быстрый режим", systemImage: "bolt.fill") } }
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
        }.accessibilityLabel("Модель и режим").disabled(api.busy)
    }
}
