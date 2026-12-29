import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct GitHubDeviceLoginView: View {
    @ObservedObject private var github = GitHubStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    let onSuccess: () -> Void
    @State private var challenge: GitHubDeviceOAuth.Challenge?
    @State private var running = false
    @State private var verifying = false
    @State private var foreground = true
    @State private var issue: String?
    @State private var status: String?
    @State private var generation = UUID()
    @State private var job: Task<Void, Never>?
    @State private var copied = false

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(verbatim: t("Подтвердите вход в GitHub", "Confirm GitHub sign-in", "Підтвердьте вхід у GitHub"))
                            .font(.title2.weight(.bold))
                        Text(verbatim: t("Скопируйте код и подтвердите вход на официальной странице GitHub. После возвращения продолжим автоматически.", "Copy the code and approve sign-in on GitHub’s official page. We will continue automatically when you return.", "Скопіюйте код і підтвердьте вхід на офіційній сторінці GitHub. Після повернення продовжимо автоматично."))
                            .font(.body)
                        if let challenge {
                            Text(verbatim: challenge.userCode)
                                .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                                .textSelection(.enabled).padding(.vertical, 8)
                            Button {
                                guard Date() < challenge.expiresAt else { return }
                                UIPasteboard.general.setItems([[UTType.plainText.identifier: challenge.userCode]], options: [.localOnly: true, .expirationDate: challenge.expiresAt])
                                copied = true
                                openURL(GitHubDeviceOAuth.browser)
                            } label: {
                                Label(t("Скопировать код и открыть GitHub", "Copy code and open GitHub", "Скопіювати код і відкрити GitHub"), systemImage: "arrow.up.right.square")
                                    .frame(maxWidth: .infinity)
                            }.nativeStretchActionButton().tint(AppTheme.accent)
                            Text(verbatim: t("Проверьте, что на сайте указано Opened Chat. Разрешите доступ и вернитесь в приложение. Не передавайте код другим.", "Confirm that the site shows Opened Chat. Approve access and return to this app. Never share the code.", "Перевірте, що на сайті вказано Opened Chat. Дозвольте доступ і поверніться до застосунку. Не передавайте код іншим."))
                                .font(.footnote).foregroundStyle(.secondary)
                            if copied { Text(verbatim: t("Код скопирован", "Code copied", "Код скопійовано")).font(.caption).foregroundStyle(.secondary) }
                        }
                        if running {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(verbatim: verifying ? t("Проверяем аккаунт и репозитории…", "Verifying account and repositories…", "Перевіряємо акаунт і репозиторії…") : challenge == nil ? t("Запрашиваем код…", "Requesting code…", "Запитуємо код…") : t("Ожидаем подтверждения GitHub…", "Waiting for GitHub approval…", "Очікуємо підтвердження GitHub…"))
                            }.font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Button { begin() } label: { Label(t("Получить код входа", "Get sign-in code", "Отримати код входу"), systemImage: "key.fill") }
                                .disabled(GitHubDeviceOAuth.configuredClientID == nil || github.isBusy)
                        }
                        if let status { Text(verbatim: status).font(.footnote).foregroundStyle(.secondary) }
                        if let issue { Text(verbatim: issue).font(.footnote).foregroundStyle(AppTheme.danger) }
                    }.padding(.vertical, 8)
                }.listRowBackground(AppTheme.cardBackground)
                Section {
                    Text(verbatim: t("Репозитории — полный доступ к публичным и приватным репозиториям и связанным ресурсам. Actions — изменение рабочих процессов. Projects — чтение и изменение проектов. Обновление входа — сохраняет авторизацию. Доступ ограничен вашими правами и политикой организаций.", "Repositories — broad access to public and private repositories and related resources. Actions — edit workflows. Projects — read and write projects. Renew sign-in — keeps authorization active. Access is constrained by your permissions and organization policies.", "Репозиторії — широкий доступ до публічних і приватних репозиторіїв та пов’язаних ресурсів. Actions — зміна робочих процесів. Projects — читання й зміна проєктів. Оновлення входу — зберігає авторизацію. Доступ обмежено вашими правами й політикою організацій."))
                        .font(.footnote).foregroundStyle(.secondary)
                } header: { Text(verbatim: t("Запрашиваемые разрешения", "Requested permissions", "Запитувані дозволи")) }
                if running {
                    Button(t("Отменить авторизацию", "Cancel authorization", "Скасувати авторизацію"), role: .destructive) { stop(); dismiss() }
                    Text(verbatim: t("Отмена прекращает ожидание. Код на GitHub действует до истечения срока.", "Cancelling stops waiting. The GitHub code remains valid until it expires.", "Скасування припиняє очікування. Код GitHub діє до закінчення строку."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Link(destination: URL(string: "https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/authorizing-oauth-apps#device-flow")!) {
                        Label(t("Помощь и инструкции", "Help and instructions", "Допомога та інструкції"), systemImage: "questionmark.circle")
                    }
                }
            }
            .settingsSurface()
            .navigationTitle("GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { stop(); dismiss() } label: { Text(t("Закрыть", "Close", "Закрити")).accentActionForeground(minimumContrast: 4.5) } } }
        }
        .interactiveDismissDisabled(running)
        .onAppear {
            foreground = scenePhase == .active
            if GitHubDeviceOAuth.configuredClientID != nil { begin() }
            else { issue = t("OAuth недоступен в этой сборке. Используйте ручной токен.", "OAuth is unavailable in this build. Use a manual token.", "OAuth недоступний у цій збірці. Використайте ручний токен.") }
        }
        .onChange(of: scenePhase) { foreground = $0 == .active }
        .onDisappear { stop() }
    }

    private func stop() {
        generation = UUID(); job?.cancel(); job = nil; challenge = nil; running = false; verifying = false; copied = false
    }
    private func begin() {
        guard !running, let clientID = GitHubDeviceOAuth.configuredClientID, !github.isBusy else { return }
        stop(); issue = nil; status = nil; running = true
        let receipt = generation
        let client = GitHubDeviceOAuth(clientID: clientID)
        job = Task { @MainActor in
            defer { if generation == receipt { running = false; verifying = false; challenge = nil; job = nil } }
            do {
                let code = try await client.start()
                guard generation == receipt, !Task.isCancelled else { return }
                challenge = code
                var interval = code.interval
                while Date() < code.expiresAt {
                    let remaining = max(0, code.expiresAt.timeIntervalSinceNow)
                    try await Task.sleep(nanoseconds: UInt64(min(Double(interval), remaining) * 1_000_000_000))
                    while !foreground && Date() < code.expiresAt { try await Task.sleep(nanoseconds: 1_000_000_000) }
                    guard generation == receipt, !Task.isCancelled else { return }
                    if Date() >= code.expiresAt { break }
                    let result: GitHubDeviceOAuth.Poll
                    do { result = try await client.poll(code) }
                    catch GitHubDeviceOAuth.Failure.unreachable {
                        guard generation == receipt, !Task.isCancelled else { return }
                        status = t("Нет ответа GitHub. Повторим автоматически.", "No response from GitHub. Retrying automatically.", "Немає відповіді GitHub. Повторимо автоматично.")
                        interval = max(interval, 10); continue
                    }
                    guard generation == receipt, !Task.isCancelled else { return }
                    status = nil
                    switch result {
                    case .pending: continue
                    case .slowDown(let preferred):
                        interval = max(interval + 5, min(preferred ?? 0, 3600)); continue
                    case .denied:
                        issue = t("Доступ отклонён в GitHub.", "Access was denied on GitHub.", "Доступ відхилено у GitHub."); return
                    case .expired:
                        issue = t("Срок действия кода истёк. Запросите новый.", "The code expired. Request a new code.", "Строк дії коду закінчився. Запитайте новий."); return
                    case .granted(let credential):
                        challenge = nil; verifying = true
                        let accepted = await github.acceptOAuth(credential, clientID: clientID, isCurrent: { generation == receipt && !Task.isCancelled })
                        guard generation == receipt, !Task.isCancelled else { return }
                        if accepted { onSuccess(); dismiss() }
                        else { issue = github.errorMessage ?? t("Не удалось подтвердить подключение.", "Could not confirm connection.", "Не вдалося підтвердити підключення.") }
                        return
                    }
                }
                issue = t("Срок действия кода истёк. Запросите новый.", "The code expired. Request a new code.", "Строк дії коду закінчився. Запитайте новий.")
            } catch {
                guard generation == receipt, !Task.isCancelled else { return }
                switch error as? GitHubDeviceOAuth.Failure {
                case .invalidClient?: issue = t("Client ID не принят GitHub.", "GitHub rejected the client ID.", "GitHub не прийняв Client ID.")
                case .unsupported?: issue = t("Device Flow не включён для этого OAuth-приложения.", "Device Flow is not enabled for this OAuth app.", "Device Flow не увімкнено для цього OAuth-застосунку.")
                default: issue = t("Не удалось завершить вход. Попробуйте ещё раз.", "Could not finish sign-in. Try again.", "Не вдалося завершити вхід. Спробуйте ще раз.")
                }
            }
        }
    }
}
