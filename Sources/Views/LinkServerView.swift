import SwiftUI
import UIKit

struct LinkServerView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case password = "Адрес"
        case link = "Ссылка"

        var id: String { rawValue }
    }

    @EnvironmentObject private var store: AppStore
    @Binding var name: String
    let onConnected: (EngineCredentials) -> Void

    @State private var enteringPassword = false
    @State private var mode: Mode = .password
    @State private var link = ""
    @State private var serverURL = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var errorText: String?

    private let command = #"bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/opencode-setup.sh)""#

    var body: some View {
        WelcomePage(title: enteringPassword ? "Пароль" : "OpenCode",
                    detail: enteringPassword ? serverURL : "OpenCode 2 · API v2",
                    symbol: enteringPassword ? "lock.fill" : "chevron.left.forwardslash.chevron.right") {
            if !enteringPassword {
                EngineNameField(name: $name)
                Picker("Способ", selection: $mode) {
                    ForEach(Mode.allCases) { item in Text(item.rawValue).tag(item) }
                }.pickerStyle(.segmented).onChange(of: mode) { _ in errorText = nil }
            }
            VStack(alignment: .leading, spacing: 12) {
                if enteringPassword {
                    SecureField("Пароль OpenCode", text: $password)
                        .textContentType(.password).submitLabel(.go).onSubmit(connect)
                    Text("Введите OPENCODE_PASSWORD или оставьте поле пустым, если пароля нет.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if mode == .password {
                    Text("Адрес сервера").font(.headline)
                    TextField("https://code.example.com", text: $serverURL)
                        .keyboardType(.URL).submitLabel(.next).onSubmit(advance)
                } else {
                    Text("Одноразовая ссылка").font(.headline)
                    SecureField("https://…/auth/connect/…", text: $link).submitLabel(.go).onSubmit(connect)
                }
            }
            .connectionField()
            if let errorText { Text(errorText).font(.subheadline).foregroundStyle(.red) }
            if mode == .password && !enteringPassword {
                WelcomeAction(title: "Далее", action: advance).disabled(!canConnect)
            } else {
                WelcomeAction(title: isConnecting ? "Подключаемся…" : "Подключиться", action: connect)
                    .disabled(!canConnect)
            }
            if enteringPassword {
                Button("Изменить адрес") {
                    password = ""; errorText = nil; enteringPassword = false
                }
            } else if mode == .password {
                DisclosureGroup("Как запустить сервер?") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Нужен установленный совместимый OpenCode 2. Команда запускает сервер и запоминает адрес.")
                        SetupCommand(display: command, command: command)
                        Text("Введите свой пароль при первом запуске. Повторите команду для остановки. Направьте HTTPS‑прокси на 127.0.0.1:4096.")
                    }.font(.subheadline).padding(.top, 12)
                }
            } else {
                SetupCommand(display: "opencode pair", command: "opencode pair")
                Text("Запустите команду на сервере и вставьте полученную ссылку. Адрес сервера должен быть доступен с iPhone.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }.disabled(isConnecting)
    }

    private func advance() {
        guard let url = OpenCodeClient.normalizeBaseURL(serverURL),
              url.user == nil, url.password == nil,
              let host = url.host, !host.contains(" ") else {
            errorText = "Проверьте адрес сервера"
            return
        }
        serverURL = url.absoluteString
        errorText = nil
        enteringPassword = true
    }

    private var canConnect: Bool {
        guard !isConnecting else { return false }
        switch mode {
        case .password:
            return !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .link:
            return !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func connect() {
        guard canConnect else { return }

        isConnecting = true
        errorText = nil

        let currentMode = mode
        let linkValue = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlValue = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let passwordValue = password

        Task { @MainActor in
            let success: Bool
            switch currentMode {
            case .password:
                success = await store.connect(baseURL: urlValue, password: passwordValue, loadWorkspace: false)
            case .link:
                success = await store.connect(usingLink: linkValue, loadWorkspace: false)
            }

            isConnecting = false
            if success, let connection = store.connection {
                onConnected(EngineCredentials(address: connection.baseURL, secret: connection.password))
            } else {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }
}
