import SwiftUI

@MainActor
struct ManagedIntegrationToggle: View {
    let activation: ManagedIntegrationActivation
    let api: CodexGateway?
    let directory: String
    var parentBusy = false

    @EnvironmentObject private var store: AppStore
    @Environment(\.openedPullRefreshRevision) private var pullRefreshRevision
    @State private var enabled: Bool?
    @State private var operation: UUID?
    @State private var issue = ""
    @State private var isolation = ""
    private var engine: String { api?.engineID ?? (store.isOpenCodeFree ? "opencode-free" : "opencode") }
    private var scope: String { api?.nativeAuthScope ?? store.menuReceiptScope }
    private var profileID: UUID? { api?.diagnosticsProfileID ?? store.diagnosticsProfileID }
    private var connected: Bool {
        guard let profileID, EngineRegistry.shared.activeProfile?.id == profileID else { return false }
        return api.map { $0.isNetworkActive && $0.ready && $0.terminalToolsSupported } ?? (store.isNetworkActive && store.connection != nil)
    }
    private func tr(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { enabled == true }, set: { wanted in
                guard enabled != nil, operation == nil, connected, !parentBusy, !wanted || isolation != "unavailable" else { return }
                Task { await update(wanted) }
            })) {
                Label(tr("Включено для агента", "Enabled for agent", "Увімкнено для агента"), systemImage: "switch.2")
            }
            .tint(AppTheme.accent)
            .disabled(enabled == nil || !connected || parentBusy || operation != nil || (isolation == "unavailable" && enabled == false))
            if operation != nil { ProgressView().controlSize(.small) }
            if isolation == "unavailable" {
                Text(verbatim: tr("Изоляция недоступна. Запуск заблокирован.", "Isolation unavailable. Launch blocked.", "Ізоляція недоступна. Запуск заблоковано.")).font(.caption).foregroundStyle(.secondary)
            } else if isolation == "network-shared" {
                Text(verbatim: tr("Файлы и процессы изолированы. Сеть общая.", "Files and processes isolated. Network shared.", "Файли й процеси ізольовані. Мережа спільна.")).font(.caption).foregroundStyle(.secondary)
            } else if isolation == "managed-reference", activation.identity.hasSuffix("/xtool") {
                Text(verbatim: tr("Управление сборками, без изоляции компилятора.", "Build activation, not compiler isolation.", "Керування збірками, без ізоляції компілятора.")).font(.caption).foregroundStyle(.secondary)
            }
            if !issue.isEmpty {
                Text(verbatim: issue).font(.caption).foregroundStyle(.secondary)
            } else if enabled == false {
                Text(verbatim: activation.identity.hasSuffix("/xtool")
                    ? tr("Сборки из приложения отключены.", "App-managed builds disabled.", "Збірки із застосунку вимкнено.")
                    : tr("Файлы остаются на сервере.", "Files remain on the server.", "Файли залишаються на сервері."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: scope + "|" + activation.identity + "|" + String(connected)) {
            enabled = nil; issue = ""; operation = nil; isolation = ""
            if connected { await update(nil) }
        }
        .onChange(of: pullRefreshRevision) { revision in
            if revision != nil && connected && !parentBusy && operation == nil { Task { await update(nil) } }
        }
    }

    private func update(_ wanted: Bool?) async {
        guard connected, operation == nil, !scope.isEmpty, let command = activation.command(enabled: wanted, engine: engine) else { return }
        let original = scope, originalProfile = profileID, request = UUID()
        operation = request; issue = ""
        func current() -> Bool {
            connected && scope == original && profileID == originalProfile && operation == request && !Task.isCancelled
        }
        defer { if scope == original, operation == request { operation = nil } }
        do {
            let output: String
            if let api {
                guard current() else { throw CancellationError() }
                let path = directory.isEmpty ? api.cwd : directory
                let result = try await api.call("terminal/start", ["command": command, "cwd": path, "direct": true, "fullAccess": false], allowWakeRetry: false)
                guard let id = result["id"] as? String else { throw GatewayError("Integration status unavailable") }
                var finished: String?
                for _ in 0..<40 {
                    guard current() else { throw CancellationError() }
                    let state = try await api.call("terminal/status", ["id": id], allowWakeRetry: false)
                    guard current() else { throw CancellationError() }
                    if state["state"] as? String != "running" {
                        guard state["state"] as? String == "finished", state["exitCode"] as? Int == 0 else { throw GatewayError("Integration change not confirmed") }
                        finished = state["output"] as? String
                        break
                    }
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
                guard let finished else { throw GatewayError("Integration status timed out") }
                output = finished
            } else {
                let path = directory.isEmpty ? try await store.openCodeProjectsRoot() : directory
                guard current(), path.hasPrefix("/"), path != "/" else { throw CancellationError() }
                let job = try await store.createShell(command: command, directory: path)
                var cursor = 0, combined = "", finished = false
                for _ in 0..<40 {
                    guard current() else { throw CancellationError() }
                    let state = try await store.shellStatus(id: job.id, directory: path)
                    let page = try await store.shellOutput(id: job.id, directory: path, cursor: cursor)
                    guard current(), !page.truncated, combined.utf8.count + page.output.utf8.count < 8192 else { throw CancellationError() }
                    if page.cursor > cursor { combined += page.output; cursor = page.cursor }
                    else if cursor == 0 && !page.output.isEmpty { combined = page.output }
                    if !state.isRunning && !["queued", "pending", "starting"].contains(state.status) && cursor >= page.size {
                        guard !state.failed, state.exit == nil || state.exit == 0 else { throw GatewayError("Integration change not confirmed") }
                        finished = true; break
                    }
                    try await Task.sleep(nanoseconds: 500_000_000)
                }
                guard finished else { throw GatewayError("Integration status timed out") }
                output = combined
            }
            guard current(), let actual = ManagedIntegrationActivation.parse(output), wanted == nil || actual.enabled == wanted else { throw GatewayError("Integration state unverified") }
            isolation = actual.isolation
            enabled = actual.enabled
            if !actual.installed { issue = tr("Установка не подтверждена.", "Installation not confirmed.", "Встановлення не підтверджено.") }
        } catch {
            guard current() else { return }
            // A timeout is not success. Re-read the actual server state before
            // allowing another mutation, even when the old UI value was known.
            enabled = nil
            isolation = ""
            issue = tr("Состояние не подтверждено. Проверьте снова.", "State not confirmed. Check again.", "Стан не підтверджено. Перевірте знову.")
        }
    }
}
