import SwiftUI
import UIKit

struct LinkServerView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case password = "Адрес и пароль"
        case link = "Ссылка opencode pair"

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

    var body: some View {
        ZStack {
            background

            ScrollView {
                VStack(spacing: 24) {
                    header
                    connectionCard
                    hint
                }
                .padding(.horizontal, 22)
                .padding(.top, 64)
                .padding(.bottom, 40)
            }
        }
    }

    private var background: some View {
        LinearGradient(
            colors: [
                AppTheme.accent.opacity(0.22),
                Color(uiColor: .systemBackground)
            ],
            startPoint: .topLeading,
            endPoint: .center
        )
        .ignoresSafeArea()
    }

    private var header: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(AppTheme.accent)
                    .frame(width: 76, height: 76)
                    .shadow(color: AppTheme.accent.opacity(0.35), radius: 18, y: 8)

                Image(systemName: "terminal.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text("Подключите OpenCode")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)

            Text("Введите адрес сервера и пароль OpenCode — или вставьте одноразовую ссылку из opencode pair.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !enteringPassword {
                Picker("Способ подключения", selection: $mode) {
                    ForEach(Mode.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            } else {
                Button("Изменить адрес") {
                    enteringPassword = false
                    password = ""
                    errorText = nil
                }.disabled(isConnecting)
                Text(serverURL).font(.caption)
            }

            if mode == .password {
                passwordFields
            } else {
                linkFields
            }

            if mode == .password && !enteringPassword {
                Button("Далее") {
                    serverURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let url = URL(string: serverURL), url.host != nil,
                          ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                          url.user == nil, url.password == nil else {
                        errorText = "Введите адрес с http:// или https://"
                        return
                    }
                    errorText = nil
                    enteringPassword = true
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
            } else {
                Button(action: connect) {
                    HStack(spacing: 8) {
                        if isConnecting {
                            ProgressView()
                                .tint(.white)
                        }
                        Text(isConnecting ? "Подключаемся…" : "Подключиться")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .foregroundStyle(.white)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(AppTheme.accent)
                    )
                    .opacity(canConnect ? 1 : 0.45)
                }
                .disabled(!canConnect)
            }

            if let errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private var passwordFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !enteringPassword {
                Text("Адрес сервера")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)

                TextField("https://4096-….docker.com", text: $serverURL, axis: .vertical)
                    .lineLimit(1...3)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.next)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )

            } else {
                Text("Пароль OpenCode")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)

                SecureField("OPENCODE_PASSWORD", text: $password)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(connect)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )

                Text("Оставьте пароль пустым, если сервер запущен без OPENCODE_PASSWORD.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var linkFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ссылка на OpenCode Web")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField("http://…/auth/connect/…", text: $link, axis: .vertical)
                .lineLimit(2...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit(connect)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
        }
    }

    @ViewBuilder
    private var hint: some View {
        VStack(alignment: .leading, spacing: 8) {
            if mode == .password {
                Label {
                    Text("Запустите сервер:\n`OPENCODE_PASSWORD=пароль opencode serve --hostname 0.0.0.0 --port 4096`")
                } icon: {
                    Image(systemName: "terminal")
                }

                Label("Откройте порт 4096 в Docker Agentic Platform или пробросьте его на своём компьютере", systemImage: "network")

                Label("Адрес — ссылка вида https://4096-….docker.com, пароль — значение OPENCODE_PASSWORD", systemImage: "key")

                Label("В локальной сети обычно подходит http://192.168.1.5:4096", systemImage: "wifi")
            } else {
                Label("Запустите `opencode pair` на машине, где работает OpenCode", systemImage: "desktopcomputer")
                Label("Ссылка одноразовая и действует 5 минут", systemImage: "clock")
                Label("Телефон и сервер должны быть в одной сети или доступны через туннель", systemImage: "wifi")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .animation(.easeInOut(duration: 0.15), value: mode)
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
