import SwiftUI
import UIKit

struct LinkServerView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case password = "Адрес"
        case link = "Ссылка"

        var id: String { rawValue }
    }

    @EnvironmentObject private var store: AppStore

    @State private var enteringPassword = false
    @State private var mode: Mode = .password
    @State private var link = ""
    @State private var serverURL = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var errorText: String?

    private let command = "OPENCODE_PASSWORD=\"$(openssl rand -hex 24)\"\nexport OPENCODE_PASSWORD\nprintf '%s\\n' \"$OPENCODE_PASSWORD\"\nopencode serve --hostname 127.0.0.1 --port 4096"

    var body: some View {
        WelcomePage(title: enteringPassword ? "Пароль" : "OpenCode",
                    detail: enteringPassword ? serverURL : "Подключитесь к серверу OpenCode 2 с API v2. Проверено в проекте на версии 2.5.0.") {
            if !enteringPassword {
                Picker("Способ", selection: $mode) {
                    ForEach(Mode.allCases) { item in Text(item.rawValue).tag(item) }
                }.pickerStyle(.segmented).onChange(of: mode) { _ in errorText = nil }
            }
            VStack(alignment: .leading, spacing: 12) {
                if enteringPassword {
                    SecureField("Пароль OpenCode", text: $password)
                        .textContentType(.password).submitLabel(.go).onSubmit(connect)
                    Text("Используйте значение OPENCODE_PASSWORD. Если пароль не задан, оставьте поле пустым.")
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
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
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
                        Text("Установите OpenCode 2 и проверьте версию командой opencode --version. Выполните в папке проекта на сервере с OpenSSL.")
                        SetupCommand(display: command, command: command)
                        Text("Первая строка вывода — ваш пароль. Сохраните его. Для доступа с iPhone направьте HTTPS‑прокси на 127.0.0.1:4096 и введите его внешний адрес выше.")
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
                success = await store.connect(baseURL: urlValue, password: passwordValue)
            case .link:
                success = await store.connect(usingLink: linkValue)
            }

            isConnecting = false
            if !success {
                errorText = store.errorMessage
                store.clearError()
            }
        }
    }
}
