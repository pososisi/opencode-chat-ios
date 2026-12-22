import SwiftUI

struct CustomProviderView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private let existing: CustomProviderInput?

    @State private var name = ""
    @State private var providerID = ""
    @State private var baseURL = ""
    @State private var models = ""
    @State private var apiKey = ""
    @State private var isSaving = false
    @State private var errorText: String?
    @State private var didEditID = false

    init(existing: CustomProviderInput? = nil) {
        self.existing = existing
        _name = State(initialValue: existing?.name ?? "")
        _providerID = State(initialValue: existing?.providerID ?? "")
        _baseURL = State(initialValue: existing?.baseURL ?? "")
        _models = State(initialValue: existing?.modelIDs.joined(separator: ", ") ?? "")
        _didEditID = State(initialValue: existing != nil)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [AppTheme.accentSecondary, AppTheme.accent],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            Image(systemName: "key.horizontal.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 44, height: 44)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Custom key")
                                .font(.headline)
                            Text("Свой OpenAI-совместимый провайдер: название, адрес API и ключ.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    TextField("Название, например «Мой сервер»", text: $name)
                        .textInputAutocapitalization(.words)
                        .onChange(of: name) { value in
                            guard !didEditID else { return }
                            providerID = Self.slug(from: value)
                        }

                    TextField("ID провайдера, например my-server", text: $providerID)
                        .disabled(existing != nil)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: providerID) { value in
                            let filtered = value
                                .lowercased()
                                .filter { character in
                                    character.isASCII
                                        && (character.isLetter || character.isNumber
                                            || character == "-" || character == "_" || character == ".")
                                }
                            if filtered != value {
                                providerID = filtered
                            }
                            didEditID = !providerID.isEmpty
                        }
                } header: {
                    Text("Провайдер")
                } footer: {
                    Text("ID используется в opencode.json и в выборе модели. Разрешены латинские буквы, цифры, точка, дефис и подчёркивание.")
                }

                Section {
                    TextField("https://api.example.com/v1", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    SecureField(existing == nil ? L10n.text("API-ключ") : L10n.text("Новый ключ (необязательно)"), text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                } header: {
                    Text("API")
                } footer: {
                    Text("Адрес должен быть OpenAI-совместимым и обычно заканчивается на /v1.")
                    if existing != nil {
                        Text("Перед сменой адреса удалите прежние сохранённые ключи.")
                    }
                }

                Section {
                    TextField(
                        "model-a, model-b",
                        text: $models,
                        axis: .vertical
                    )
                    .lineLimit(2...6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                } header: {
                    Text("Модели")
                } footer: {
                    Text("Перечислите ID моделей через запятую или с новой строки. Они появятся во вкладке «Модели» и в выборе модели в чате.")
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.danger)
                    }
                }

                Section {
                    Button {
                        save()
                    } label: {
                        HStack(spacing: 8) {
                            if isSaving {
                                ProgressView()
                            }
                            Text(L10n.text(isSaving ? "Сохраняем…" : (existing == nil ? "Создать провайдера" : "Сохранить")))
                                .font(.body.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(isSaving || !canSave ? Color.secondary : AppTheme.accent)
                    }
                    .disabled(!canSave)
                } footer: {
                    Text("Провайдер будет записан в opencode.json на сервере OpenCode и сразу станет доступен в приложении.")
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L10n.text(existing == nil ? "Custom key" : "Редактировать провайдера"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") {
                        dismiss()
                    }
                    .disabled(isSaving)
                }
            }
        }
    }

    private var canSave: Bool {
        !isSaving
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !providerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || existing?.baseURL == baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
            && !modelList.isEmpty
    }

    private var modelList: [String] {
        models
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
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
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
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
