import SwiftUI
import UIKit
import UniformTypeIdentifiers

private final class XtoolPickerReceipt {
    let url: URL
    private var access: Bool

    init(url: URL) {
        self.url = url
        self.access = url.startAccessingSecurityScopedResource()
    }

    func takeAccess() -> Bool {
        let result = access
        access = false
        return result
    }

    deinit {
        if access { url.stopAccessingSecurityScopedResource() }
    }
}

/// Present Files directly from the visible UIKit controller. On recent iOS
/// builds the SwiftUI sheet + multi-selection document-browser combination
/// can leave the system Open button stuck before returning any URL.
@MainActor
private final class XtoolNativePicker: NSObject, ObservableObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private weak var picker: UIDocumentPickerViewController?
    private var completion: ((XtoolPickerReceipt?) -> Void)?

    func present(type: UTType, completion: @escaping (XtoolPickerReceipt?) -> Void) -> Bool {
        guard picker == nil, self.completion == nil,
              let window = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .filter({ $0.activationState == .foregroundActive })
                .flatMap(\.windows).first(where: \.isKeyWindow),
              var presenter = window.rootViewController else { return false }
        while let presented = presenter.presentedViewController {
            guard !presented.isBeingDismissed else { return false }
            presenter = presented
        }
        guard presenter.viewIfLoaded?.window != nil, !presenter.isBeingDismissed,
              !presenter.isBeingPresented else { return false }

        let controller = UIDocumentPickerViewController(forOpeningContentTypes: [type], asCopy: false)
        // This import accepts one archive. Selecting the item should return
        // directly instead of entering the multi-select/Open workflow.
        controller.allowsMultipleSelection = false
        controller.shouldShowFileExtensions = true
        controller.delegate = self
        controller.modalPresentationStyle = .formSheet
        self.picker = controller
        self.completion = completion
        presenter.present(controller, animated: true)
        controller.presentationController?.delegate = self
        return true
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        // Claim access synchronously while the selected URL is still valid.
        let receipt = urls.count == 1 ? urls.first.map(XtoolPickerReceipt.init(url:)) : nil
        finish(controller, receipt: receipt)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(controller, receipt: nil)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard let picker, presentationController.presentedViewController === picker else { return }
        finish(picker, receipt: nil)
    }

    private func finish(_ controller: UIDocumentPickerViewController, receipt: XtoolPickerReceipt?) {
        guard picker === controller, let callback = completion else { return }
        completion = nil
        picker = nil
        var delivered = false
        let deliver = {
            guard !delivered else { return }
            delivered = true
            callback(receipt)
        }
        // Run exactly once after the native picker has dismissed. No nested
        // SwiftUI alerts/sheets or stale onDismiss callbacks own the URL.
        if controller.isBeingDismissed, let transition = controller.transitionCoordinator {
            let registered = transition.animate(alongsideTransition: nil) { _ in deliver() }
            if !registered { DispatchQueue.main.async { deliver() } }
        } else if controller.presentingViewController != nil, !controller.isBeingDismissed {
            controller.dismiss(animated: true) { deliver() }
        } else {
            DispatchQueue.main.async { deliver() }
        }
    }
}

/// Optional direct import fallback for a misbehaving Files provider. This is
/// the app's own public Documents/Xcode folder, not a directory picker. Never
/// enumerate or expose other files in the app container.
private enum XtoolLocalArchives {
    static func list() throws -> [URL] {
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var folder = documents.appendingPathComponent("Xcode", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let details = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard details.isDirectory == true, details.isSymbolicLink != true else { throw GatewayError("Invalid local Xcode folder.") }
        // A 2–32 GB archive is user-imported data, not part of automatic device backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return try FileManager.default.contentsOfDirectory(at: folder,
                  includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            .filter { url in
                guard url.pathExtension.lowercased() == "xip",
                      let detail = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
                return detail.isRegularFile == true && detail.isSymbolicLink != true
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}

@MainActor
struct XtoolImportControl: View {
    let host: BuildHost
    let disabled: Bool
    let onImported: () -> Void
    var onBusyChanged: (Bool) -> Void = { _ in }
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @State private var choosing = false
    @StateObject private var nativePicker = XtoolNativePicker()
    @Environment(\.scenePhase) private var scenePhase
    @State private var localArchives: [URL] = []
    @State private var localFolderError: String?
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
    private var xipContentType: UTType {
        UTType(filenameExtension: "xip") ?? UTType(importedAs: "com.apple.xip-archive", conformingTo: .archive)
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
                    openPicker()
                } label: {
                    Label(tr("Импортировать файл", "Import file", "Імпортувати файл"), systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).tint(AppTheme.accent).disabled(disabled || unsupported || choosing)
                DisclosureGroup(tr("Если «Файлы» зависают", "If Files gets stuck", "Якщо «Файли» зависають")) {
                    Text(verbatim: tr("Если «Файлы» не открывают архив, переместите только XIP в «На iPhone → Opened chat → Xcode» и выберите его здесь.",
                                      "If Files cannot open the archive, move just the XIP to On My iPhone → Opened chat → Xcode and select it here.",
                                      "Якщо «Файли» не відкривають архів, перемістіть лише XIP до «На iPhone → Opened chat → Xcode» та виберіть його тут."))
                        .font(.caption2).foregroundStyle(.secondary)
                    ForEach(localArchives, id: \.self) { url in
                        Button { accept(XtoolPickerReceipt(url: url)) } label: {
                            Label(url.lastPathComponent, systemImage: "doc.zipper")
                        }.disabled(disabled || unsupported || choosing)
                    }
                    Button { refreshLocalArchives() } label: {
                        Label(tr("Обновить список", "Refresh list", "Оновити список"), systemImage: "arrow.clockwise")
                    }
                    if let localFolderError { Text(verbatim: localFolderError).font(.caption2).foregroundStyle(.secondary) }
                }
                .font(.subheadline)
                if unsupported {
                    Text(verbatim: tr("Для импорта файла обновите сервер.", "Update the server to import files.", "Для імпорту файлу оновіть сервер."))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let errorText {
                Text(verbatim: errorText).font(.caption).foregroundStyle(AppTheme.danger).textSelection(.enabled)
            }
        }
        .onAppear { refreshLocalArchives() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshLocalArchives() }
        }
        .onDisappear {
            if !choosing {
                task?.cancel()
                clearCandidate()
            }
        }
    }

    private func refreshLocalArchives() {
        do { localArchives = try XtoolLocalArchives.list(); localFolderError = nil }
        catch { localArchives = []; localFolderError = L10n.error(error) }
    }

    private func openPicker() {
        guard !choosing, task == nil else { return }
        errorText = nil
        choosing = true
        if !nativePicker.present(type: xipContentType, completion: { receipt in
            if let receipt { accept(receipt) }
            choosing = false
        }) {
            choosing = false
            errorText = tr("Не удалось открыть «Файлы». Повторите попытку.", "Could not open Files. Try again.", "Не вдалося відкрити «Файли». Спробуйте ще раз.")
        }
    }

    private func accept(_ receipt: XtoolPickerReceipt) {
        clearCandidate()
        if receipt.url.pathExtension.lowercased() == "xip" {
            candidateAccess = receipt.takeAccess()
            candidate = receipt.url
            errorText = nil
        } else {
            errorText = receipt.url.lastPathComponent + " · " + tr("Поддерживаются только исходные архивы Xcode.xip.", "Only original Xcode.xip archives are supported.", "Підтримуються лише оригінальні архіви Xcode.xip.")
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
