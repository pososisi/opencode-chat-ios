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
            Text("v\(version) (\(build))")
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
                if destination == .openCode {
                    LinkServerView(name: $name) { credentials in
                        register(.openCode, credentials: credentials)
                    }
                } else { server(destination) }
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
            try engines.add(kind: kind, name: name, credentials: credentials)
            if isAdding { dismiss() }
        } catch {
            registrationError = error.localizedDescription
        }
    }

    private func reset() {
        address = ""; token = ""; gateway.code = ""; legacy = false
    }

    private func prepare(_ destination: Destination) {
        reset()
        name = engines.entries.suggestedName(for: destination)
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
                    Text("Сервер и рабочие проекты").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
            }.padding(14).contentShape(Rectangle()).accessibilityElement(children: .combine)
        }.buttonStyle(.plain)
    }

    private func quickStart(_ destination: Destination) -> String {
        #"bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/"# + destination.rawValue + #"-setup.sh)""#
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
                WelcomeAction(title: gateway.busy ? "Подключаемся…" : "Подключиться") {
                    gateway.run { try await gateway.connect(address, legacy ? token : "", engine: destination.rawValue, rememberLegacy: false) }
                }.disabled(address.isEmpty || (legacy && token.isEmpty))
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
                Text("Установите Claude Code на сервере и войдите в аккаунт.")
                SetupCommand(display: "claude auth login", command: "claude auth login")
            } else if destination == .hermes {
                Text("Установите Hermes Agent на сервере и настройте провайдера модели.")
                Link("Установка Hermes Agent", destination: URL(string: "https://hermes-agent.nousresearch.com/")!)
                SetupCommand(display: "hermes setup", command: "hermes setup")
                Text(verbatim: "API_SERVER_ENABLED=true · API_SERVER_HOST=127.0.0.1 · API_SERVER_PORT=8642")
                    .font(.caption.monospaced())
                Text("Команда ниже предложит запустить локальный Hermes вместе с Opened Chat или подключиться к уже работающему API. Для инструментов потребуется ваше подтверждение.")
            }
            if destination == .ensemble {
                Text(verbatim: CatalogLanguage.text("Настройте Ensemble и агенты на выделенном сервере. API Ensemble должен слушать только 127.0.0.1:23000. Разрешения задаются в самом Ensemble; каждый запуск команды требует отдельного подтверждения.", "Configure Ensemble and its agents on a dedicated server. Its API must listen only on 127.0.0.1:23000. Permissions are configured in Ensemble; every team launch requires separate confirmation.", "Налаштуйте Ensemble та агентів на виділеному сервері. API має слухати лише 127.0.0.1:23000. Дозволи задаються в Ensemble; кожен запуск команди потребує окремого підтвердження."))
                Link("Ensemble Docs", destination: URL(string: "https://michelhelsdingen.github.io/ensemble/getting-started")!)
            }
            SetupCommand(display: quickStart(destination), command: quickStart(destination))
            Text("Введите адрес или выберите сохранённый. Сервер продолжит работу в фоне; повторный запуск покажет меню управления.")
            Label("Не делитесь ссылкой. Она даёт доступ к файлам и командам.", systemImage: "lock.fill")
                .font(.footnote).foregroundStyle(.secondary)
            if destination == .codex { Button("Сервер с App Attest") { reset(); legacy = true } }
        }.font(.subheadline).padding(.top, 12)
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
