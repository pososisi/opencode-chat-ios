import SwiftUI

/// Keyless reference lookup; the owner toggles only read-only access to the
/// public Open UI repository. Configuration status is not an Internet probe.
struct OpenUIReferenceSettings: View {
    let api: CodexGateway?
    @EnvironmentObject private var store: AppStore
    @State private var enabled: Bool?
    @State private var loading = false
    @State private var failure: String?
    @StateObject private var dependency = IntegrationDependencyGate()

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Open UI",
                    detail: t("Референсы реальных интерфейсов, жестов и анимаций. Бесплатно, без регистрации и API-ключа.",
                              "References for real interfaces, gestures and motion. Free, with no registration or API key.",
                              "Референси реальних інтерфейсів, жестів та анімацій. Безкоштовно, без реєстрації й API-ключа."),
                    symbol: "rectangle.on.rectangle.angled", metadata: .service("open-ui"))
            }
            Section {
                Toggle(isOn: Binding(get: { enabled == true }, set: { next in
                    if next && api == nil {
                        dependency.request(store: store, name: "Open UI") { Task { await setEnabled(true) } }
                    } else { Task { await setEnabled(next) } }
                })) {
                    Text(verbatim: t("Разрешить поиск агенту", "Allow agent lookup", "Дозволити пошук агенту"))
                }
                .tint(AppTheme.accent)
                .disabled(loading || dependency.busy || enabled == nil)
                if loading { ProgressView() }
                Text(verbatim: enabled == nil
                     ? t("Состояние не проверено", "Configuration unverified", "Стан не перевірено")
                     : enabled == true
                     ? t("Доступ к поиску включён", "Lookup enabled", "Доступ до пошуку ввімкнено")
                     : t("Доступ к поиску выключен", "Lookup disabled", "Доступ до пошуку вимкнено"))
                    .font(.footnote).foregroundStyle(.secondary)
                if let failure {
                    Text(failure).font(.footnote).foregroundStyle(.secondary)
                    Button(t("Повторить проверку", "Check again", "Повторити перевірку")) { Task { await reload() } }
                }
            } header: {
                Text(verbatim: t("Подключение", "Connection", "Підключення"))
            } footer: {
                IntegrationCredentialHint(storage: .noKey, note: t("Агент ищет метаданные на сервере и читает выбранные DESIGN.md; поиск лучше задавать на английском. Видео и изображения не скачиваются автоматически, файлы проекта не меняются. Токены модели расходуются как обычно. После включения старым чатам может потребоваться новый чат.",
                                 "The agent searches metadata on your server and reads selected DESIGN.md guides; English search terms work best. Videos and images are not downloaded automatically, and project files are not modified. Model usage still applies. Older sessions may require a new chat after enabling.",
                                 "Агент шукає метадані на сервері й читає вибрані DESIGN.md; краще задавати пошук англійською. Відео та зображення не завантажуються автоматично, файли проєкту не змінюються. Токени моделі витрачаються як зазвичай. Після ввімкнення старим чатам може знадобитися новий чат."))
            }
            Section {
                IntegrationDocumentationLink(title: t("Галерея Open UI", "Open UI gallery", "Галерея Open UI"), destination: URL(string: "https://openui.lol/")!)
                IntegrationDocumentationLink(title: "GitHub", destination: URL(string: "https://github.com/21ar/open-ui")!)
            } header: {
                Text(verbatim: t("Документация", "Documentation", "Документація"))
            }
        }
        .navigationTitle("Open UI")
        .navigationBarTitleDisplayMode(.inline)
        .integrationSurface()
        .integrationDependencyCard(dependency)
        .task { await reload() }
    }

    @MainActor private func reload() async {
        guard !loading else { return }
        loading = true
        failure = nil
        defer { loading = false }
        do {
            if let api {
                let result = try await api.call("integration/configuration")
                guard let state = result["open-ui"] as? CodexJSON, state["configured"] as? Bool == true,
                      let flag = state["enabled"] as? Bool else {
                    throw GatewayError(t("Обновите сервер Opened Chat.", "Update the Opened Chat server.", "Оновіть сервер Opened Chat."))
                }
                enabled = flag
            } else {
                enabled = try await store.openCodeOpenUIEnabled()
            }
        } catch {
            enabled = nil
            failure = L10n.error(error)
        }
    }

    @MainActor private func setEnabled(_ next: Bool) async {
        guard !loading, enabled != nil else { return }
        loading = true
        failure = nil
        defer { loading = false }
        do {
            if let api {
                let result = try await api.call("integration/toggle", ["name": "open-ui", "enabled": next])
                guard let state = result["open-ui"] as? CodexJSON, let flag = state["enabled"] as? Bool else {
                    throw GatewayError(t("Сервер не подтвердил настройку.", "The server did not confirm the setting.", "Сервер не підтвердив налаштування."))
                }
                enabled = flag
            } else {
                try await store.setOpenCodeOpenUIEnabled(next)
                enabled = try await store.openCodeOpenUIEnabled()
            }
        } catch {
            enabled = nil
            failure = L10n.error(error)
        }
    }
}
