import SwiftUI

/// An in-memory approval for one pending connection. No provider secret goes
/// into the installer command, approval UI, persisted preferences or logs.
@MainActor
final class IntegrationDependencyGate: ObservableObject {
    @Published var showing = false
    @Published private(set) var busy = false
    @Published private(set) var installing = false
    @Published private(set) var error: String?
    @Published private(set) var log: String?
    @Published private(set) var title = ""
    @Published private(set) var canInstall = false
    @Published private(set) var canRetry = false
    @Published private(set) var installedVersion: String?
    @Published private(set) var checkedMissing = false
    @Published private(set) var installationApproved = false

    private var proceed: (() -> Void)?
    private var owner: AppStore?
    private var scope = ""
    private var generation = UUID()

    func request(store: AppStore, name: String, proceed: @escaping () -> Void) {
        guard !busy, !showing else { return }
        title = name
        error = nil
        log = nil
        canInstall = false
        canRetry = false
        installedVersion = nil
        checkedMissing = false
        installationApproved = false
        owner = store
        scope = store.menuReceiptScope
        generation = UUID()
        self.proceed = proceed
        check()
    }

    // Recheck never redownloads. Resume the pending action only if the
    // runtime's executable probe succeeds on this same server.
    func retryCheck() {
        guard showing, (canRetry || canInstall), !busy else { return }
        check()
    }

    private func check() {
        guard let owner, !scope.isEmpty, scope == owner.menuReceiptScope, proceed != nil else { cancel(); return }
        let expected = scope, token = generation
        busy = true; error = nil; log = nil; canRetry = false; canInstall = false
        installedVersion = nil; checkedMissing = false
        Task { @MainActor in
            do {
                let installed = try await owner.integrationNodeStatus()
                guard token == generation else { return }
                guard expected == owner.menuReceiptScope, self.proceed != nil else { cancel(); return }
                busy = false
                if let installed {
                    // System runtimes already meet this tool's version requirement.
                    // Only our own managed runtime needs the keep/reinstall choice.
                    if !installed.isManaged {
                        finish()
                        return
                    }
                    installedVersion = installed.version
                    showing = true
                } else {
                    checkedMissing = true
                    canInstall = true
                    showing = true
                }
            } catch {
                guard token == generation else { return }
                guard expected == owner.menuReceiptScope else { cancel(); return }
                busy = false
                self.recordFailure(error)
                canRetry = true
                showing = true
            }
        }
    }

    func install(forceReinstall: Bool = false) {
        guard showing, (canInstall || (forceReinstall && installedVersion != nil)), let owner, scope == owner.menuReceiptScope, proceed != nil, !installing else { return }
        let expected = scope, token = generation
        installationApproved = true
        installing = true
        busy = true
        checkedMissing = false
        error = nil
        log = nil
        canInstall = false
        canRetry = false
        Task { @MainActor in
            do {
                let installed = try await owner.installIntegrationNode(expectedScope: expected, forceReinstall: forceReinstall)
                guard token == generation else { return }
                guard expected == owner.menuReceiptScope, self.proceed != nil else { cancel(); return }
                installedVersion = installed.version
                installing = false; busy = false
                finish()
            } catch {
                guard token == generation else { return }
                guard expected == owner.menuReceiptScope else { cancel(); return }
                installing = false; busy = false
                self.recordFailure(error)
                // A failed/ambiguous installation must not be retried
                // automatically. The owner may recheck and confirm again.
                canRetry = true
            }
        }
    }

    func connectInstalled() {
        guard showing, !busy, installedVersion != nil, let owner,
              scope == owner.menuReceiptScope else { return }
        finish()
    }

    private func recordFailure(_ failure: Error) {
        let message = L10n.error(failure)
        let lines = message.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if lines.count > 1, let first = lines.first, let last = lines.last {
            error = first + "\n" + last
            log = message
        } else {
            error = message
            log = nil
        }
    }

    private func finish() {
        let next = proceed
        proceed = nil
        owner = nil
        canInstall = false
        canRetry = false
        showing = false
        next?()
    }

    func cancel() {
        generation = UUID()
        proceed = nil
        owner = nil
        scope = ""
        canInstall = false
        canRetry = false
        installing = false
        busy = false
        installationApproved = false
        installedVersion = nil
        checkedMissing = false
        showing = false
    }
}

@MainActor
private struct IntegrationDependencyCard: ViewModifier {
    @ObservedObject var gate: IntegrationDependencyGate

    func body(content: Content) -> some View {
        content.sheet(isPresented: $gate.showing, onDismiss: { gate.cancel() }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    IntegrationDetailHeader(title: CatalogLanguage.text("Зависимости", "Dependencies", "Залежності"),
                        detail: gate.title, symbol: "shippingbox.fill", metadata: .init(hashtags: ["#nodejs"]))
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Node.js " + (gate.installedVersion ?? IntegrationNodeRuntime.version + " LTS"), systemImage: "terminal")
                            .font(.headline).foregroundStyle(AppTheme.accentBright)
                        if let version = gate.installedVersion {
                            Label(CatalogLanguage.text("Установлен и проверен", "Installed and verified", "Встановлений і перевірений") + " · " + version, systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.mint)
                            Text(CatalogLanguage.text("Можно оставить эту версию или установить новую копию. Старая не удаляется.", "Keep this version or install a fresh copy. The old one is preserved.", "Можна залишити цю версію або встановити нову копію. Стара зберігається."))
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                            if gate.checkedMissing {
                                Label(CatalogLanguage.text("Подходящий Node.js не найден", "Compatible Node.js not found", "Сумісний Node.js не знайдено"), systemImage: "exclamationmark.circle")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                            }
                            Text(verbatim: CatalogLanguage.text("Для работы инструмента нужен Node.js. Если подходящая версия отсутствует, скачаем проверенный архив в домашнюю папку сервера, без sudo и замены системной версии.", "The tool needs Node.js. If a compatible version is missing, download a verified archive to the server user's home folder without sudo or replacing system Node.", "Для роботи інструмента потрібен Node.js. Якщо сумісна версія відсутня, завантажимо перевірений архів до домашньої папки сервера, без sudo та заміни системної версії."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(GlassRoundedBackground())
                    if let error = gate.error {
                        Text(verbatim: error).font(.footnote).foregroundStyle(AppTheme.danger)
                    }
                    if let log = gate.log {
                        DisclosureGroup(CatalogLanguage.text("Журнал установки", "Installation log", "Журнал встановлення")) {
                            Text(verbatim: log).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        }.font(.footnote)
                    }
                    if gate.busy {
                        ProgressView(gate.installing
                            ? CatalogLanguage.text("Установка и проверка…", "Installing and checking…", "Встановлення та перевірка…")
                            : CatalogLanguage.text("Проверка Node.js…", "Checking Node.js…", "Перевірка Node.js…"))
                            .frame(maxWidth: .infinity)
                    }
                    if gate.canRetry || gate.canInstall {
                        Button { gate.retryCheck() } label: {
                            Label(CatalogLanguage.text("Повторить проверку", "Check again", "Повторити перевірку"), systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity, minHeight: 42)
                        }.nativeStretchActionButton(prominent: false).tint(AppTheme.accent)
                    }
                    if gate.installedVersion != nil && !gate.busy {
                        Button { gate.connectInstalled() } label: {
                            IntegrationCredentialActionLabel(title: CatalogLanguage.text("Оставить старый", "Keep existing", "Залишити старий"), busy: false)
                        }.nativeStretchActionButton().tint(AppTheme.accent)
                        Button { gate.install(forceReinstall: true) } label: {
                            IntegrationCredentialActionLabel(title: CatalogLanguage.text("Переустановить", "Reinstall", "Перевстановити"), busy: false)
                        }.nativeStretchActionButton(prominent: false).tint(AppTheme.accent)
                    }
                    if gate.canInstall {
                        Button { gate.install() } label: {
                            IntegrationCredentialActionLabel(title: CatalogLanguage.text("Установить и подключить", "Install and connect", "Встановити й підключити"), busy: gate.installing)
                        }.nativeStretchActionButton().tint(AppTheme.accent)
                    }
                    if !gate.installing && (!gate.installationApproved || !gate.busy) {
                        Button { gate.cancel() } label: {
                            Text(verbatim: gate.installationApproved
                                 ? CatalogLanguage.text("Закрыть", "Close", "Закрити")
                                 : CatalogLanguage.text("Отмена", "Cancel", "Скасувати"))
                                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 42)
                        }.nativeStretchActionButton(prominent: false).tint(AppTheme.primaryInk)
                    }
                }.padding(20)
            }.background(AppBackdrop())
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled(gate.installing)
        }
    }
}

extension View {
    @MainActor func integrationDependencyCard(_ gate: IntegrationDependencyGate) -> some View {
        modifier(IntegrationDependencyCard(gate: gate))
    }
}
