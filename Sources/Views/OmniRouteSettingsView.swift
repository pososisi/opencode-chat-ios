import SwiftUI

extension OmniRoutePriority {
    var displayTitle: String {
        switch self {
        case .balanced: return label + " · " + CatalogLanguage.text("Баланс", "Balanced", "Баланс")
        case .fast: return label + " · " + CatalogLanguage.text("Скорость", "Speed", "Швидкість")
        case .coding: return label + " · " + CatalogLanguage.text("Код", "Coding", "Код")
        case .freeCoding: return label + " · " + CatalogLanguage.text("Бесплатные", "Free", "Безкоштовні")
        case .fillFirst: return label + " · " + CatalogLanguage.text("До лимита", "Until quota", "До ліміту")
        }
    }
    var symbol: String {
        switch self {
        case .balanced: return "slider.horizontal.3"
        case .fast: return "bolt.fill"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .freeCoding: return "leaf"
        case .fillFirst: return "arrow.triangle.2.circlepath"
        }
    }
}

/// The local router is automatically installed and protected by generated
/// credentials. The owner manages upstream accounts in the Models screen.
struct OmniRouteSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var status: String?
    @State private var failed = false
    @State private var checking = false

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    var body: some View {
        List {
            if store.isOpenCodeFree {
                Section {
                    IntegrationDetailHeader(title: "OmniRoute",
                        detail: t("Автоматический маршрутизатор бесплатных моделей", "Automatic free-model router", "Автоматичний маршрутизатор безкоштовних моделей"),
                        symbol: "arrow.triangle.branch", metadata: .init(address: "github.com/cheaper-inference/OmniRoute", hashtags: ["#free", "#local"]),
                        embeddedInSection: true)
                    if store.omniRouteSettingUp {
                        ProgressView(t("Подключаем…", "Connecting…", "Підключаємо…"))
                    } else if let error = store.omniRouteSetupError {
                        Text(verbatim: error).font(.footnote).foregroundStyle(.red)
                    } else if store.omniRouteRecord != nil {
                        Label(t("Подключено", "Connected", "Підключено"), systemImage: "checkmark.circle.fill").foregroundStyle(AppTheme.mint)
                    } else {
                        Label(t("Не подключено", "Not connected", "Не підключено"), systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                    }
                    Button { Task { await store.ensureManagedOmniRoute() } } label: {
                        Label(t("Повторить подключение", "Retry connection", "Повторити підключення"), systemImage: "arrow.clockwise")
                    }.disabled(store.omniRouteSettingUp || !store.isNetworkActive)
                    NavigationLink { OmniRouteProviderListView() } label: {
                        Label(t("Модели и ключи", "Models and keys", "Моделі та ключі"), systemImage: "key")
                    }
                    Link(destination: URL(string: "https://github.com/cheaper-inference/OmniRoute")!) {
                        Label(t("Документация", "Documentation", "Документація"), systemImage: "book")
                    }
                }.listRowBackground(AppTheme.cardBackground)
                Section {
                    Button {
                        checking = true
                        Task { @MainActor in
                            defer { checking = false }
                            do {
                                try await store.refreshOmniRouteFillFirst()
                                failed = false; status = t("Готово", "Ready", "Готово")
                            } catch {
                                failed = true; status = t("Нет доступных бесплатных моделей для fill-first.", "No eligible free models for fill-first yet.", "Немає доступних безкоштовних моделей для fill-first."")
                            }
                        }
                    } label: {
                        Label(t("Настроить fill-first", "Set up fill-first", "Налаштувати fill-first"), systemImage: "arrow.triangle.2.circlepath")
                    }.disabled(checking || store.omniRouteSettingUp || store.omniRouteRecord == nil)
                    if let status { Text(verbatim: status).foregroundStyle(failed ? Color.red : AppTheme.mint).font(.footnote) }
                } footer: {
                    Text(t("OmniRoute работает на выбранном сервере. Ключ подключения генерируется автоматически.", "OmniRoute runs on the selected server. Its connection key is generated automatically.", "OmniRoute працює на вибраному сервері. Ключ підключення генерується автоматично."))
                }.listRowBackground(AppTheme.cardBackground)
            }
        }
        .settingsSurface()
        .navigationTitle("OmniRoute")
        .navigationBarTitleDisplayMode(.inline)
    }
}
