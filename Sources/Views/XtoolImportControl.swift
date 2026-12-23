import SwiftUI
import UniformTypeIdentifiers

struct XtoolImportControl: View {
    let host: BuildHost
    let disabled: Bool
    let onImported: () -> Void
    var onBusyChanged: (Bool) -> Void = { _ in }
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @State private var choosing = false
    @State private var candidate: URL?
    @State private var candidateAccess = false
    @State private var task: Task<Void, Never>?
    @State private var completedBytes: Int64 = 0
    @State private var totalBytes: Int64 = 0
    @State private var errorText: String?

    private func tr(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private func importError(_ error: Error) -> String {
        let message = error.localizedDescription
        switch message {
        case "Select a regular Xcode .xip archive (maximum 32 GB).", "Invalid Xcode archive size (maximum 32 GB)":
            return tr("Выберите архив Xcode.xip до 32 ГБ.", "Select a regular Xcode.xip archive up to 32 GB.", "Оберіть архів Xcode.xip до 32 ГБ.")
        case "iCloud download did not finish. Download the XIP in Files and retry.":
            return tr("Загрузка из iCloud не завершилась. Скачайте XIP в приложении «Файлы» и повторите импорт.", "iCloud download did not finish. Download the XIP in Files and retry.", "Завантаження з iCloud не завершилося. Завантажте XIP у програмі «Файли» й повторіть імпорт.")
        case "Not a valid Xcode XIP archive.", "Not a valid Xcode XIP archive":
            return tr("Файл не является архивом XIP.", "Not a valid XIP archive.", "Файл не є архівом XIP.")
        case "Archive changed while importing.", "Incomplete or corrupted archive", "Unexpected import offset.":
            return tr("Передача файла неполная или повреждена. Повторите импорт.", "The transfer is incomplete or corrupted. Retry the import.", "Передача файлу неповна або пошкоджена. Повторіть імпорт.")
        case "An Xcode archive already exists on the server. Move it before importing another.",
             "An Xcode archive already exists. Move it before importing another.",
             "An archive already exists in Downloads":
            return tr("На сервере уже есть Xcode.xip. Переместите старый файл перед импортом.", "An Xcode archive already exists. Move the previous file before importing.", "На сервері вже є Xcode.xip. Перемістіть старий файл перед імпортом.")
        case "Finish the active setup, build or import first", "Finish the active setup or build first":
            return tr("Сначала завершите установку, сборку или текущий импорт.", "Finish the active setup, build or import first.", "Спочатку завершіть встановлення, збірку або поточний імпорт.")
        case "An explicit OPENED_XCODE path is configured; use that path on the server", "An explicit OPENED_XCODE path is configured; use it on the server.":
            return tr("На сервере указан OPENED_XCODE. Импортируйте архив в эту папку вручную.", "OPENED_XCODE is set. Import the archive there manually.", "На сервері вказано OPENED_XCODE. Імпортуйте архів до цієї теки вручну.")
        case "Not enough disk space for Xcode import":
            return tr("На сервере недостаточно места для Xcode.", "Not enough server disk space for Xcode.", "На сервері недостатньо місця для Xcode.")
        default: return L10n.error(error)
        }
    }
    private var unsupported: Bool {
        if case .codex(let api) = host { return !api.supportsXtoolImport }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if task != nil {
                if totalBytes > 0 {
                    ProgressView(value: Double(completedBytes), total: Double(totalBytes))
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: completedBytes, countStyle: .file) +
                         " / " + ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    ProgressView(tr("Подготавливаем архив (при необходимости из iCloud)…", "Preparing archive (downloading from iCloud if needed)…", "Готуємо архів (за потреби з iCloud)…"))
                        .font(.caption)
                }
                Button(role: .cancel) { task?.cancel() } label: {
                    Label(tr("Отменить импорт", "Cancel import", "Скасувати імпорт"), systemImage: "xmark.circle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
            } else if let candidate {
                // Present confirmation inline, not as another alert during the
                // document picker's dismissal. Nested sheets/alerts in chat cards
                // can otherwise swallow the confirmation on iOS.
                Text(verbatim: candidate.lastPathComponent)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(verbatim: tr("Архив будет загружен в Downloads выбранного сервера. Существующие архивы не заменяются. Оставьте карточку открытой до окончания импорта. Установка SDK подтверждается отдельно.",
                                   "The archive will be uploaded to Downloads on the selected server. Existing archives are not replaced. Keep this card open until the import finishes. SDK installation is confirmed separately.",
                                   "Архів буде завантажено до Downloads обраного сервера. Наявні архіви не замінюються. Залиште картку відкритою до завершення імпорту. Встановлення SDK підтверджується окремо."))
                    .font(.caption).foregroundStyle(.secondary)
                Button { start() } label: {
                    Label(tr("Подтвердить импорт", "Confirm import", "Підтвердити імпорт"), systemImage: "arrow.up.circle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent).disabled(disabled || unsupported)
                Button(role: .cancel) { clearCandidate() } label: {
                    Label(tr("Выбрать другой файл", "Choose a different file", "Обрати інший файл"), systemImage: "xmark.circle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
            } else {
                Button {
                    errorText = nil
                    choosing = true
                } label: {
                    Label(tr("Импортировать файл", "Import file", "Імпортувати файл"), systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).tint(AppTheme.accent).disabled(disabled || unsupported)
                if unsupported {
                    Text(verbatim: tr("Для импорта файла обновите сервер.", "Update the server to import files.", "Для імпорту файлу оновіть сервер."))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let errorText { Text(verbatim: errorText).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [UTType(filenameExtension: "xip") ?? .data, .archive, .data]) { result in
            switch result {
            case .success(let url):
                guard url.pathExtension.lowercased() == "xip" else {
                    errorText = tr("Выберите исходный архив Xcode.xip.", "Select an original Xcode.xip archive.", "Оберіть оригінальний архів Xcode.xip.")
                    return
                }
                clearCandidate()
                // Claim the provider URL before leaving the picker callback.
                // The reader owns this claim once confirmation occurs.
                candidateAccess = url.startAccessingSecurityScopedResource()
                candidate = url
            case .failure(let error): errorText = error.localizedDescription
            }
        }
        .onDisappear {
            task?.cancel()
            clearCandidate()
        }
    }

    private func clearCandidate() {
        if candidateAccess { candidate?.stopAccessingSecurityScopedResource() }
        candidateAccess = false
        candidate = nil
    }

    private func start() {
        guard let candidate, task == nil, !disabled else { return }
        let reader = XtoolArchiveReader(url: candidate, alreadyAccessing: candidateAccess)
        self.candidate = nil
        candidateAccess = false
        errorText = nil
        completedBytes = 0
        totalBytes = 0
        onBusyChanged(true)
        task = Task { @MainActor in
            do {
                totalBytes = try await reader.prepare()
                let progress: @MainActor (Int64, Int64) -> Void = { offset, size in
                    completedBytes = offset
                    totalBytes = size
                }
                switch host {
                case .openCode: try await store.importXcodeArchive(reader: reader, size: totalBytes, progress: progress)
                case .codex(let api): try await api.importXcodeArchive(reader: reader, size: totalBytes, progress: progress)
                }
                onImported()
            } catch {
                errorText = Task.isCancelled ? tr("Импорт отменён.", "Import canceled.", "Імпорт скасовано.") : importError(error)
            }
            await reader.close()
            task = nil
            onBusyChanged(false)
        }
    }
}
