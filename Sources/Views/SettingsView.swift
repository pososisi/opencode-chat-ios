import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showImport = false
    @State private var showNewProvider = false
    @State private var newProviderName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Модели и провайдеры") {
                    ForEach(store.providers) { provider in
                        NavigationLink {
                            ProviderDetailView(providerID: provider.id)
                        } label: {
                            ProviderRow(provider: provider)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            store.deleteProvider(store.providers[index].id)
                        }
                    }

                    Button {
                        newProviderName = ""
                        showNewProvider = true
                    } label: {
                        Label("Добавить провайдера", systemImage: "plus.circle.fill")
                    }
                }

                Section("Импорт") {
                    Button {
                        showImport = true
                    } label: {
                        Label("Извлечь модели из ссылки", systemImage: "link")
                    }
                }

                Section("Облачная память") {
                    Toggle(isOn: $store.cloudEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("MEGA")
                            Text("Синхронизация появится в следующей версии")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(true)
                }

                Section("О приложении") {
                    HStack {
                        Text("Версия")
                        Spacer()
                        Text("0.1.0")
                            .foregroundStyle(.secondary)
                    }

                    Text("OpenCode Chat — мобильный клиент для проектов и моделей.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Настройки")
            .sheet(isPresented: $showImport) {
                ImportLinkView()
            }
            .alert("Новый провайдер", isPresented: $showNewProvider) {
                TextField("Название", text: $newProviderName)
                Button("Отмена", role: .cancel) {}
                Button("Добавить") {
                    let name = newProviderName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        _ = store.addProvider(name: name)
                    }
                }
            }
        }
    }
}

private struct ProviderRow: View {
    let provider: ModelProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(provider.name)
                .font(.headline)
            Text(provider.models.isEmpty ? "Модели не добавлены" : "\(provider.models.count) моделей")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
