import SwiftUI

private func loginText(_ ru: String, _ en: String, _ uk: String) -> String {
    CatalogLanguage.text(ru, en, uk)
}

@MainActor
struct TelegramPhoneLoginView: View {
    let api: CodexGateway?
    let directory: String
    let engine: String
    let expectedScope: String
    let onConnected: () -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var attempt = TelegramPhoneLogin.attemptID()
    @State private var stage = "preparing"
    @State private var step = 0
    @State private var publicKey: Data?
    @State private var needsConfig = true
    @State private var phone = ""
    @State private var apiID = ""
    @State private var apiHash = ""
    @State private var verification = ""
    @State private var password = ""
    @State private var busy = false
    @State private var started = false
    @State private var reason = ""
    @State private var localError = ""
    @State private var completed = false
    @State private var closing = false

    private var sameServer: Bool {
        let actualEngine = api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode")
        let active = api.map { $0.ready && $0.isNetworkActive && $0.terminalToolsSupported } ?? (store.connection != nil && store.isNetworkActive)
        let address = api?.serverAddress ?? store.connection?.baseURL ?? ""
        return actualEngine == engine && (api?.menuReceiptScope ?? store.menuReceiptScope) == expectedScope
            && active && TelegramPhoneLogin.isHTTPS(address)
    }

    private var terminal: Bool {
        ["connected", "failed", "busy", "expired", "unsupported", "canceled"].contains(stage)
    }

    private var stageTitle: String {
        switch stage {
        case "form": return loginText("Вход по номеру", "Sign in by phone", "Вхід за номером")
        case "code": return loginText("Код из Telegram", "Code from Telegram", "Код із Telegram")
        case "password": return loginText("Пароль 2FA", "Two-step password", "Пароль 2FA")
        case "connected": return loginText("Аккаунт подключён", "Account connected", "Акаунт підключено")
        case "busy": return loginText("Вход уже выполняется. Повторите позже.", "Sign-in is already running. Try again later.", "Вхід уже виконується. Повторіть пізніше.")
        case "unsupported": return loginText("На сервере нужен OpenSSL и Python 3.", "The server needs OpenSSL and Python 3.", "На сервері потрібні OpenSSL та Python 3.")
        case "expired": return loginText("Время входа истекло", "Sign-in expired", "Час входу вичерпано")
        case "canceled": return loginText("Вход отменён", "Sign-in canceled", "Вхід скасовано")
        case "failed":
            switch reason {
            case "code": return loginText("Неверный или просроченный код", "Invalid or expired code", "Неправильний або прострочений код")
            case "password": return loginText("Не удалось проверить пароль", "Could not verify password", "Не вдалося перевірити пароль")
            case "existing": return loginText("Не удалось подтвердить номер. Если уже выполнен вход, сначала выйдите.", "Could not confirm the number. If already signed in, sign out first.", "Не вдалося підтвердити номер. Якщо вже виконано вхід, спочатку вийдіть.")
            case "flood": return loginText("Telegram ограничил попытки. Попробуйте позже.", "Telegram limited attempts. Try again later.", "Telegram обмежив спроби. Повторіть пізніше.")
            default: return loginText("Не удалось войти. Проверьте данные и попробуйте снова.", "Could not sign in. Check the details and try again.", "Не вдалося увійти. Перевірте дані та спробуйте знову.")
            }
        default: return loginText("Подключение к Telegram…", "Connecting to Telegram…", "Підключення до Telegram…")
        }
    }

    private var canSubmit: Bool {
        guard !busy, sameServer, publicKey != nil else { return false }
        switch stage {
        case "form":
            return phone.range(of: "^\\+[1-9][0-9]{6,14}$", options: .regularExpression) != nil &&
                (!needsConfig || (apiID.range(of: "^[1-9][0-9]{0,9}$", options: .regularExpression) != nil &&
                                  apiHash.range(of: "^[a-fA-F0-9]{32}$", options: .regularExpression) != nil))
        case "code": return verification.range(of: "^[0-9]{4,10}$", options: .regularExpression) != nil
        case "password": return !password.isEmpty && password.utf8.count <= 200 && !password.contains("\n") && !password.contains("\r")
        default: return false
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        if busy || stage == "working" || stage == "preparing" { ProgressView().controlSize(.small) }
                        else { Image(systemName: stage == "connected" ? "checkmark.circle.fill" : "lock.shield").foregroundStyle(AppTheme.accent) }
                        Text(verbatim: stageTitle).font(.headline)
                    }
                    if stage == "form" {
                        if needsConfig {
                            IntegrationDocumentationLink(title: loginText("Получить api_id и api_hash", "Get api_id and api_hash", "Отримати api_id та api_hash"),
                                destination: URL(string: "https://my.telegram.org/apps")!)
                            TextField("api_id", text: $apiID).keyboardType(.numberPad)
                            SecureField("api_hash", text: $apiHash).textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        TextField("+380…", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else if stage == "code" {
                        SecureField(loginText("Код подтверждения", "Verification code", "Код підтвердження"), text: $verification)
                            .keyboardType(.numberPad).textContentType(.oneTimeCode)
                    } else if stage == "password" {
                        SecureField(loginText("Облачный пароль Telegram", "Telegram cloud password", "Хмарний пароль Telegram"), text: $password)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    if ["form", "code", "password"].contains(stage) {
                        Button(stage == "form" ? loginText("Получить код", "Send code", "Отримати код") :
                            loginText("Продолжить", "Continue", "Продовжити")) {
                            Task { await submit() }
                        }.disabled(!canSubmit)
                    }
                    if !localError.isEmpty { Text(verbatim: localError).foregroundStyle(.secondary).font(.footnote) }
                }
                if !terminal {
                    Section {
                        Text(loginText("Данные вводятся здесь и передаются зашифрованными на выбранный сервер. Агенту и в историю не отправляются.", "Enter data here; it is encrypted for the selected server. Nothing is sent to the agent or chat history.", "Дані вводяться тут і передаються зашифрованими на вибраний сервер. Агенту та в історію не надсилаються."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .integrationSurface()
            .navigationTitle("Telegram").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(terminal ? loginText("Закрыть", "Close", "Закрити") : loginText("Отмена", "Cancel", "Скасувати")) {
                        Task { await close() }
                    }.disabled(closing)
                }
            }
        }
        .interactiveDismissDisabled(!terminal)
        .task { await begin() }
        .onDisappear { clearInputs() }
    }

    private func clearInputs() {
        phone = ""; apiID = ""; apiHash = ""; verification = ""; password = ""
    }

    private func begin() async {
        guard !started, sameServer else { stage = "failed"; reason = "setup"; return }
        started = true
        busy = true
        defer { busy = false }
        do {
            let response = try await request("launch")
            guard stage != "canceled" else { return }
            if response.state == "form", let encoded = response.publicKey,
               let key = Data(base64Encoded: encoded), key.count < 1024 {
                publicKey = key; needsConfig = response.needsConfig ?? true
                apply(response)
            } else if response.state == "form" { stage = "failed" }
            else { apply(response) }
        } catch {
            if stage != "canceled" { stage = "failed"; reason = "setup"; if sameServer { _ = try? await request("cancel") } }
        }
    }

    private func submit() async {
        guard canSubmit, let publicKey else { return }
        let fields: [String: String]
        switch stage {
        case "form":
            fields = ["phone": phone, "api_id": apiID, "api_hash": apiHash]
        case "code": fields = ["value": verification]
        case "password": fields = ["value": password]
        default: return
        }
        guard let ciphertext = TelegramPhoneLogin.seal(fields, attempt: attempt, step: step, key: publicKey) else {
            localError = loginText("Не удалось защитить ввод. Проверьте длину данных.", "Could not encrypt input. Check the length.", "Не вдалося захистити введення. Перевірте довжину.")
            return
        }
        clearInputs(); localError = ""
        busy = true
        let submittedStep = step
        stage = "working"
        defer { busy = false }
        do {
            let accepted = try await request("submit", step: submittedStep, ciphertext: ciphertext)
            guard stage != "canceled" else { return }
            if accepted.state != "working" { apply(accepted); return }
            // The worker owns a strict five-minute lifetime. Poll only while waiting
            // for a response; don't ping during entry of the next code/password.
            for _ in 0..<150 {
                guard sameServer, !Task.isCancelled, stage != "canceled" else { return }
                try await Task.sleep(nanoseconds: 2_000_000_000)
                let response = try await request("status")
                guard stage != "canceled" else { return }
                if response.state == "working" || response.step == submittedStep && ["form", "code", "password"].contains(response.state) { continue }
                apply(response); return
            }
            stage = "expired"
        } catch {
            if stage != "canceled" { stage = "failed"; reason = "setup"; if sameServer { _ = try? await request("cancel") } }
        }
    }

    private func apply(_ reply: TelegramPhoneLogin.Reply) {
        stage = reply.state; step = reply.step; reason = reply.reason ?? ""
        if terminal {
            clearInputs(); publicKey = nil
            if stage == "connected", !completed { completed = true; onConnected() }
        }
    }

    private func close() async {
        guard !closing else { return }
        closing = true
        if !terminal {
            stage = "canceled"
            clearInputs(); publicKey = nil
            if started {
                // A launch/status job may still be finishing. Do not terminate
                // another terminal job, and never contact a switched engine.
                for _ in 0..<5 {
                    guard sameServer else { break }
                    if (try? await request("cancel")) != nil { break }
                    try? await Task.sleep(nanoseconds: 700_000_000)
                }
            }
        }
        dismiss()
    }

    private func request(_ action: String, step: Int? = nil, ciphertext: String? = nil) async throws -> TelegramPhoneLogin.Reply {
        guard sameServer, let command = TelegramPhoneLogin.command(engine: engine, attempt: attempt,
            action: action, step: step, ciphertext: ciphertext) else { throw CancellationError() }
        let output: String
        if let api {
            let result = try await api.call("terminal/start", ["command": command, "cwd": directory, "direct": true, "fullAccess": false])
            guard let id = result["id"] as? String else { throw GatewayError("Telegram login unavailable") }
            var finished: String?
            for _ in 0..<60 {
                guard sameServer, !Task.isCancelled else { throw CancellationError() }
                let response = try await api.call("terminal/status", ["id": id])
                if response["state"] as? String != "running" {
                    guard response["exitCode"] as? Int == 0 else { throw GatewayError("Telegram login unavailable") }
                    finished = response["output"] as? String
                    break
                }
                try await Task.sleep(nanoseconds: 500_000_000)
            }
            guard let finished else { throw GatewayError("Telegram login unavailable") }
            output = finished
        } else {
            output = try await store.runTelegramLoginCommand(command, directory: directory, expectedScope: expectedScope)
        }
        guard sameServer, let result = TelegramPhoneLogin.parse(output) else { throw GatewayError("Telegram login unavailable") }
        return result
    }
}
