import Combine
import Foundation

@MainActor
final class MegaCloudController: ObservableObject {
    static let shared = MegaCloudController()
    struct Account: Equatable {
        let email: String
        let name: String
        let spaceUsed: Int64
        let spaceTotal: Int64
    }

    @Published private(set) var account: Account?
    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published var statusText: String?
    struct BackupEntry: Codable, Identifiable {
        let id: String
        let profileID: UUID
        let kind: EngineKind
        let createdAt: Date
        let sessionCount: Int
        let projectCount: Int
    }
    @Published private(set) var backups: [BackupEntry] = []
    @Published private(set) var hasLoadedBackupIndex = false
    private let indexPath = "OpenedChat/backups-index.json"


    private let bridge = MegaWebBridge()
    private let legacyFileName = "opened-chat-memory.json"
    private let defaults = UserDefaults.standard
    private let emailKey = "mega.account.email"
    private var crypto: BackupCrypto?

    private let rootFolder = "OpenedChat"
    private let latestPath = "OpenedChat/latest.json"
    private let readmePath = "OpenedChat/README.txt"
    private var operation = 0
    private var activeStream: (backupID: String, generation: Int)?


    private struct Credentials {
        let email: String
        let password: String
    }

    /// Kept in memory only, so a WebView restart can silently sign in again
    /// without asking the user to retype the MEGA password.
    private var credentials: Credentials?
    private var needsRelogin = false
    private var treePrepared = false

    var rememberedEmail: String {
        KeychainStore.read("mega.account.email") ?? defaults.string(forKey: emailKey) ?? ""
    }

    func cancel() {
        operation &+= 1
        activeStream = nil
        needsRelogin = true
        bridge.cancelAll()
        isBusy = false
        statusText = nil
        errorMessage = "Операция с MEGA отменена."
    }

    private func noteSessionFailure(_ error: Error) {
        if let bridgeError = error as? MegaBridgeError, bridgeError.isSessionFailure {
            needsRelogin = true
        }
    }

    private func renewSessionIfNeeded() async throws {
        guard needsRelogin else { return }
        guard let credentials else {
            throw MegaBridgeError.message("Сессия MEGA истекла. Войдите в MEGA заново.")
        }

        _ = try await bridge.call(
            method: "login",
            arguments: [credentials.email, credentials.password, ""],
            timeout: 40
        )
        needsRelogin = false
        treePrepared = false
    }

    private func prepareTree() async throws {
        guard !treePrepared else { return }
        statusText = "Читаем файлы в MEGA…"
        _ = try await bridge.call(method: "prepare", timeout: 140)
        treePrepared = true
    }

    func login(email: String, password: String, secondFactorCode: String, refreshAfterLogin: Bool = true) async -> Bool {
        operation &+= 1
        let current = operation
        isBusy = true
        errorMessage = nil
        statusText = nil
        defer { isBusy = false }

        do {
            let result = try await bridge.call(
                method: "login",
                arguments: [email, password, secondFactorCode],
                timeout: 40
            )
            guard current == operation else { return false }

            let name = result["name"] as? String ?? ""

            // Account quota is nice to have, but the sign-in must not wait for
            // it: on large accounts MEGA can take many seconds to answer (or
            // never answer at all), and the previous code showed "Входим…"
            // until that request timed out. Show the account immediately and
            // refresh the quota in the background.
            if account?.email.caseInsensitiveCompare(email) != .orderedSame {
                backups = []
                hasLoadedBackupIndex = false
            }
            account = Account(
                email: email,
                name: name,
                spaceUsed: 0,
                spaceTotal: 0
            )
            crypto = BackupCrypto.derive(email: email, password: password)
            credentials = Credentials(
                email: email,
                password: password
            )
            needsRelogin = false
            treePrepared = false
            defaults.set(email, forKey: emailKey)
            KeychainStore.save(email, for: "mega.account.email")
            KeychainStore.save(password, for: "mega.account.password")

            if refreshAfterLogin {
                Task { [weak self] in
                    guard !AutomaticCloudBackup.shared.isRunning else { return }
                    await self?.refreshAccount()
                    guard !AutomaticCloudBackup.shared.isRunning else { return }
                    await self?.refreshBackups()
                }
            }

            return true
        } catch {
            if current == operation {
                noteSessionFailure(error)
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    /// Only called after the user enables automatic backup. A saved password
    /// can reopen their own MEGA account; never store, replay, or bypass 2FA.
    func ensureAutomaticSession() async -> Bool {
        if account != nil && !needsRelogin { return true }
        guard !isBusy, !Task.isCancelled,
              let email = KeychainStore.read("mega.account.email"), !email.isEmpty,
              let password = KeychainStore.read("mega.account.password"), !password.isEmpty else { return false }
        let success = await login(email: email, password: password, secondFactorCode: "", refreshAfterLogin: false)
        if !success && !Task.isCancelled {
            account = nil
            crypto = nil
            credentials = nil
        }
        return success
    }

    func logout() async {
        KeychainStore.delete("mega.account.password")
        _ = try? await bridge.call(method: "logout", timeout: 30)
        account = nil
        backups = []
        hasLoadedBackupIndex = false
        crypto = nil
        credentials = nil
        needsRelogin = false
        treePrepared = false
        statusText = nil
        errorMessage = nil
    }

    /// Stream large source files through bounded independently authenticated
    /// records. The backup is not discoverable until the encrypted manifest
    /// and index are published by upload(_:).
    func beginStream(backupID: String) async throws {
        guard UUID(uuidString: backupID) != nil, account != nil, crypto != nil, !isBusy else {
            throw GatewayError("MEGA is unavailable or another operation is running.")
        }
        operation &+= 1
        let generation = operation
        isBusy = true
        activeStream = (backupID, generation)
        errorMessage = nil
        do {
            try await renewSessionIfNeeded()
            try await prepareTree()
            guard activeStream?.generation == generation else { throw CancellationError() }
            statusText = nil
        } catch {
            endStream()
            noteSessionFailure(error)
            throw error
        }
    }

    func endStream() {
        guard activeStream != nil else { return }
        activeStream = nil
        isBusy = false
    }

    private func streamLocation(fileID: String, part: Int) throws -> (String, Data, Int) {
        guard let stream = activeStream, stream.generation == operation,
              UUID(uuidString: fileID) != nil, part >= 0 else { throw CancellationError() }
        let name = "part-\(part).enc"
        let path = "\(rootFolder)/backups/\(stream.backupID)/files/\(fileID)/\(name)"
        let prefix = Data((stream.backupID + ":" + fileID + ":" + name + "\n").utf8)
        return (path, prefix, stream.generation)
    }

    func uploadPart(fileID: String, part: Int, data: Data) async throws {
        try Task.checkCancellation()
        guard let crypto, !data.isEmpty, data.count <= 1024 * 1024 else { throw MemoryError.invalidFile }
        let (path, prefix, generation) = try streamLocation(fileID: fileID, part: part)
        var plaintext = prefix
        plaintext.append(data)
        let sealed = try crypto.seal(plaintext)
        do {
            _ = try await bridge.call(method: "savePath", arguments: [path, sealed], timeout: 150)
            guard activeStream?.generation == generation else { throw CancellationError() }
        } catch { noteSessionFailure(error); throw error }
    }

    func downloadPart(fileID: String, part: Int) async throws -> Data {
        try Task.checkCancellation()
        guard let crypto else { throw MemoryError.invalidFile }
        let (path, prefix, generation) = try streamLocation(fileID: fileID, part: part)
        do {
            guard let sealed = try await loadText(at: path), activeStream?.generation == generation else { throw MemoryError.invalidFile }
            let opened = try crypto.open(sealed)
            guard opened.starts(with: prefix), opened.count > prefix.count, opened.count - prefix.count <= 1024 * 1024 else { throw MemoryError.invalidFile }
            return Data(opened.dropFirst(prefix.count))
        } catch { noteSessionFailure(error); throw error }
    }

    func upload(_ bundle: MemoryBackupBundle) async -> Bool {
        guard account != nil else {
            errorMessage = "Сначала войдите в MEGA."
            return false
        }
        guard let crypto else {
            errorMessage = "Ключ шифрования не готов. Войдите в MEGA заново."
            return false
        }

        operation &+= 1
        let current = operation
        isBusy = true
        errorMessage = nil
        statusText = nil
        defer { isBusy = false }

        do {
            try await renewSessionIfNeeded()
            guard current == operation else { return false }

            try await prepareTree()
            guard current == operation else { return false }

            let backupRoot = "\(rootFolder)/backups/\(bundle.id)"
            let files = bundle.files.keys.sorted()

            let payload = try JSONSerialization.data(withJSONObject: bundle.files, options: [.sortedKeys])
            let info = try PortableServerBackup.info(bundle)
            // Encrypt independent bounded chunks. WebKit/MEGA never receives
            // a giant single string or an unencrypted file name list.
            let chunkSize = 2 * 1024 * 1024
            var chunks: [String] = []
            for offset in stride(from: 0, to: payload.count, by: chunkSize) {
                guard current == operation, !Task.isCancelled else { return false }
                let name = "part-" + String(chunks.count) + ".enc"
                var segment = Data((bundle.id + ":" + name + ":" + String(payload.count) + "\n").utf8)
                segment.append(payload.subdata(in: offset..<min(payload.count, offset + chunkSize)))
                let sealed = try crypto.seal(segment)
                statusText = "MEGA · \(min(payload.count, offset + chunkSize) * 100 / max(payload.count, 1))%"
                _ = try await bridge.call(method: "savePath", arguments: ["\(backupRoot)/\(name)", sealed], timeout: 150)
                chunks.append(name)
            }
            let manifest: [String: Any] = [
                "app": "OpenedChat", "format": "openedchat-backup", "version": 5,
                "formatVersion": 5, "backupID": bundle.id,
                "createdAt": ISO8601DateFormatter().string(from: bundle.createdAt),
                "encryption": "AES-256-GCM", "chunks": chunks,
                "sessionCount": bundle.sessionCount, "projectCount": bundle.projectCount,
                "fileCount": files.count, "omittedCount": info.omitted, "payloadBytes": payload.count
            ]
            guard current == operation else { return false }
            _ = try await bridge.call(method: "savePath", arguments: ["\(backupRoot)/manifest.json", Self.jsonString(manifest)], timeout: 60)
            guard current == operation else { return false }
            let existing = try await readIndex()
            guard current == operation, !Task.isCancelled else { return false }
            var next = existing
            next.append(.init(id: bundle.id, profileID: info.profileID, kind: info.kind, createdAt: bundle.createdAt,
                              sessionCount: bundle.sessionCount, projectCount: bundle.projectCount))
            let indexed = try JSONEncoder().encode(next)
            _ = try await bridge.call(method: "savePath", arguments: [indexPath, String(decoding: indexed, as: UTF8.self)], timeout: 60)
            guard current == operation else { return false }
            backups = next.sorted { $0.createdAt > $1.createdAt }
            hasLoadedBackupIndex = true

            let latest: [String: Any] = [
                "app": "OpenedChat",
                "version": 5,
                "backupID": bundle.id,
                "manifest": "\(backupRoot)/manifest.json"
            ]
            _ = try await bridge.call(
                method: "savePath",
                arguments: [latestPath, Self.jsonString(latest)],
                timeout: 60
            )
            guard current == operation else { return false }

            let readme = """
            Opened Chat — portable server backups
            API keys, tokens and server connection links are stored in Apple Keychain,
            not in new MEGA archives. Project files, folders, chat history and
            non-secret settings are encrypted with AES-256-GCM using the MEGA
            password. Credential files, caches, and suspected secrets are excluded.
            Each successful backup has its own manifest and authenticated file chunks.
            Files are streamed without a per-file or whole-backup size limit.
            The index is updated only after every referenced file has uploaded.
            Prior backup formats remain readable; older archives may contain secrets.
            """
            _ = try await bridge.call(
                method: "savePath",
                arguments: [readmePath, readme],
                timeout: 60
            )
            guard current == operation else { return false }

            await refreshAccount()
            guard current == operation else { return false }
            statusText = "Сохранено в MEGA: \(bundle.sessionCount) чатов, \(files.count) файлов, всё зашифровано"
            return true
        } catch {
            if current == operation {
                noteSessionFailure(error)
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    private func readIndex() async throws -> [BackupEntry] {
        guard let text = try await loadText(at: indexPath) else { return [] }
        return try JSONDecoder().decode([BackupEntry].self, from: Data(text.utf8))
    }

    func refreshBackups() async {
        guard account != nil, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let current = operation
        let email = account?.email
        do {
            try await renewSessionIfNeeded()
            try await prepareTree()
            let entries = try await readIndex().sorted { $0.createdAt > $1.createdAt }
            guard current == operation, email == account?.email else { return }
            backups = entries
            hasLoadedBackupIndex = true
        } catch {
            if current == operation, email == account?.email { errorMessage = error.localizedDescription }
        }
    }

    func downloadBundle(backupID selectedID: String? = nil) async -> MemoryBackupBundle? {
        guard account != nil else {
            errorMessage = "Сначала войдите в MEGA."
            return nil
        }
        guard let crypto else {
            errorMessage = "Ключ шифрования не готов. Войдите в MEGA заново."
            return nil
        }

        operation &+= 1
        let current = operation
        isBusy = true
        errorMessage = nil
        statusText = nil
        defer { isBusy = false }

        do {
            try await renewSessionIfNeeded()
            guard current == operation else { return nil }

            try await prepareTree()
            guard current == operation else { return nil }

            let backupID: String, manifestPath: String
            if let selectedID {
                guard UUID(uuidString: selectedID) != nil else { throw MemoryError.invalidFile }
                backupID = selectedID
                manifestPath = "\(rootFolder)/backups/\(selectedID)/manifest.json"
            } else {
                guard let latestText = try await loadText(at: latestPath),
                      let latest = try? JSONSerialization.jsonObject(with: Data(latestText.utf8)) as? CodexJSON,
                      let id = latest["backupID"] as? String, !id.contains("/"), !id.contains(".."),
                      let path = latest["manifest"] as? String,
                      path == "\(rootFolder)/backups/\(id)/manifest.json" else { return try await downloadLegacy() }
                backupID = id
                manifestPath = path
            }
            guard current == operation else { return nil }

            guard let manifestText = try await loadText(at: manifestPath),
                  let manifestData = manifestText.data(using: .utf8),
                  let manifest = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any] else {
                errorMessage = "В MEGA не найден manifest резервной копии."
                return nil
            }

            let backupRoot = "\(rootFolder)/backups/\(backupID)"
            let relativeFiles = manifest["files"] as? [String] ?? []
            var files: [String: String] = [:]

            if let chunks = manifest["chunks"] as? [String] {
                let partSize = 2 * 1024 * 1024
                guard !chunks.isEmpty,
                      chunks.enumerated().allSatisfy({ $0.element == "part-" + String($0.offset) + ".enc" }),
                      let expected = manifest["payloadBytes"] as? Int, expected > 0,
                      chunks.count == expected / partSize + (expected % partSize == 0 ? 0 : 1) else { throw MemoryError.invalidFile }
                var data = Data()
                for name in chunks {
                    guard current == operation, !Task.isCancelled else { return nil }
                    guard let sealed = try await loadText(at: "\(backupRoot)/\(name)") else { throw MemoryError.invalidFile }
                    let segment = try crypto.open(sealed)
                    let prefix = Data((backupID + ":" + name + ":" + String(expected) + "\n").utf8)
                    guard segment.starts(with: prefix) else { throw MemoryError.invalidFile }
                    data.append(segment.dropFirst(prefix.count))
                    guard data.count <= expected else { throw MemoryError.invalidFile }
                }
                guard data.count == expected, let decoded = try JSONSerialization.jsonObject(with: data) as? [String: String] else { throw MemoryError.invalidFile }
                files = decoded
            } else if let bundleName = manifest["bundle"] as? String {
                guard let sealed = try await loadText(at: "\(backupRoot)/\(bundleName)") else {
                    errorMessage = "В MEGA не найден зашифрованный архив резервной копии."
                    return nil
                }
                guard current == operation else { return nil }

                let data = try crypto.open(sealed)
                guard let decoded = try JSONSerialization.jsonObject(with: data) as? [String: String] else {
                    throw MegaBridgeError.message("В MEGA повреждён архив резервной копии.")
                }
                files = decoded
            } else {
                guard !relativeFiles.isEmpty else {
                    errorMessage = "В MEGA не найден manifest резервной копии."
                    return nil
                }
                let encryptedPaths = relativeFiles.map { "\(backupRoot)/\($0).enc" }
                let loaded = try await bridge.call(
                    method: "loadPaths",
                    arguments: [encryptedPaths],
                    timeout: 180
                )
                guard current == operation else { return nil }
                guard let rawFiles = loaded["files"] as? [String: Any] else {
                    errorMessage = "MEGA не вернула файлы резервной копии."
                    return nil
                }

                for relative in relativeFiles {
                    let encryptedPath = "\(backupRoot)/\(relative).enc"
                    guard let base64 = rawFiles[encryptedPath] as? String else {
                        throw BackupCryptoError.decryptionFailed
                    }
                    files[relative] = try crypto.openText(base64)
                }
            }

            let createdAt = (manifest["createdAt"] as? String)
                .flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
            let sessionCount = (manifest["sessionCount"] as? NSNumber)?.intValue
                ?? files.keys.filter { $0.hasPrefix("chats/") }.count
            let projectCount = (manifest["projectCount"] as? NSNumber)?.intValue ?? 0

            await refreshAccount()
            guard current == operation else { return nil }
            statusText = "Загружено из MEGA: \(sessionCount) чатов, \(files.count) файлов"
            return MemoryBackupBundle(
                id: backupID,
                createdAt: createdAt,
                files: files,
                sessionCount: sessionCount,
                projectCount: projectCount
            )
        } catch {
            if current == operation {
                noteSessionFailure(error)
                errorMessage = error.localizedDescription
            }
            return nil
        }
    }

    private func downloadLegacy() async throws -> MemoryBackupBundle? {
        guard let result = try? await bridge.call(
            method: "load",
            arguments: [legacyFileName],
            timeout: 120
        ),
              let text = result["text"] as? String else {
            errorMessage = "В MEGA нет резервной копии Opened chat."
            return nil
        }
        await refreshAccount()
        statusText = "Загружена старая копия без шифрования — она будет импортирована."
        return MemoryBackupBundle(
            id: "legacy",
            createdAt: Date(),
            files: ["legacy-memory.json": text],
            sessionCount: 0,
            projectCount: 0
        )
    }

    private func loadText(at path: String) async throws -> String? {
        let result = try await bridge.call(method: "loadPath", arguments: [path], timeout: 150)
        if result["missing"] as? Bool == true { return nil }
        guard let text = result["text"] as? String else { throw MemoryError.invalidFile }
        return text
    }

    private func refreshAccount() async {
        guard let account else { return }
        if let result = try? await bridge.call(method: "account", arguments: [], timeout: 30),
           let spaceUsed = result["spaceUsed"] as? NSNumber,
           let spaceTotal = result["spaceTotal"] as? NSNumber {
            self.account = Account(
                email: account.email,
                name: account.name,
                spaceUsed: spaceUsed.int64Value,
                spaceTotal: spaceTotal.int64Value
            )
        }
    }

    private static func jsonString(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}
