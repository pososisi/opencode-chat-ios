import SwiftUI

struct CustomProviderView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private let existing: CustomProviderInput?

    @State private var name = ""
    @State private var providerID = ""
    @State private var baseURL = ""
    @State private var models = ""
    @State private var apiKey = ""
    @State private var runtime: CustomProviderRuntime = .chatCompletions
    @State private var isSaving = false
    @State private var errorText: String?
    @State private var didEditID = false

    init(existing: CustomProviderInput? = nil) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _providerID = State(initialValue: existing?.providerID ?? "")
        _baseURL = State(initialValue: existing?.baseURL ?? "")
        _models = State(initialValue: existing?.modelIDs.joined(separator: ", ") ?? "")
        _runtime = State(initialValue: existing?.runtime ?? .chatCompletions)
        _didEditID = State(initialValue: existing != nil)
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            List {
                Section {
                    ModelProviderEditorHeading(
                        title: existing == nil ? L10n.text("Custom key") : L10n.text("Редактировать провайдера"),
                        detail: L10n.text("Свой OpenAI-совместимый провайдер: название, адрес API и ключ.")
                    )
                }.listRowBackground(AppTheme.cardBackground)

                Section {
                    TextField("Название, например «Мой сервер»", text: $name)
                        .textInputAutocapitalization(.words)
                        .onChange(of: name) { value in
                            guard !didEditID else { return }
                            providerID = Self.slug(from: value)
                        }

                    TextField("ID провайдера, например my-server", text: Binding(
                        get: { providerID },
                        set: { value in
                            didEditID = true
                            providerID = value.lowercased().filter { character in
                                character.isASCII && (character.isLetter || character.isNumber
                                    || character == "-" || character == "_" || character == ".")
                            }
                        }
                    ))
                    .disabled(existing != nil)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                } header: {
                    Text("Провайдер")
                } footer: {
                    Text("ID используется в opencode.json и в выборе модели. Разрешены латинские буквы, цифры, точка, дефис и подчёркивание.")
                }.listRowBackground(AppTheme.cardBackground)

                Section {
                    TextField(CatalogLanguage.text("HTTPS-адрес API", "HTTPS API address", "HTTPS-адреса API"), text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    Picker("Протокол API", selection: $runtime) {
                        if existing?.runtime == .preserve {
                            Text(verbatim: CustomProviderRuntime.preserve.title).tag(CustomProviderRuntime.preserve)
                        }
                        Text(CustomProviderRuntime.chatCompletions.title).tag(CustomProviderRuntime.chatCompletions)
                        Text(CustomProviderRuntime.responses.title).tag(CustomProviderRuntime.responses)
                    }
                    .pickerStyle(.menu)
                    .tint(AppTheme.accent)

                    SecureField(existing == nil ? L10n.text("API-ключ") : L10n.text("Новый ключ (необязательно)"), text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                } header: {
                    Text("API")
                } footer: {
                    Text("Адрес должен быть OpenAI-совместимым и обычно заканчивается на /v1.")
                    Text("Выберите протокол, который поддерживает ваш провайдер.")
                    if existing != nil {
                        Text("Перед сменой адреса удалите прежние сохранённые ключи.")
                    }
                }.listRowBackground(AppTheme.cardBackground)

                Section {
                    TextField(
                        "model-1.0, model-4.5",
                        text: $models,
                        axis: .vertical
                    )
                    .lineLimit(2...6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    ProviderModelSuggestions(baseURL: baseURL, key: apiKey, mode: .openAI, models: $models)
                } header: {
                    Text("Модели")
                } footer: {
                    Text("Перечислите ID моделей через запятую или с новой строки. Они появятся во вкладке «Модели» и в выборе модели в чате.")
                }.listRowBackground(AppTheme.cardBackground)

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.danger)
                    }
                }

                Section {
                    Text("Провайдер будет записан в opencode.json на сервере OpenCode и сразу станет доступен в приложении.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }.listRowBackground(AppTheme.cardBackground)
            }
            .settingsSurface()
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L10n.text(existing == nil ? "Custom key" : "Редактировать провайдера"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Отмена").accentActionForeground(minimumContrast: 4.5) }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Сохранить") { save() }.tint(AppTheme.accent).disabled(!canSave)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isSaving)
    }

    private var canSave: Bool {
        !isSaving
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !providerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !CustomProviderInput.isBuiltin(providerID)
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || existing?.baseURL == baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
            && !modelList.isEmpty
    }

    private var modelList: [String] {
        ProviderModelDiscovery.ids(in: models)
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        errorText = nil

        let input = CustomProviderInput(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            providerID: providerID.trimmingCharacters(in: .whitespacesAndNewlines),
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            modelIDs: modelList,
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            runtime: runtime
        )

        Task { @MainActor in
            let success = await store.createCustomProvider(input, editing: existing != nil)
            isSaving = false

            if success {
                dismiss()
            } else {
                errorText = store.errorMessage ?? "Не удалось создать провайдера."
                store.clearError()
            }
        }
    }

    private static func slug(from value: String) -> String {
        let transliteration: [Character: String] = [
            "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e",
            "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
            "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
            "ф": "f", "х": "h", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sch",
            "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"
        ]

        var result = ""
        for character in value.lowercased() {
            if let mapped = transliteration[character] {
                result += mapped
            } else if character.isASCII,
                      character.isLetter || character.isNumber {
                result.append(character)
            } else if character == " " || character == "-" || character == "_" {
                result.append("-")
            }
        }

        while result.contains("--") {
            result = result.replacingOccurrences(of: "--", with: "-")
        }

        let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: "-_."))
        return trimmed.isEmpty ? "custom" : trimmed
    }
}
