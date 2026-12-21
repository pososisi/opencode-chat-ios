import SwiftUI
import SafariServices

struct WelcomePage<Content: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 9) {
                    Image(systemName: "terminal.fill").foregroundStyle(AppTheme.accent)
                    Text("OPENED CHAT").tracking(2).font(.caption.bold())
                    Spacer()
                    if let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text("v" + v).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }.padding(.bottom, 24)
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.system(.largeTitle, design: .rounded).bold())
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 24).padding(.vertical, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                Color(uiColor: .systemGroupedBackground)
                RadialGradient(colors: [AppTheme.accent.opacity(0.13), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 340)
            }.ignoresSafeArea()
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct WelcomeAction: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Image(systemName: "arrow.right")
            }.padding(17).background(Color(uiColor: .label), in: RoundedRectangle(cornerRadius: 18))
                .foregroundStyle(Color(uiColor: .systemBackground))
        }.buttonStyle(.plain)
    }
}

struct SetupCommand: View {
    let display: String
    let command: String
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(display).font(.footnote.monospaced()).textSelection(.enabled)
            Button {
                UIPasteboard.general.string = command
                copied = true
            } label: {
                Label(copied ? "Скопировано" : "Скопировать команду", systemImage: copied ? "checkmark" : "doc.on.doc")
            }.disabled(command.isEmpty)
        }.frame(maxWidth: .infinity, alignment: .leading).padding()
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct CloudBrowser: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: URL(string: "https://chatgpt.com/auth/login?next=%2Fcodex%2Fcloud")!)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct ServicePicker: View {
    @StateObject private var gateway = CodexGateway()
    @State private var address = ""
    @State private var token = ""
    @State private var legacy = false
    @State private var cloud = false
    @State private var showScript = false
    @State private var path: [String] = []

    var body: some View {
        Group {
            if cloud {
                CodexDesk(cloud: true) { cloud = false }
            } else if gateway.ready {
                CodexTabs {
                    address = ""
                    token = ""
                    path.removeAll()
                    gateway.ready = false
                }
            } else {
                NavigationStack(path: $path) {
                    choices(false)
                        .navigationDestination(for: String.self) { page in
                            switch page {
                            case "OpenCode": LinkServerView()
                            case "Codex": choices(true)
                            default: server
                            }
                        }
                }
            }
        }
        .environmentObject(gateway)
        .tint(AppTheme.accent)
        .alert("Codex", isPresented: Binding(get: { gateway.error != nil }, set: { _ in gateway.error = nil })) {
            Button("OK") { gateway.error = nil }
        } message: { Text(gateway.error ?? "") }
    }

    private func card(_ name: String, _ text: String, _ icon: String, _ tint: Color,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2.weight(.medium)).foregroundStyle(tint)
                    .frame(width: 52, height: 52).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 5) {
                    Text(name).font(.title3.bold())
                    Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
            }
            .padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.primary.opacity(0.07)))
        }.buttonStyle(.plain)
    }

    private func choices(_ codex: Bool) -> some View {
        WelcomePage(title: codex ? "Codex" : "С чего начнём?",
                    detail: codex ? "Выберите, где будут храниться ваши задачи." : "Выберите помощника для работы с кодом.") {
            VStack(spacing: 14) {
                if codex {
                    card("Облако OpenAI", "Черновики на iPhone и задачи в ChatGPT", "cloud.fill", .blue) { cloud = true }
                    card("Свой сервер", "Чаты, файлы и терминал в приложении", "server.rack", AppTheme.accent) { path.append("server") }
                } else {
                    card("OpenCode", "Ваш сервер, модели и интеграции", "chevron.left.forwardslash.chevron.right", AppTheme.accent) { path.append("OpenCode") }
                    card("Codex", "Облако OpenAI или свой сервер", "hexagon.fill", .teal) { path.append("Codex") }
                }
            }
        }
    }

    private static let quickStart = #"bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/setup.sh)""#

    private var installer: String {
        guard let script = Bundle.main.url(forResource: "install", withExtension: "sh"),
              let server = Bundle.main.url(forResource: "server", withExtension: "mjs"),
              let bash = try? String(contentsOf: script, encoding: .utf8),
              let js = try? String(contentsOf: server, encoding: .utf8),
              let start = bash.range(of: "source_file="), let end = bash.range(of: "cd \"$dir\"") else { return "" }
        let body = String(bash[..<start.lowerBound]) + "cat > \"$dir/server.mjs\" <<'OPENED_JS'\n"
            + js + "\nOPENED_JS\n" + String(bash[end.lowerBound...])
        return "bash <<'OPENED_INSTALL'\n" + body + "\nOPENED_INSTALL\n"
    }

    private var server: some View {
        WelcomePage(title: gateway.code.isEmpty ? "Свой сервер" : "Вход в ChatGPT",
                    detail: gateway.code.isEmpty ? "Подключите iPhone по ссылке из терминала." : "Введите этот код на сайте OpenAI и вернитесь сюда.") {
            if gateway.code.isEmpty {
                if !legacy {
                    DisclosureGroup("Как получить ссылку?") {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("1. Разрешите TCP 8787 только для своего устройства. Используйте отдельную учётную запись Linux без root.")
                            Text("2. Выполните команду в терминале. Нужны Bash, curl, OpenSSL, flock, tar, gzip и sha256sum. На x64 и ARM64 с glibc установщик добавит Node.js при необходимости и установит Codex.")
                            SetupCommand(display: Self.quickStart, command: Self.quickStart)
                            Text("Если GitHub недоступен, скопируйте встроенный установщик.")
                            SetupCommand(display: installer.isEmpty ? "Установщик не найден" : "bash  ·  Установка Codex", command: installer)
                            if !installer.isEmpty {
                                Button("Просмотреть скрипт") { showScript = true }
                                    .sheet(isPresented: $showScript) {
                                        ScrollView { Text(installer).font(.caption.monospaced()).textSelection(.enabled).padding() }
                                    }
                            }
                            Text("Если проект уже загружен, из его корня достаточно одной команды.")
                            SetupCommand(display: "bash Gateway/install.sh", command: "bash Gateway/install.sh")
                            Text("3. Введите IP или домен. Разрешите TCP 8787 для своего устройства. Если уже есть HTTPS‑прокси, укажите его полный адрес и направьте на порт 8787.")
                            Text("4. Оставьте терминал открытым. Скопируйте ссылку целиком, включая #. Она даёт доступ к файлам и командам. Не отправляйте её другим.")
                        }.font(.subheadline).padding(.top, 12)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(legacy ? "Адрес сервера" : "Личная ссылка").font(.headline)
                    SecureField(legacy ? "https://server.example.com" : "https://…#oc1.…", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    if legacy {
                        SecureField("Ключ сервера", text: $token).textFieldStyle(.roundedBorder)
                    }
                    if let host = URL(string: address)?.host { Text(host).font(.caption).foregroundStyle(.secondary) }
                }
                WelcomeAction(title: gateway.busy ? "Подключаемся…" : "Продолжить") {
                    gateway.run { try await gateway.connect(address, legacy ? token : "") }
                }.disabled(address.isEmpty || gateway.busy)
                Button(legacy ? "Использовать личную ссылку" : "У меня сервер с App Attest") {
                    address = ""; token = ""; legacy.toggle()
                }.font(.footnote)
            } else {
                Text(gateway.code).font(.largeTitle.monospaced()).textSelection(.enabled)
                Link("Ввести код в ChatGPT", destination: URL(string: "https://auth.openai.com/codex/device")!)
                WelcomeAction(title: "Проверить вход") {
                    gateway.run {
                        guard try await gateway.check() else { throw GatewayError("Вход ещё не завершён") }
                    }
                }
                Button("Начать заново") { gateway.code = "" }
            }
            if gateway.busy { ProgressView() }
        }
        .disabled(gateway.busy)
        .navigationBarBackButtonHidden(gateway.busy)
    }
}
