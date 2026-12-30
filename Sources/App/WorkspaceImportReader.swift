import Foundation
import CryptoKit
import Darwin

enum WorkspaceImportError: LocalizedError {
    case invalidName, invalidFile, fileTooLarge, changed, unconfirmed, updateRequired
    var errorDescription: String? {
        switch self {
        case .invalidName: return CatalogLanguage.text("Недопустимое имя файла.", "Invalid filename.", "Неприпустиме ім’я файлу.")
        case .invalidFile: return CatalogLanguage.text("Выберите обычный файл в приложении «Файлы».", "Select a regular file in Files.", "Оберіть звичайний файл у застосунку «Файли».")
        case .fileTooLarge: return CatalogLanguage.text("Максимальный размер файла — 512 МБ.", "Maximum file size is 512 MB.", "Максимальний розмір файлу — 512 МБ.")
        case .changed: return CatalogLanguage.text("Файл изменился при импорте. Повторите выбор.", "File changed during import. Select it again.", "Файл змінився під час імпорту. Виберіть його знову.")
        case .updateRequired: return CatalogLanguage.text("Обновите сервер Opened Chat для импорта файлов.", "Update the Opened Chat server to import files.", "Оновіть сервер Opened Chat для імпорту файлів.")
        case .unconfirmed: return CatalogLanguage.text("Сервер не подтвердил импорт. Проверьте папку перед повтором.", "Server did not confirm import. Check the folder before retrying.", "Сервер не підтвердив імпорт. Перевірте папку перед повтором.")
        }
    }
}

struct WorkspaceImportLimits {
    static let maxBytes: Int64 = 512 * 1024 * 1024
    static let chunkBytes = 1024 * 1024
    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 240
        && !name.lowercased().hasPrefix(".opened-import-")
        && !name.unicodeScalars.contains { $0 == "/" || $0 == "\\" || $0.value < 32 || $0.value == 127 }
    }
}

private final class WorkspaceImportCoordination: @unchecked Sendable {
    let coordinator = NSFileCoordinator(filePresenter: nil)
    func cancel() { coordinator.cancel() }
}

/// A foreground-only stream: the security scope and descriptor stay open
/// until completion/cancellation. Read bounded chunks on this actor, never
/// materialize the entire source as Data on the UI actor.
actor WorkspaceImportReader {
    let url: URL
    private var file: FileHandle?
    private var access = false
    private var size: Int64 = 0
    private var offset: Int64 = 0
    private var hash = SHA256()
    private var identity: [Int64]?

    private func fileIdentity(_ handle: FileHandle) throws -> [Int64] {
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { throw WorkspaceImportError.invalidFile }
        return [Int64(info.st_dev), Int64(bitPattern: UInt64(info.st_ino)), Int64(info.st_size),
                Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec),
                Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)]
    }

    init(_ url: URL) { self.url = url }

    func prepare() async throws -> Int64 {
        guard WorkspaceImportLimits.validName(url.lastPathComponent) else { throw WorkspaceImportError.invalidName }
        access = url.startAccessingSecurityScopedResource()
        let context = WorkspaceImportCoordination()
        var coordinationError: NSError?
        var opened: Result<(FileHandle, Int64), Error>?
        await withTaskCancellationHandler(operation: {
            context.coordinator.coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinationError) { readable in
                opened = Result {
                    let info = try readable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                    guard info.isRegularFile == true, info.isSymbolicLink != true,
                          let size = info.fileSize, size >= 0 else { throw WorkspaceImportError.invalidFile }
                    guard Int64(size) <= WorkspaceImportLimits.maxBytes else { throw WorkspaceImportError.fileTooLarge }
                    return (try FileHandle(forReadingFrom: readable), Int64(size))
                }
            }
        }, onCancel: { context.cancel() })
        if let coordinationError {
            if let opened, case .success(let value) = opened { try? value.0.close() }
            throw coordinationError
        }
        guard let opened else { throw WorkspaceImportError.invalidFile }
        let result = try opened.get()
        file = result.0
        size = result.1
        identity = try fileIdentity(result.0)
        guard identity?[2] == size else { throw WorkspaceImportError.changed }
        try Task.checkCancellation()
        return size
    }

    func next() throws -> Data {
        try Task.checkCancellation()
        guard let file else { throw WorkspaceImportError.invalidFile }
        let count = Int(min(size - offset, Int64(WorkspaceImportLimits.chunkBytes)))
        guard count > 0 else { return Data() }
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            try Task.checkCancellation()
            guard let bytes = try file.read(upToCount: count - result.count), !bytes.isEmpty else { throw WorkspaceImportError.changed }
            result.append(bytes)
        }
        offset += Int64(result.count)
        hash.update(data: result)
        return result
    }

    func digest() throws -> String {
        try Task.checkCancellation()
        guard let file, let identity, offset == size, (try file.read(upToCount: 1) ?? Data()).isEmpty,
              try fileIdentity(file) == identity else { throw WorkspaceImportError.changed }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func close() {
        try? file?.close()
        file = nil
        if access { url.stopAccessingSecurityScopedResource(); access = false }
    }
}

typealias WorkspaceImportTransfer = (String, WorkspaceImportReader, Int64, @escaping @MainActor (Int64) -> Void) async throws -> Void
