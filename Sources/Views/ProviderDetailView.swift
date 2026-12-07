import SwiftUI

struct ProviderDetailView: View {
    let providerID: UUID

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var newModel = ""

    private var provider: ModelProvider? {
        store.provider(id: providerID)
    }

    var body: some View {
        Form {
            Section("Провайдер") {
                TextField("Название", text: $name)
                TextField("Base URL", text: $baseURL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                SecureField("API ключ", text: $apiKey)
            }

            Section("Модели") {
                ForEach(provider?.models ?? [], id: \.self) { model in
                    Text(model)
                }
                .onDelete { offsets in
                    let models = provider?.models ?? []
                    for index in offsets {
                        store.removeModel(models[index], from: providerID)
                    }
                }

                HStack {
                    TextField("Название модели", text: $newModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Добавить") {
                        let model = newModel.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !model.isEmpty else { return }
                        store.addModels([model], to: providerID)
                        newModel = ""
                    }
                    .disabled(newModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if provider != nil {
                Section {
                    Button(role: .destructive) {
                        store.deleteProvider(providerID)
                        dismiss()
                    } label: {
                        Label("Удалить провайдера", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(provider?.name ?? "Провайдер")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onDisappear(perform: save)
    }

    private func load() {
        guard let provider else { return }
        name = provider.name
        baseURL = provider.baseURL
        apiKey = provider.apiKey
    }

    private func save() {
        guard var provider else { return }
        provider.name = name.isEmpty ? provider.name : name
        provider.baseURL = baseURL
        provider.apiKey = apiKey
        store.update(provider)
    }
}
