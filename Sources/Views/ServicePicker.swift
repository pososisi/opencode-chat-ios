import SwiftUI

struct ServicePicker: View {
    @StateObject private var gateway = CodexGateway()
    @State private var address = ""
    @State private var token = ""
    @State private var path: [String] = []
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if gateway.ready {
                CodexTabs {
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

    private func choices(_ codex: Bool) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "terminal.fill").font(.largeTitle)
                .padding().foregroundStyle(.white).background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 22))
            Text(codex ? "Где открыть Codex?" : "Opened Chat").font(.title.bold())
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
               let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                Text("v\(version) (\(build))").font(.caption).foregroundStyle(.secondary)
            }
            if codex {
                Link(destination: URL(string: "https://chatgpt.com/codex")!) {
                    Label("Облако OpenAI", systemImage: "cloud").frame(maxWidth: .infinity)
                }
                NavigationLink(value: "server") {
                    Label("Свой сервер", systemImage: "server.rack").frame(maxWidth: .infinity)
                }
                Text("Облачные задачи и вход через ChatGPT откроются в браузере.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(["OpenCode", "Codex"], id: \.self) { name in
                    NavigationLink(value: name) { Text(name).frame(maxWidth: .infinity) }
                }
            }
        }
        .buttonStyle(.borderedProminent).controlSize(.large).padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [AppTheme.accent.opacity(0.22), .clear], startPoint: .topLeading, endPoint: .center))
    }

    private var server: some View {
        Form {
            if gateway.code.isEmpty {
                Section("Шлюз Opened Chat") {
                    TextField("https://codex.example.com", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Ключ шлюза", text: $token)
                    Button("Продолжить") {
                        gateway.run {
                            try await gateway.connect(address, token)
                            if !gateway.code.isEmpty { openURL(URL(string: "https://auth.openai.com/codex/device")!) }
                        }
                    }
                }
                Text("Подключайтесь только к своему серверу. На нём сохранится вход в ChatGPT, а приложение получит доступ к файлам и командам.")
            } else {
                Section("Вход через ChatGPT") {
                    Text(gateway.code).font(.title.monospaced()).textSelection(.enabled)
                    Link("Ввести код в ChatGPT", destination: URL(string: "https://auth.openai.com/codex/device")!)
                    Button("Проверить вход") {
                        gateway.run {
                            guard try await gateway.check() else { throw GatewayError("Вход ещё не завершён") }
                        }
                    }
                    Button("Начать заново") { gateway.code = "" }
                }
            }
            if gateway.busy { ProgressView() }
        }
        .disabled(gateway.busy)
        .navigationTitle("Свой сервер")
        .navigationBarBackButtonHidden(gateway.busy)
    }
}
