import SwiftUI

/// An in-memory approval for one pending connection. No provider secret goes
/// into the installer command, approval UI, persisted preferences or logs.
@MainActor
final class IntegrationDependencyGate: ObservableObject {
    @Published var showing = false
    @Published private(set) var busy = false
    @Published private(set) var installing = false
    @Published private(set) var error: String?
    @Published private(set) var title = ""
    @Published private(set) var canInstall = false

    private var proceed: (() -> Void)?
    private var owner: AppStore?
    private var scope = ""

    func request(store: AppStore, name: String, proceed: @escaping () -> Void) {
        guard !busy, !showing else { return }
        let expected = store.menuReceiptScope
        title = name
        error = nil
        canInstall = false
        owner = store
        scope = expected
        self.proceed = proceed
        busy = true
        Task { @MainActor in
            do {
                let available = try await store.integrationNodeAvailable()
                guard expected == store.menuReceiptScope, self.proceed != nil else { cancel(); return }
                busy = false
                if available { finish() }
                else { canInstall = true; showing = true }
            } catch {
                busy = false
                self.error = L10n.error(error)
                canInstall = false
                showing = true
            }
        }
    }

    func install() {
        guard showing, canInstall, let owner, scope == owner.menuReceiptScope, proceed != nil, !installing else { return }
        let expected = scope
        installing = true
        busy = true
        error = nil
        canInstall = false
        Task { @MainActor in
            defer { installing = false; busy = false }
            do {
                try await owner.installIntegrationNode(expectedScope: expected)
                guard expected == owner.menuReceiptScope, self.proceed != nil else { cancel(); return }
                finish()
            } catch {
                self.error = L10n.error(error)
                // No automatic reattempt after an ambiguous installation.
                proceed = nil
            }
        }
    }

    private func finish() {
        let next = proceed
        proceed = nil
        owner = nil
        canInstall = false
        showing = false
        next?()
    }

    func cancel() {
        proceed = nil
        owner = nil
        scope = ""
        canInstall = false
        busy = false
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
                        Label("Node.js " + IntegrationNodeRuntime.version + " LTS", systemImage: "terminal")
                            .font(.headline).foregroundStyle(AppTheme.accentBright)
                        Text(verbatim: CatalogLanguage.text("Для работы этого инструмента нужен Node.js. Скачаем проверенный архив с nodejs.org в домашнюю папку сервера, без sudo и без замены системной версии.", "This tool needs Node.js. Download a verified archive from nodejs.org into the server user's home folder, without sudo or replacing system Node.", "Для роботи цього інструмента потрібен Node.js. Завантажимо перевірений архів з nodejs.org до домашньої папки сервера, без sudo та заміни системної версії."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(GlassRoundedBackground())
                    if let error = gate.error {
                        Text(verbatim: error).font(.footnote).foregroundStyle(AppTheme.danger)
                    }
                    if gate.installing {
                        ProgressView(CatalogLanguage.text("Установка и проверка…", "Installing and checking…", "Встановлення та перевірка…"))
                            .frame(maxWidth: .infinity)
                    }
                    if gate.canInstall {
                        Button { gate.install() } label: {
                            IntegrationCredentialActionLabel(title: CatalogLanguage.text("Установить и подключить", "Install and connect", "Встановити й підключити"), busy: gate.installing)
                        }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                    }
                    Button { gate.cancel() } label: {
                        Text(verbatim: CatalogLanguage.text("Отмена · не подключать", "Cancel · do not connect", "Скасувати · не підключати"))
                            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 42)
                    }.buttonStyle(.bordered).tint(AppTheme.primaryInk).disabled(gate.installing)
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
