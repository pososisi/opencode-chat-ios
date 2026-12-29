import SwiftUI

struct WelcomePage<Content: View>: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ScaledMetric(relativeTo: .title) private var iconSize: CGFloat = 30
    let title: String
    let detail: String
    var symbol = "terminal.fill"
    var landing = false
    @ViewBuilder let content: () -> Content

    private var header: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: Swift.min(iconSize, 40), weight: .semibold))
                .foregroundStyle(AppTheme.actionInk)
                .frame(width: 76, height: 76)
                .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: AppTheme.accent.opacity(0.35), radius: 18, y: 8)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(.largeTitle, design: .rounded).bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.body).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 26, style: .continuous)
    }

    @ViewBuilder private var cardFill: some View {
        if solid {
            shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
        } else {
            shape.fill(Material.regular)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(landing ? 8 : 18)
            .background(cardFill)
            .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 1).allowsHitTesting(false))
    }

    @ViewBuilder private var versionLabel: some View {
        if landing, let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            Text("v\(version) (\(build)) · Beta")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    var body: some View {
        let _ = paletteRevision
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 26) {
                    header
                    card
                    versionLabel
                }
                .frame(maxWidth: 500)
                .padding(.horizontal, 22).padding(.vertical, 36)
                .frame(maxWidth: .infinity, minHeight: landing ? geometry.size.height : 0)
            }.scrollDismissesKeyboard(.interactively)
        }
        .background(AppBackdrop())
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct WelcomeAction: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.isEnabled) private var enabled
    let title: String
    let action: () -> Void
    var body: some View {
        let _ = paletteRevision
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(AppTheme.actionInk)
                .multilineTextAlignment(.center).padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.45)
    }
}

extension View {
    func connectionField() -> some View {
        self.textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(15).background(AppTheme.controlFill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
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
            }.frame(minHeight: 44).disabled(command.isEmpty)
        }.frame(maxWidth: .infinity, alignment: .leading).padding()
            .background(AppTheme.controlFill, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct ServicePicker: View {
    @Environment(\.paletteRevision) private var paletteRevision
    private typealias Destination = EngineKind
    @ObservedObject private var engines = EngineRegistry.shared
    @StateObject private var setupStore = AppStore(initialConnection: nil, persistLegacy: false)
    var isAdding = false
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @StateObject private var gateway = CodexGateway()
    @State private var address = ""
    @State private var token = ""
    @State private var claudeAPIKey = ""
    @State private var useClaudeAPI = false
    @State private var legacy = false
    @State private var path: [Destination] = []
    @State private var registrationError: String?

    var body: some View {
        let _ = paletteRevision
        NavigationStack(path: $path) {
            WelcomePage(title: "Opened Chat", detail: L10n.text("Чаты, проекты, модели, файлы, терминал и сборка приложений"), landing: true) {
                VStack(spacing: 0) {
                    row(.openCode)
                    Divider().padding(.leading, 74)
                    row(.openCodeFree)
                    Divider().padding(.leading, 74)
                    row(.codex)
                    Divider().padding(.leading, 74)
                    row(.claude)
                    Divider().padding(.leading, 74)
                    row(.hermes)
                    Divider().padding(.leading, 74)
                    row(.ensemble)
                    Divider().padding(.leading, 74)
                    Button {
                        do { _ = try engines.restoreKeychainBackup(); if isAdding { dismiss() } }
                        catch { registrationError = error.localizedDescription }
                    } label: {
                        Label(CatalogLanguage.text("Восстановить из Keychain", "Restore from Keychain", "Відновити з Keychain"), systemImage: "key.icloud")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    }
                }
            }
            .toolbar {
                if isAdding {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "chevron.backward") }
                            .accessibilityLabel("Назад")
                    }
                }
            }
            .navigationDestination(for: Destination.self) { destination in
                if destination.usesOpenCode {
                    LinkServerView(name: $name, kind: destination) { credentials in
                        register(destination, credentials: credentials)
                    }
                } else { server(destination) }
            }
        }
        .sheet(isPresented: $gateway.claudeAccountLoginPresented) {
            ClaudeAccountLoginView(api: gateway, route: .standalone) {
                guard try await gateway.check() else { throw GatewayError("Claude account sign-in is not confirmed") }
            }
        }
        .onChange(of: path) { if $0.isEmpty && !gateway.busy { reset() } }
        .onChange(of: gateway.ready) { ready in
            if ready, let destination = path.last {
                register(destination, credentials: EngineCredentials(address: address, secret: legacy ? token : ""))
            }
        }
        .environmentObject(setupStore)
        .environmentObject(gateway)
        .tint(AppTheme.accent)
        .onDisappear { setupStore.setNetworkActive(false); gateway.setNetworkActive(false) }
        .alert(gateway.engineName, isPresented: Binding(get: { gateway.error != nil || registrationError != nil }, set: { if !$0 { gateway.error = nil; registrationError = nil } })) {
            Button("OK") { gateway.error = nil; registrationError = nil }
        } message: { Text(verbatim: L10n.diagnostic(registrationError ?? gateway.error ?? "")) }
    }

    private func register(_ kind: EngineKind, credentials: EngineCredentials) {
        do {
            let profile = try engines.add(kind: kind, name: name, credentials: credentials)
            if kind == .claude, useClaudeAPI, !claudeAPIKey.isEmpty {
                _ = ProviderKeyVault.save(scope: profile.storageScope, record: .init(id: "claude-api", name: "Anthropic", baseURL: "https://api.anthropic.com", models: ["default"], key: claudeAPIKey.trimmingCharacters(in: .whitespacesAndNewlines), runtime: "anthropic_messages"))
            }
            claudeAPIKey = ""
            if isAdding { dismiss() }
        } catch {
            registrationError = error.localizedDescription
        }
    }

    private func reset() {
        address = ""; token = ""; gateway.code = ""; legacy = false
        claudeAPIKey = ""; useClaudeAPI = false; gateway.claudeAccountLoginPresented = false
    }

    private func prepare(_ destination: Destination) {
        reset()
        name = engines.entries.suggestedName(for: destination)
    }

    private func engineDescription(_ destination: Destination) -> String {
        switch destination {
        case .openCode:
            return CatalogLanguage.text("Популярный движок для ИИ-моделей", "Popular engine for AI models", "Популярний рушій для ШІ-моделей")
        case .openCodeFree:
            return CatalogLanguage.text("Автоподбор бесплатных моделей через OmniRouter", "Automatic free model selection via OmniRouter", "Автодобір безкоштовних моделей через OmniRouter")
        case .codex:
            return CatalogLanguage.text("Агенты OpenAI с уникальными функциями", "OpenAI agents with unique features", "Агенти OpenAI з унікальними функціями")
        case .claude:
            return CatalogLanguage.text("Агенты Anthropic с уникальными функциями", "Anthropic agents with unique features", "Агенти Anthropic з унікальними функціями")
        case .hermes:
            return CatalogLanguage.text("Универсальный движок", "All-purpose engine", "Універсальний рушій")
        case .ensemble:
            return CatalogLanguage.text("Коллективный интеллект для сложных проектов", "Collective intelligence for complex projects", "Колективний інтелект для складних проєктів")
        }
    }

    private func row(_ destination: Destination) -> some View {
        Button {
            prepare(destination)
            path.append(destination)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: destination.symbol).font(.title3.weight(.semibold)).foregroundStyle(AppTheme.accent)
                    .frame(width: 46, height: 46)
                    .background(AppTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: destination.title).font(.title3.bold())
                    Text(verbatim: engineDescription(destination))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
            }.padding(14).contentShape(Rectangle()).accessibilityElement(children: .combine)
        }.buttonStyle(.plain)
    }

    private func server(_ destination: Destination) -> some View {
        WelcomePage(title: gateway.code.isEmpty ? destination.title : L10n.text("Вход в ChatGPT"),
                    detail: gateway.code.isEmpty ? L10n.text("Вставьте ссылку из терминала") : L10n.text("Введите код в ChatGPT и вернитесь сюда."),
                    symbol: gateway.code.isEmpty ? destination.symbol : "key.fill") {
            if gateway.code.isEmpty {
                EngineNameField(name: $name)
                Text(LocalizedStringKey(legacy ? "Адрес сервера" : "Личная ссылка")).font(.headline)
                SecureField(legacy ? "https://server.example.com" : "https://…#oc1.…", text: $address)
                    .accessibilityLabel(legacy ? "Адрес сервера" : "Личная ссылка")
                    .keyboardType(.URL).connectionField()
                if legacy { SecureField("Ключ сервера", text: $token).connectionField() }
                if let host = URL(string: address)?.host {
                    Label(host, systemImage: "server.rack").font(.caption).foregroundStyle(.secondary)
                }
                if destination == .claude && useClaudeAPI {
                    ClaudeAPIKeyField(key: $claudeAPIKey)
                }
                WelcomeAction(title: gateway.busy ? L10n.text("Подключаемся…") : (destination == .claude && useClaudeAPI ? ClaudeAPIKeyField.loginTitle : L10n.text("Подключиться"))) {
                    gateway.run {
                        try await gateway.connect(address, legacy ? token : "", engine: destination.rawValue, rememberLegacy: false,
                                                  claudeAPIKey: destination == .claude && useClaudeAPI ? claudeAPIKey : nil,
                                                  preferClaudeAccount: destination == .claude && !useClaudeAPI)
                        if destination == .claude && !useClaudeAPI && !gateway.ready && gateway.claudeAccountLoginSupported {
                            gateway.presentClaudeAccountLogin()
                        }
                    }
                }.disabled(address.isEmpty || (legacy && token.isEmpty) || (destination == .claude && useClaudeAPI && claudeAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                if destination == .claude {
                    Button {
                        useClaudeAPI.toggle(); claudeAPIKey = ""
                    } label: {
                        Label(useClaudeAPI ? CatalogLanguage.text("Войти через аккаунт", "Sign in with account", "Увійти через акаунт") : ClaudeAPIKeyField.loginTitle,
                              systemImage: useClaudeAPI ? "person.crop.circle" : "key.fill")
                    }
                }
                if !legacy {
                    DisclosureGroup("Как получить ссылку?") {
                        setupInstructions(destination)
                    }
                } else {
                    Button("Вернуться к личной ссылке") { reset() }
                }
            } else {
                Text(gateway.code).font(.largeTitle.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity)
                Link("Ввести код в ChatGPT", destination: URL(string: "https://auth.openai.com/codex/device")!)
                    .frame(maxWidth: .infinity)
                WelcomeAction(title: "Проверить вход") {
                    gateway.run {
                        guard try await gateway.check() else { throw GatewayError("Вход ещё не завершён") }
                    }
                }
                Button("Начать заново") { reset() }
            }
            if gateway.busy { ProgressView().frame(maxWidth: .infinity) }
        }
        .disabled(gateway.busy)
        .navigationBarBackButtonHidden(gateway.busy)
    }

    private func setupInstructions(_ destination: Destination) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: L10n.text("Разрешите порт для iPhone:") + " " + String(destination.port))
            if destination == .claude {
                Text(verbatim: CatalogLanguage.text("Установите Claude Code на сервере. Войдите по API в приложении или через аккаунт в терминале.", "Install Claude Code on the server. Sign in with an API key here or an account in the terminal.", "Встановіть Claude Code на сервері. Увійдіть за API в застосунку або через акаунт у терміналі."))
                SetupCommand(display: "claude auth login", command: "claude auth login")
            } else if destination == .hermes {
                Text(verbatim: CatalogLanguage.text("Установите Hermes Agent на сервере. После подключения добавьте API-провайдера в меню «Модели».", "Install Hermes Agent on the server. After connecting, add an API provider in Models.", "Встановіть Hermes Agent на сервері. Після підключення додайте API-провайдера в меню «Моделі»."))
                Link("Установка Hermes Agent", destination: URL(string: "https://hermes-agent.nousresearch.com/")!)
                SetupCommand(display: "hermes setup", command: "hermes setup")
                Text(verbatim: "API_SERVER_ENABLED=true · API_SERVER_HOST=127.0.0.1 · API_SERVER_PORT=8642")
                    .font(.caption.monospaced())
                Text("Команда ниже предложит запустить локальный Hermes вместе с Opened Chat или подключиться к уже работающему API. Для инструментов потребуется ваше подтверждение.")
            }
            if destination == .ensemble {
                Text(verbatim: CatalogLanguage.text("Команда автоматически установит и запустит Ensemble. Для работы команды войдите в нужные агенты на сервере. Каждый запуск команды требует подтверждения.", "The command installs and starts Ensemble automatically. Sign in to the required agent CLIs on the server. Each team run requires confirmation.", "Команда автоматично встановить і запустить Ensemble. Для роботи команди увійдіть у потрібні агенти на сервері. Кожен запуск команди потребує підтвердження."))
                Link("Ensemble Docs", destination: URL(string: "https://michelhelsdingen.github.io/ensemble/getting-started")!)
            }
            ServerLifecycleCommands(kind: destination)
            Text("Введите адрес или выберите сохранённый. Сервер продолжит работу в фоне.")
            Label("Не делитесь ссылкой. Она даёт доступ к файлам и командам.", systemImage: "lock.fill")
                .font(.footnote).foregroundStyle(.secondary)
            if destination == .codex { Button("Сервер с App Attest") { reset(); legacy = true } }
        }.font(.subheadline).padding(.top, 12)
    }
}

struct ClaudeAPIKeyField: View {
    @Binding var key: String
    static var loginTitle: String { CatalogLanguage.text("Войти по API", "Sign in with API key", "Увійти за API") }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField("sk-ant-api…", text: $key)
                .accessibilityLabel("Anthropic API Key")
                .connectionField()
            Text(verbatim: CatalogLanguage.text("Ключ Anthropic Console. Запросы оплачиваются по API-тарифу.", "Anthropic Console key. Model requests are billed at API rates.", "Ключ Anthropic Console. Запити оплачуються за API-тарифом."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// Copyable, explicit actions; these commands do not contact the server from
/// the iPhone or wake an inactive profile.
struct ServerLifecycleCommands: View {
    let kind: EngineKind
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: CatalogLanguage.text("Запуск", "Start", "Запуск")).font(.headline)
            SetupCommand(display: kind.lifecycleCommand(.start), command: kind.lifecycleCommand(.start))
            Text(verbatim: CatalogLanguage.text("Остановка", "Stop", "Зупинка")).font(.headline)
            SetupCommand(display: kind.lifecycleCommand(.stop), command: kind.lifecycleCommand(.stop))
        }
    }
}

struct EngineNameField: View {
    @Binding var name: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: CatalogLanguage.text("Название движка (необязательно)", "Engine name (optional)", "Назва рушія (необов’язково)"))
                .font(.headline)
            TextField(CatalogLanguage.text("Название", "Name", "Назва"), text: $name)
                .connectionField()
        }
    }
}
