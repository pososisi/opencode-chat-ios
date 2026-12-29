import SwiftUI

enum TelegramSessionWarning: LocalizedError {
    case sessionFile

    static var title: String {
        CatalogLanguage.text("Отдельный аккаунт Telegram", "Separate Telegram account", "Окремий акаунт Telegram")
    }

    static var message: String {
        CatalogLanguage.text(
            "Создайте отдельный аккаунт для агента. Tdata содержит готовый доступ к Telegram; файл не отправлен в чат. Gotd/cli не поддерживает прямой импорт. Войдите по номеру в настройках.",
            "Create a separate account for the agent. Tdata contains reusable Telegram access; the file has not been sent to chat. Gotd/cli does not support direct import. Sign in by phone in settings.",
            "Створіть окремий акаунт для агента. Tdata містить готовий доступ до Telegram; файл не надіслано в чат. Gotd/cli не підтримує прямий імпорт. Увійдіть за номером у налаштуваннях."
        )
    }

    var errorDescription: String? { Self.message }
}

struct TelegramSessionWarningModifier: ViewModifier {
    @Binding var warning: Bool
    let api: CodexGateway?
    let directory: String
    @EnvironmentObject private var store: AppStore
    @State private var showSettings = false

    func body(content: Content) -> some View {
        content
            .alert(TelegramSessionWarning.title, isPresented: $warning) {
                Button(CatalogLanguage.text("Открыть Telegram", "Open Telegram", "Відкрити Telegram")) { showSettings = true }
                Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
            } message: { Text(verbatim: TelegramSessionWarning.message) }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    TelegramAccountSettings(api: api, directory: directory)
                        .environmentObject(store)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button { showSettings = false } label: { Text(CatalogLanguage.text("Закрыть", "Close", "Закрити")).accentActionForeground(minimumContrast: 4.5) }
                            }
                        }
                }
            }
    }
}
