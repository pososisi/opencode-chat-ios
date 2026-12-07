import SwiftUI

struct ImportLinkView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var link = ""
    @State private var isWorking = false
    @State private var errorText: String?
    @State private var found: [String] = []
    @State private var selected: Set<String> = []
    @State private var targetProviderID: UUID?

    var body: some View {
        NavigationStack {
            Form {
                Section("Ссылка или текст") {
                    TextField("https://…", text: $link, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .lineLimit(2...4)

                    Button {
                        extract()
                    } label: {
                        if isWorking {
                            ProgressView()
                        } else {
                            Label("Извлечь модели", systemImage: "magnifyingglass")
                        }
                    }
                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isWorking)
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                if !found.isEmpty {
                    Section("Найдено моделей: \(found.count)") {
                        ForEach(found, id: \.self) { model in
                            Button {
                                if selected.contains(model) {
                                    selected.remove(model)
                                } else {
                                    selected.insert(model)
                                }
                            } label: {
                                HStack {
                                    Text(model)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: selected.contains(model) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected.contains(model) ? AppTheme.accent : Color.secondary)
                                }
                            }
                        }
                    }

                    Section("Добавить провайдеру") {
                        Picker("Провайдер", selection: $targetProviderID) {
                            Text("Выберите").tag(nil as UUID?)
                            ForEach(store.providers) { provider in
                                Text(provider.name).tag(Optional(provider.id))
                            }
                        }

                        Button("Добавить \(selected.count) моделей") {
                            if let targetProviderID {
                                store.addModels(Array(selected), to: targetProviderID)
                                dismiss()
                            }
                        }
                        .disabled(selected.isEmpty || targetProviderID == nil)
                    }
                }
            }
            .navigationTitle("Импорт моделей")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func extract() {
        isWorking = true
        errorText = nil
        found = []
        selected = []

        let input = link

        Task {
            do {
                let models = try await ModelExtractor.fetchModels(from: input)
                await MainActor.run {
                    found = models
                    selected = Set(models)
                    if models.isEmpty {
                        errorText = "Модели не найдены. Попробуйте другую ссылку или вставьте текст страницы."
                    }
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    errorText = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }
}
