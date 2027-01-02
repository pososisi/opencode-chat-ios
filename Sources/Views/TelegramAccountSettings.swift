import SwiftUI
import UIKit

private func accountText(_ ru: String, _ en: String, _ uk: String) -> String {
    CatalogLanguage.text(ru, en, uk)
}

struct AccountsSettingsView: View {
    let api: CodexGateway?
    let directory: String

    var body: some View {
        List {
            NavigationLink {
                TelegramAccountSettings(api: api, directory: directory)
            } label: {
                IntegrationCatalogRow(title: "Telegram", detail: accountText("Личный аккаунт · терминальный клиент", "Personal account · terminal client", "Особистий акаунт · термінальний клієнт"), symbol: "paperplane.fill", metadata: .service("telegram"))
            }
        }
        .integrationSurface()
        .navigationTitle(accountText("Аккаунты", "Accounts", "Акаунти"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
struct TelegramAccountSettings: View {
    let api: CodexGateway?
    let directory: String
    var onObserved: ((OpenedMenuReceipt.State) -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var pullRefreshRevision: UUID?
    @State private var state: String = ""
    @State private var busy = false
    @State private var confirm = false
    @State private var confirmationScope = ""
    @State private var copied = ""
    private struct PhoneLoginContext: Identifiable {
        let id = UUID()
        let engine: String
        let scope: String
    }
    @State private var phoneLoginContext: PhoneLoginContext?
    private var engine: String { api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode") }
    private var scope: String { engine + "|" + (api?.menuReceiptScope ?? store.menuReceiptScope) }
    private var connected: Bool {
        api.map { $0.ready && $0.isNetworkActive && $0.terminalToolsSupported } ?? (store.connection != nil && store.isNetworkActive)
    }
    private var secureLoginAvailable: Bool {
        connected && TelegramPhoneLogin.isHTTPS(api?.serverAddress ?? store.connection?.baseURL ?? "")
    }
    private var installed: Bool { ["OPENED_TG_INSTALLED", "OPENED_TG_CONNECTED", "OPENED_TG_UNVERIFIED", "OPENED_TG_DISABLED"].contains(state) }
    private var status: String {
        switch state {
        case "OPENED_TG_CONNECTED": return accountText("Аккаунт подключён", "Account connected", "Акаунт підключено")
        case "OPENED_TG_INSTALLED": return accountText("Клиент установлен · требуется вход", "Client installed · sign in required", "Клієнт встановлено · потрібен вхід")
        case "OPENED_TG_UNVERIFIED": return accountText("Не удалось проверить вход", "Could not verify sign-in", "Не вдалося перевірити вхід")
        case "OPENED_TG_DISABLED": return accountText("Отключён для агента", "Disabled for agent", "Вимкнено для агента")
        case "OPENED_TG_ISOLATION_UNAVAILABLE": return accountText("Изоляция недоступна. Установка заблокирована.", "Isolation unavailable. Installation blocked.", "Ізоляція недоступна. Встановлення заблоковано.")
        case "OPENED_TG_MISSING": return accountText("Клиент не установлен", "Client not installed", "Клієнт не встановлено")
        case "OPENED_TG_UNSUPPORTED": return accountText("Нужен Linux x64 или ARM64", "Linux x64 or ARM64 required", "Потрібен Linux x64 або ARM64")
        case "OPENED_TG_INVALID": return accountText("Повреждённый или другой CLI. Файлы не заменены.", "Invalid or different CLI. Existing files unchanged.", "Пошкоджений або інший CLI. Файли не замінено.")
        case "OPENED_TG_DOWNLOAD": return accountText("Не удалось скачать клиент", "Could not download client", "Не вдалося завантажити клієнт")
        case "OPENED_TG_DEPENDENCIES": return accountText("Не хватает системных утилит", "Required system utilities missing", "Бракує системних утиліт")
        case "ERROR": return accountText("Операция не завершена. Повторите проверку.", "Operation incomplete. Check again.", "Операцію не завершено. Повторіть перевірку.")
        default: return accountText("Состояние не проверено", "Status not checked", "Стан не перевірено")
        }
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Telegram", detail: accountText("Чаты, сообщения, файлы, группы и каналы через gotd/cli.", "Chats, messages, files, groups and channels via gotd/cli.", "Чати, повідомлення, файли, групи та канали через gotd/cli."), symbol: "paperplane.fill", metadata: .service("telegram"))
            }
            Section {
                Label(accountText("Рекомендуется отдельный аккаунт", "A separate account is recommended", "Рекомендується окремий акаунт"), systemImage: "person.crop.circle.badge.exclamationmark")
                    .foregroundStyle(AppTheme.accent)
                Text(accountText("Агент получает доступ к аккаунту на этом сервере. Не используйте основной личный аккаунт. Не передавайте коды входа в чат.", "The agent can access this account on this server. Avoid your main personal account. Never share login codes in chat.", "Агент отримує доступ до акаунта на цьому сервері. Не використовуйте основний особистий акаунт. Не передавайте коди входу в чат."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if installed {
                ManagedIntegrationToggle(activation: .telegram, api: api, directory: directory, parentBusy: busy)
            }
            Section {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(verbatim: status).foregroundStyle(state == "OPENED_TG_CONNECTED" ? AppTheme.accent : Color.secondary)
                }
                if !installed {
                    Button(accountText("Установить на сервер", "Install on server", "Встановити на сервер")) {
                        confirmationScope = scope; confirm = true
                    }.disabled(!connected || busy || TelegramAccount.base(engine) == nil || state == "OPENED_TG_UNSUPPORTED" || state == "OPENED_TG_INVALID")
                }
                if !connected {
                    Text(accountText("Подключите выбранный сервер.", "Connect the selected server.", "Підключіть вибраний сервер.")).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text(accountText("Выбранный движок", "Selected engine", "Вибраний рушій"))
            }
            if installed {
                Section {
                    Button {
                        phoneLoginContext = PhoneLoginContext(engine: engine, scope: api?.menuReceiptScope ?? store.menuReceiptScope)
                    } label: {
                        Label(accountText("Войти по номеру", "Sign in by phone", "Увійти за номером"), systemImage: "phone.fill")
                    }.disabled(!secureLoginAvailable || busy || state == "OPENED_TG_CONNECTED")
                    if !secureLoginAvailable {
                        Text(accountText("Для входа в приложении подключите сервер по HTTPS.", "In-app sign-in requires an HTTPS server.", "Для входу в застосунку підключіть сервер через HTTPS.")).font(.footnote).foregroundStyle(.secondary)
                    }
                    DisclosureGroup(accountText("Вход через консоль", "Sign in through console", "Вхід через консоль")) {
                        IntegrationDocumentationLink(title: accountText("Получить api_id и api_hash", "Get api_id and api_hash", "Отримати api_id та api_hash"), destination: URL(string: "https://my.telegram.org/apps")!)
                        if let command = TelegramAccount.loginCommand(engine) {
                            copyRow(accountText("Скопировать команду входа", "Copy sign-in command", "Скопіювати команду входу"), command: command, key: "login")
                        }
                        Text(accountText("Выполните команду в интерактивной консоли сервера (SSH), не в чате агента. После входа потяните список вниз.", "Run the command in the server's interactive console (SSH), not in agent chat. After signing in, pull the list down to check status.", "Виконайте команду в інтерактивній консолі сервера (SSH), не в чаті агента. Після входу потягніть список вниз.")).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let command = TelegramAccount.logoutCommand(engine) {
                        copyRow(accountText("Скопировать команду выхода", "Copy sign-out command", "Скопіювати команду виходу"), command: command, key: "logout")
                    }
                    Text(accountText("Сессия хранится только здесь, не переносится в другие движки, Keychain или MEGA. Для отзыва доступа завершите сеанс в Telegram → Устройства.", "The session stays here; it is not transferred to other engines, Keychain or MEGA. Revoke access in Telegram → Devices.", "Сесія зберігається лише тут, не переноситься до інших рушіїв, Keychain або MEGA. Відкличте доступ у Telegram → Пристрої.")).font(.footnote).foregroundStyle(.secondary)
                } header: { Text(accountText("Вход в аккаунт", "Account sign-in", "Вхід в акаунт")) }
            }
            Section {
                IntegrationDocumentationLink(title: "gotd/cli · GitHub", destination: URL(string: "https://github.com/gotd/cli/tree/v0.12.1")!)
                IntegrationDocumentationLink(title: accountText("Условия Telegram API", "Telegram API terms", "Умови Telegram API"), destination: URL(string: "https://core.telegram.org/api/terms")!)
            }
        }
        .integrationSurface()
        .environment(\.openedPullRefreshRevision, pullRefreshRevision)
        .refreshable { if connected && !busy { await run(install: false); pullRefreshRevision = UUID() } }
        .navigationTitle("Telegram").navigationBarTitleDisplayMode(.inline)
        .alert(accountText("Установить Telegram CLI?", "Install Telegram CLI?", "Встановити Telegram CLI?"), isPresented: $confirm) {
            Button(accountText("Установить", "Install", "Встановити")) {
                guard confirmationScope == scope else { return }
                Task { await run(install: true) }
            }
            Button(accountText("Отмена", "Cancel", "Скасувати"), role: .cancel) { onObserved?(.canceled) }
        } message: {
            Text(accountText("Скачиваем проверенный gotd/cli. Без sudo и без подключения аккаунта.", "Download verified gotd/cli. No sudo or account sign-in.", "Завантажуємо перевірений gotd/cli. Без sudo та входу в акаунт."))
        }
        .sheet(item: $phoneLoginContext) { context in
            TelegramPhoneLoginView(api: api, directory: directory, engine: context.engine,
                                   expectedScope: context.scope) {
                guard engine == context.engine, (api?.menuReceiptScope ?? store.menuReceiptScope) == context.scope else { return }
                state = "OPENED_TG_CONNECTED"
                onObserved?(.verified)
            }
            .environmentObject(store)
        }
        .task(id: scope) { state = ""; copied = ""; phoneLoginContext = nil }
    }

    private func copyRow(_ title: String, command: String, key: String) -> some View {
        Button {
            UIPasteboard.general.string = command
            copied = key
        } label: {
            Label(title, systemImage: copied == key ? "checkmark" : "doc.on.doc")
        }
    }

    private func run(install: Bool) async {
        guard connected, !busy, let command = TelegramAccount.command(engine, install: install) else { return }
        let original = scope
        busy = true
        defer { busy = false }
        var output = ""
        do {
            if let api {
                let start = try await api.call("terminal/start", ["command": command, "cwd": directory, "direct": true, "fullAccess": false])
                guard let id = start["id"] as? String else { throw GatewayError("No job ID") }
                for _ in 0..<180 {
                    guard scope == original, connected, !Task.isCancelled else { throw CancellationError() }
                    let result = try await api.call("terminal/status", ["id": id])
                    if result["state"] as? String != "running" {
                        guard result["exitCode"] as? Int == 0 else { throw GatewayError("CLI check failed") }
                        output = result["output"] as? String ?? ""
                        break
                    }
                    try await Task.sleep(nanoseconds: 1_500_000_000)
                }
            } else {
                let path: String
                if directory.isEmpty { path = try await store.openCodeProjectsRoot() }
                else { path = directory }
                guard scope == original, connected, path.hasPrefix("/"), path != "/" else { throw CancellationError() }
                let job = try await store.createShell(command: command, directory: path)
                for _ in 0..<180 {
                    guard scope == original, connected, !Task.isCancelled else { throw CancellationError() }
                    let status = try await store.shellStatus(id: job.id, directory: path)
                    if !status.isRunning {
                        guard status.exit == 0, !status.failed else { throw GatewayError("CLI check failed") }
                        let page = try await store.shellOutput(id: job.id, directory: path, cursor: 0)
                        output = page.output
                        try? await store.stopShell(id: job.id, directory: path)
                        break
                    }
                    try await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
            guard scope == original, connected, !Task.isCancelled else { return }
            let known = ["OPENED_TG_CONNECTED", "OPENED_TG_INSTALLED", "OPENED_TG_UNVERIFIED", "OPENED_TG_MISSING", "OPENED_TG_UNSUPPORTED", "OPENED_TG_INVALID", "OPENED_TG_DOWNLOAD", "OPENED_TG_DEPENDENCIES", "OPENED_TG_DISABLED", "OPENED_TG_ISOLATION_UNAVAILABLE"]
            state = output.components(separatedBy: .newlines).last(where: { known.contains($0) }) ?? "ERROR"
            switch state {
            case "OPENED_TG_CONNECTED": onObserved?(.verified)
            case "OPENED_TG_INSTALLED": onObserved?(.installed)
            case "OPENED_TG_DISABLED": onObserved?(.disabled)
            case "OPENED_TG_MISSING": onObserved?(.notConfigured)
            case "OPENED_TG_UNSUPPORTED": onObserved?(.unsupported)
            default: onObserved?(.unverified)
            }
        } catch {
            guard scope == original, !Task.isCancelled else { return }
            state = "ERROR"; onObserved?(.unverified)
        }
    }
}
