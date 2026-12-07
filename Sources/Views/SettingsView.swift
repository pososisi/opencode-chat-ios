import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var confirmDisconnect = false

    var body: some View {
        NavigationStack {
            List {
                Section("Сервер OpenCode") {
                    if let connection = store.connection {
                        LabeledContent("Адрес") {
                            Text(connection.baseURL)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        LabeledContent("Версия") {
                            Text(store.serverInfo?.version ?? "—")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Не подключено")
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Label("Проверить соединение", systemImage: "arrow.clockwise")
                    }

                    Button(role: .destructive) {
                        confirmDisconnect = true
                    } label: {
                        Label("Отключиться", systemImage: "xmark.circle")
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
                        Text("0.2.0")
                            .foregroundStyle(.secondary)
                    }

                    Text("OpenCode Chat — мобильный клиент к вашему серверу OpenCode: проекты, чаты, модели и провайдеры.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Настройки")
            .confirmationDialog(
                "Отключиться от OpenCode?",
                isPresented: $confirmDisconnect,
                titleVisibility: .visible
            ) {
                Button("Отключиться", role: .destructive) {
                    store.disconnect()
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Ссылку можно будет ввести заново.")
            }
        }
    }
}
