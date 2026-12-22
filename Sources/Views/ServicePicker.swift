import SwiftUI

struct WelcomePage<Content: View>: View {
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
                .foregroundStyle(.white)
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
        .background(LinearGradient(colors: [AppTheme.accent.opacity(0.22), Color(uiColor: .systemBackground)],
                                   startPoint: .topLeading, endPoint: .center).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct WelcomeAction: View {
    @Environment(\.isEnabled) private var enabled
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(AppTheme.actionInk)
                .multilineTextAlignment(.center).padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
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
    private enum Destination: Hashable { case openCode, codex }
    @StateObject private var gateway = CodexGateway()
    @State private var address = ""
    @State private var token = ""
    @State private var legacy = false
    @State private var path: [Destination] = []

    var body: some View {
        Group {
            if gateway.ready {
                CodexTabs {
                    reset()
                    path.removeAll()
                    gateway.ready = false
                }
            } else {
                NavigationStack(path: $path) {
                    WelcomePage(title: "Opened Chat", detail: "Выберите, с чем работать", landing: true) {
                        VStack(spacing: 0) {
                            row(.openCode, "OpenCode", "Свой сервер и выбор моделей", "chevron.left.forwardslash.chevron.right")
                            Divider().padding(.leading, 74)
                            row(.codex, "Codex", "GPT, проекты и сборка IPA", "terminal")
                        }
                    }
                    .navigationDestination(for: Destination.self) { destination in
                        switch destination {
                        case .openCode: LinkServerView()
                        case .codex: server
                        }
                    }
                }
                .onChange(of: path) { if $0.isEmpty { reset() } }
            }
        }
        .environmentObject(gateway)
        .tint(AppTheme.accent)
        .alert("Codex", isPresented: Binding(get: { gateway.error != nil }, set: { _ in gateway.error = nil })) {
            Button("OK") { gateway.error = nil }
        } message: { Text(gateway.error ?? "") }
    }

    private func reset() {
        address = ""
        token = ""
        gateway.code = ""
        legacy = false
    }

    private func row(_ destination: Destination, _ name: String, _ detail: String, _ icon: String) -> some View {
        Button { path.append(destination) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(AppTheme.accent)
                    .frame(width: 46, height: 46)
                    .background(AppTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.title3.bold())
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
            }.padding(14).contentShape(Rectangle()).accessibilityElement(children: .combine)
        }.buttonStyle(.plain)
    }

    private static let quickStart = #"OPENED_IOS=0 bash -c "$(curl -fsS https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/setup.sh)""#

    private var installer: String {
        guard let script = Bundle.main.url(forResource: "install", withExtension: "sh"),
              let server = Bundle.main.url(forResource: "server", withExtension: "mjs"),
              let bash = try? String(contentsOf: script, encoding: .utf8),
              let js = try? String(contentsOf: server, encoding: .utf8),
              let start = bash.range(of: "source_file="), let end = bash.range(of: "cd \"$dir\"") else { return "" }
        let body = String(bash[..<start.lowerBound]) + "cat > \"$dir/server.mjs\" <<'OPENED_JS'\n"
            + js + "\nOPENED_JS\n" + String(bash[end.lowerBound...])
        return "OPENED_IOS=0 bash <<'OPENED_INSTALL'\n" + body + "\nOPENED_INSTALL\n"
    }

    private var server: some View {
        WelcomePage(title: gateway.code.isEmpty ? "Codex" : "Вход в ChatGPT",
                    detail: gateway.code.isEmpty ? "Вставьте ссылку из терминала" : "Введите код в ChatGPT и вернитесь сюда.",
                    symbol: gateway.code.isEmpty ? "terminal.fill" : "key.fill") {
            if gateway.code.isEmpty {
                Text(legacy ? "Адрес сервера" : "Личная ссылка").font(.headline)
                SecureField(legacy ? "https://server.example.com" : "https://…#oc1.…", text: $address)
                    .accessibilityLabel(legacy ? "Адрес сервера" : "Личная ссылка")
                    .keyboardType(.URL).connectionField()
                if legacy {
                    SecureField("Ключ сервера", text: $token).connectionField()
                }
                if let host = URL(string: address)?.host {
                    Label(host, systemImage: "server.rack").font(.caption).foregroundStyle(.secondary)
                }
                WelcomeAction(title: gateway.busy ? "Подключаемся…" : "Подключиться") {
                    gateway.run { try await gateway.connect(address, legacy ? token : "") }
                }.disabled(address.isEmpty || (legacy && token.isEmpty))
                if !legacy {
                    DisclosureGroup("Как получить ссылку?") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("1. Разрешите порт 8787 для iPhone. Выполните на Linux без root.")
                            SetupCommand(display: Self.quickStart, command: Self.quickStart)
                            Text("2. Введите IP или HTTPS-адрес. Скопируйте ссылку и оставьте терминал открытым.")
                            Label("Не делитесь ссылкой. Она даёт доступ к файлам и командам.", systemImage: "lock.fill")
                                .font(.footnote).foregroundStyle(.secondary)
                            if !installer.isEmpty {
                                DisclosureGroup("Встроенный установщик") {
                                    SetupCommand(display: "Полный скрипт для Linux", command: installer)
                                    ScrollView { Text(installer).font(.caption.monospaced()).textSelection(.enabled) }.frame(height: 180)
                                }
                            }
                            Button("Сервер с App Attest") { reset(); legacy = true }
                        }.font(.subheadline).padding(.top, 12)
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
}
