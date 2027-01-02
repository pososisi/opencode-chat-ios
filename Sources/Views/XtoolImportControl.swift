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
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var coordinator = XtoolImportCoordinator.shared
    @State private var choosing = false
    @State private var preferBackground = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openedPullRefreshRevision) private var pullRefreshRevision
    @State private var localFolderExpanded = false
    @State private var localArchives: [URL] = []
    @State private var localFolderError: String?
    @State private var candidate: URL?
    @State private var candidateAccess = false
    @State private var candidateScope: String?
    @State private var pickerScope: String?
    @State private var deliveredCompletion: String?
    @State private var errorText: String?

    private func tr(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private func importError(_ message: String) -> String {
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
        case "Server import expired. Choose the archive again.":
            return tr("Импорт на сервере истёк. Выберите архив снова.", "Server import expired. Choose the archive again.", "Імпорт на сервері завершився за терміном. Виберіть архів знову.")
        case "Install Swift and xtool first.", "Install Swift and xtool first":
            return tr("Сначала установите Swift и xtool.", "Install Swift and xtool first.", "Спочатку встановіть Swift та xtool.")
        case "Not enough free space on the iPhone to stage the XIP.":
            return tr("На iPhone недостаточно свободного места для временной копии XIP.", "The iPhone has insufficient free space for a temporary XIP copy.", "На iPhone недостатньо вільного місця для тимчасової копії XIP.")
        case "Not enough disk space for Xcode import":
            return tr("На сервере недостаточно места для Xcode.", "Not enough server disk space for Xcode.", "На сервері недостатньо місця для Xcode.")
        default: return L10n.diagnostic(message)
        }
    }
    private var xipContentType: UTType {
        UTType(filenameExtension: "xip") ?? UTType(importedAs: "com.apple.xip-archive", conformingTo: .archive)
    }

    private var legacyServer: Bool {
        if case .codex(let api) = host { return !api.supportsResumableXtoolImport }
        return false
    }
    private var supportsModeChoice: Bool {
        if case .codex(let api) = host { return api.supportsSystemXtoolBackgroundImport }
        return false
    }
    @ViewBuilder private var transferModePicker: some View {
        if supportsModeChoice {
            Picker(tr("Режим загрузки", "Upload mode", "Режим завантаження"), selection: $preferBackground) {
                Text(verbatim: tr("В приложении", "In app", "У застосунку")).tag(false)
                Text(verbatim: tr("В фоне", "Background", "У фоні")).tag(true)
            }.pickerStyle(.segmented)
            Text(verbatim: preferBackground
                ? tr("Можно свернуть приложение.", "You can leave the app.", "Можна згорнути застосунок.")
                : tr("Прямая передача. Не закрывайте приложение.", "Direct transfer. Keep the app open.", "Пряма передача. Не закривайте застосунок."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
    private var resumeTitle: String {
        if snapshot?.restartsFromZero == true || (snapshot?.restartsFromZero == nil && legacyServer) {
            return tr("Начать заново", "Restart upload", "Почати заново")
        }
        return tr("Продолжить импорт", "Resume import", "Продовжити імпорт")
    }

    private var unsupported: Bool {
        if case .codex(let api) = host { return !api.supportsXtoolImport }
        return false
    }

    private var importScope: String { coordinator.scope(host: host, store: store) }
    private var snapshot: XtoolImportCoordinator.Snapshot? { coordinator.snapshot(for: importScope) }
    private var completionKey: String? {
        guard let snapshot, snapshot.phase == .finished else { return nil }
        return importScope + "|" + snapshot.revision.uuidString
    }
    private var activeTransfer: Bool {
        guard let snapshot else { return false }
        return snapshot.isBusy || snapshot.phase == .paused || (snapshot.phase == .failed && snapshot.canResume)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let snapshot, activeTransfer {
                Button(role: .cancel) { coordinator.cancel(scope: importScope) } label: {
                    Label(tr("Отменить импорт", "Cancel import", "Скасувати імпорт"), systemImage: "xmark.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.nativeStretchActionButton(prominent: false)
                Text(verbatim: snapshot.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                if snapshot.totalBytes > 0 {
                    ProgressView(value: Double(min(snapshot.completedBytes, snapshot.totalBytes)), total: Double(snapshot.totalBytes))
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: snapshot.completedBytes, countStyle: .file) +
                         " / " + ByteCountFormatter.string(fromByteCount: snapshot.totalBytes, countStyle: .file))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                } else if snapshot.phase == .preparing || snapshot.phase == .uploading {
                    ProgressView().controlSize(.small)
                }
                Text(verbatim: phaseTitle(snapshot.phase)).font(.caption.weight(.medium))
                if snapshot.phase == .uploading, let speed = snapshot.bytesPerSecond, speed.isFinite, speed >= 0 {
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(min(speed, Double(Int64.max / 2))), countStyle: .file) + tr("/с", "/s", "/с"))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if let detail = snapshot.detail, !detail.isEmpty {
                    Text(verbatim: L10n.diagnostic(detail)).font(.caption2).foregroundStyle(.secondary)
                }
                if snapshot.phase == .paused || snapshot.phase == .failed {
                    if snapshot.canResume {
                        if snapshot.systemBackground != nil { transferModePicker }
                        Button { coordinator.resume(scope: importScope, host: host, store: store,
                                                    preferBackground: snapshot.systemBackground == nil || !supportsModeChoice ? nil : preferBackground) } label: {
                            Label(resumeTitle, systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }.nativeStretchActionButton().tint(AppTheme.accent).disabled(disabled || unsupported)
                    } else {
                        Text(verbatim: tr("Исходный архив недоступен. Отмените импорт и выберите файл снова.", "The source archive is unavailable. Cancel and choose the file again.", "Початковий архів недоступний. Скасуйте імпорт і виберіть файл знову."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if snapshot.phase == .uploading, snapshot.systemBackground != nil {
                    Button { coordinator.pause(scope: importScope) } label: {
                        Label(tr("Приостановить", "Pause upload", "Призупинити"), systemImage: "pause.circle")
                            .frame(maxWidth: .infinity)
                    }.nativeStretchActionButton(prominent: false)
                }
            } else if let candidate {
                // Present confirmation inline, not as another alert during the
                // document picker's dismissal. Nested sheets/alerts in chat cards
                // can otherwise swallow the confirmation on iOS.
                Button { start() } label: {
                    Label(tr("Подтвердить импорт", "Confirm import", "Підтвердити імпорт"), systemImage: "arrow.up.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.nativeStretchActionButton().tint(AppTheme.accent).disabled(disabled || unsupported)
                Text(verbatim: candidate.lastPathComponent)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(verbatim: tr("Архив будет загружен в Downloads выбранного сервера. Существующие архивы не заменяются. Импорт можно продолжить позже. SDK устанавливается отдельно.",
                                   "The archive will be uploaded to Downloads on the selected server. Existing archives are not replaced. You can resume the upload later. SDK installation is separate.",
                                   "Архів буде завантажено до Downloads обраного сервера. Наявні архіви не замінюються. Імпорт можна продовжити пізніше. SDK встановлюється окремо."))
                    .font(.caption).foregroundStyle(.secondary)
                transferModePicker
                Button(role: .cancel) { clearCandidate() } label: {
                    Label(tr("Выбрать другой файл", "Choose a different file", "Обрати інший файл"), systemImage: "xmark.circle")
                        .frame(maxWidth: .infinity)
                }.nativeStretchActionButton(prominent: false)
            } else {
                Button {
                    openPicker()
                } label: {
                    Label(tr("Импортировать XIP", "Import XIP", "Імпортувати XIP"), systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.nativeStretchActionButton().tint(AppTheme.accent).disabled(disabled || unsupported || choosing || coordinator.hasOtherTransfer(scope: importScope))
                if let snapshot {
                    Text(verbatim: phaseTitle(snapshot.phase)).font(.caption).foregroundStyle(.secondary)
                }
                if coordinator.hasOtherTransfer(scope: importScope) {
                    Text(verbatim: tr("Завершается текущая операция на другом сервере.", "Finishing the current operation on another server.", "Завершується поточна операція на іншому сервері."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                DisclosureGroup(tr("Если «Файлы» зависают", "If Files gets stuck", "Якщо «Файли» зависають"), isExpanded: $localFolderExpanded) {
                    Text(verbatim: tr("Если «Файлы» не открывают архив, переместите только XIP в «На iPhone → Opened chat → Xcode» и выберите его здесь.",
                                      "If Files cannot open the archive, move just the XIP to On My iPhone → Opened chat → Xcode and select it here.",
                                      "Якщо «Файли» не відкривають архів, перемістіть лише XIP до «На iPhone → Opened chat → Xcode» та виберіть його тут."))
                        .font(.caption2).foregroundStyle(.secondary)
                    ForEach(localArchives, id: \.self) { url in
                        Button { accept(XtoolPickerReceipt(url: url)) } label: {
                            Label(url.lastPathComponent, systemImage: "doc.zipper")
                        }.disabled(disabled || unsupported || choosing || coordinator.hasOtherTransfer(scope: importScope))
                    }
                    if let localFolderError { Text(verbatim: localFolderError).font(.caption2).foregroundStyle(.secondary) }
                }
                .font(.subheadline)
                if unsupported {
                    Text(verbatim: tr("Для импорта файла обновите сервер.", "Update the server to import files.", "Для імпорту файлу оновіть сервер."))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let message = errorText ?? snapshot?.error {
                Text(verbatim: importError(message)).font(.caption).foregroundStyle(AppTheme.danger).textSelection(.enabled)
            }
        }
        .sheet(isPresented: $choosing) {
            // Use the exact Files picker and import-as-copy mode that works in
            // the OpenCode composer. Keep the filter XIP-only and accept one.
            DocumentPicker(allowsMultipleSelection: true, contentTypes: [xipContentType], asCopy: true) { urls in
                guard pickerScope == importScope, !activeTransfer else { choosing = false; return }
                if urls.count == 1, let url = urls.first {
                    accept(XtoolPickerReceipt(url: url))
                } else if !urls.isEmpty {
                    errorText = tr("Выберите только один архив XIP.", "Select only one XIP archive.", "Оберіть лише один архів XIP.")
                }
                choosing = false
            }
            .ignoresSafeArea()
        }
        .onAppear { coordinator.reconnect(host: host, store: store); refreshLocalArchives(); deliverCompletion() }
        .onChange(of: completionKey) { _ in deliverCompletion() }
        .onChange(of: pullRefreshRevision) { _ in refreshLocalArchives() }
        .onChange(of: localFolderExpanded) { shown in if shown { refreshLocalArchives() } }
        .onChange(of: activeTransfer) { active in if active { clearCandidate(); choosing = false } }
        .onChange(of: importScope) { _ in
            coordinator.reconnect(host: host, store: store)
            clearCandidate(); errorText = nil; pickerScope = nil; choosing = false; preferBackground = false
            deliverCompletion()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshLocalArchives(); deliverCompletion() }
        }
        .onDisappear { if !choosing { clearCandidate() } }
    }

    private func refreshLocalArchives() {
        do { localArchives = try XtoolLocalArchives.list(); localFolderError = nil }
        catch { localArchives = []; localFolderError = L10n.error(error) }
    }

    private func openPicker() {
        guard !choosing, !activeTransfer, !disabled, !unsupported, !coordinator.hasOtherTransfer(scope: importScope) else { return }
        errorText = nil
        pickerScope = importScope
        choosing = true
    }

    private func accept(_ receipt: XtoolPickerReceipt) {
        guard !activeTransfer, !disabled, !unsupported else { return }
        clearCandidate()
        if receipt.url.pathExtension.lowercased() == "xip" {
            candidateAccess = receipt.takeAccess()
            candidate = receipt.url
            candidateScope = importScope
            errorText = nil
        } else {
            errorText = receipt.url.lastPathComponent + " · " + tr("Поддерживаются только исходные архивы Xcode.xip.", "Only original Xcode.xip archives are supported.", "Підтримуються лише оригінальні архіви Xcode.xip.")
        }
    }

    private func clearCandidate() {
        if candidateAccess { candidate?.stopAccessingSecurityScopedResource() }
        candidateAccess = false
        candidate = nil
        candidateScope = nil
    }

    private func start() {
        guard let candidate, candidateScope == importScope, !activeTransfer, !disabled, !unsupported else { return }
        let access = candidateAccess
        self.candidate = nil; candidateAccess = false; candidateScope = nil; errorText = nil
        if !coordinator.start(host: host, store: store, url: candidate, alreadyAccessing: access, preferBackground: preferBackground) {
            if access { candidate.stopAccessingSecurityScopedResource() }
            errorText = tr("Импорт недоступен. Проверьте активный сервер и повторите.", "Import unavailable. Check the active server and retry.", "Імпорт недоступний. Перевірте активний сервер і повторіть.")
        }
    }

    private func deliverCompletion() {
        guard let receipt = completionKey, deliveredCompletion != receipt else { return }
        deliveredCompletion = receipt
        onImported()
    }

    private func phaseTitle(_ phase: XtoolImportCoordinator.Phase) -> String {
        switch phase {
        case .preparing: return tr("Подготавливаем архив (при необходимости из iCloud)…", "Preparing archive (downloading from iCloud if needed)…", "Готуємо архів (за потреби з iCloud)…")
        case .uploading: return tr("Загрузка XIP на сервер…", "Uploading XIP to the server…", "Завантаження XIP на сервер…")
        case .paused: return tr("Импорт приостановлен. Продолжите после восстановления подключения.", "Import paused. Resume when the connection returns.", "Імпорт призупинено. Продовжте після відновлення з’єднання.")
        case .finished: return tr("Архив импортирован", "Archive imported", "Архів імпортовано")
        case .failed: return tr("Не удалось завершить импорт", "Could not finish import", "Не вдалося завершити імпорт")
        case .cancelled: return tr("Импорт отменён", "Import cancelled", "Імпорт скасовано")
        }
    }
}
