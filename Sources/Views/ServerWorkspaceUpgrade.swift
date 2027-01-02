import SwiftUI
import UIKit

/// A restart is an explicit action by the server owner in their own terminal.
struct ServerWorkspaceUpgrade: View {
    let engine: String
    let requiresUpgrade: Bool
    let onRetry: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Label {
                        Text(requiresUpgrade
                             ? CatalogLanguage.text("Нужно обновить сервер", "Server update required", "Потрібно оновити сервер")
                             : CatalogLanguage.text("Доступ ограничен сервером", "Access restricted by server", "Доступ обмежено сервером"))
                            .font(.headline)
                    } icon: { Image(systemName: "exclamationmark.shield").foregroundStyle(AppTheme.warning) }
                    if requiresUpgrade {
                        Text(CatalogLanguage.text(
                            "Запустите команду ниже в исходном терминале сервера от того же пользователя. Обычный запуск может оставить старый процесс работающим: требуется именно restart. Дождитесь запуска и проверьте снова. Перезапуск прервёт текущие задачи сервера.",
                            "Run the command below in the server's original terminal as the same user. A normal start may leave the old process running: restart is required. Wait for the server and check again. Restarting will interrupt running server tasks.",
                            "Запустіть команду нижче в початковому терміналі сервера від того ж користувача. Звичайний запуск може залишити старий процес працювати: потрібен саме restart. Дочекайтеся запуску й перевірте знову. Перезапуск перерве поточні завдання сервера."))
                            .foregroundStyle(.secondary)
                        Text(ServerWorkspaceAccess.restartCommand(engine: engine))
                            .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(AppTheme.controlFill, in: RoundedRectangle(cornerRadius: 14))
                        Button {
                            UIPasteboard.general.string = ServerWorkspaceAccess.restartCommand(engine: engine)
                        } label: {
                            Label(CatalogLanguage.text("Копировать команду", "Copy command", "Копіювати команду"), systemImage: "doc.on.doc")
                        }
                    } else {
                        Text(CatalogLanguage.text(
                            "Сервер не разрешил расширенный доступ. Используйте отдельного пользователя без root и его обычные права доступа.",
                            "The server did not allow broader access. Use a dedicated, non-root user and its normal filesystem permissions.",
                            "Сервер не дозволив розширений доступ. Використовуйте окремого користувача без root та його звичайні права доступу."))
                            .foregroundStyle(.secondary)
                    }
                    Text(CatalogLanguage.text("Потяните экран вниз, чтобы проверить доступ.", "Pull down to check access again.", "Потягніть екран вниз, щоб перевірити доступ.")).font(.footnote).foregroundStyle(.secondary)
                }.padding(20)
            }
            .scrollBounceBehavior(.always)
            .refreshable { dismiss(); onRetry() }
            .background(AppBackdrop())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) }
                }
            }
        }
    }
}
