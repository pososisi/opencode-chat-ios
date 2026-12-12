import Combine
import Foundation

@MainActor
final class MegaCloudController: ObservableObject {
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

    private let bridge = MegaWebBridge()
    private let legacyFileName = "opened-chat-memory.json"
    private let defaults = UserDefaults.standard
    private let emailKey = "mega.account.email"
    private var crypto: BackupCrypto?

    private let rootFolder = "OpenedChat"
    private let latestPath = "OpenedChat/latest.json"
    private let readmePath = "OpenedChat/README.txt"
    private var operation = 0

    private struct Credentials {
        let email: String
        let password: String
        let secondFactor: String
    }

    /// Kept in memory only, so a WebView restart can silently sign in again
    /// without asking the user to retype the MEGA password.
    private var credentials: Credentials?
    private var needsRelogin = false
    private var treePrepared = false

    var rememberedEmail: String {
        defaults.string(forKey: emailKey) ?? ""
    }

    func cancel() {
        operation &+= 1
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
            arguments: [credentials.email, credentials.password, credentials.secondFactor],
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

    func login(email: String, password: String, secondFactorCode: String) async -> Bool {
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
            guard current == operation else { return false }

            // Account quota is nice to have, but the sign-in must not wait for
            // it: on large accounts MEGA can take many seconds to answer (or
            // never answer at all), and the previous code showed "Входим…"
            // until that request timed out. Show the account immediately and
            // refresh the quota in the background.
            account = Account(
                email: email,
                name: name,
                spaceUsed: 0,
                spaceTotal: 0
            )
            crypto = BackupCrypto.derive(email: email, password: password)
            credentials = Credentials(
                email: email,
                password: password,
                secondFactor: secondFactorCode
            )
            needsRelogin = false
            treePrepared = false
            defaults.set(email, forKey: emailKey)

            Task { [weak self] in
                await self?.refreshAccount()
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

    func logout() async {
        _ = try? await bridge.call(method: "logout", timeout: 30)
        account = nil
        crypto = nil
        credentials = nil
        needsRelogin = false
        treePrepared = false
        statusText = nil
        errorMessage = nil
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

            // One encrypted archive is much faster and more reliable than a
            // separate MEGA upload for every chat. It also means a single
            // timeout instead of a queue that can stall on the first file.
            statusText = "Шифруем \(files.count) файлов в один архив…"
            let payload = try JSONSerialization.data(
                withJSONObject: bundle.files,
                options: [.sortedKeys]
            )
            let sealed = try crypto.seal(payload)
            guard current == operation else { return false }

            statusText = "Отправляем архив в MEGA…"
            _ = try await bridge.call(
                method: "savePath",
                arguments: ["\(backupRoot)/bundle.enc", sealed],
                timeout: 150
            )
            guard current == operation else { return false }

            statusText = "Записываем manifest и указатель на копию…"
            let manifest: [String: Any] = [
                "app": "OpenedChat",
                "format": "openedchat-backup",
                "version": 3,
                "formatVersion": 3,
                "bundle": "bundle.enc",
                "backupID": bundle.id,
                "createdAt": ISO8601DateFormatter().string(from: bundle.createdAt),
                "encryption": "AES-256-GCM",
                "keyDerivation": "HKDF-SHA256 from MEGA password",
                "sessionCount": bundle.sessionCount,
                "projectCount": bundle.projectCount,
                "fileCount": files.count,
                "files": files
            ]
            _ = try await bridge.call(
                method: "savePath",
                arguments: ["\(backupRoot)/manifest.json", Self.jsonString(manifest)],
                timeout: 60
            )
            guard current == operation else { return false }

            let latest: [String: Any] = [
                "app": "OpenedChat",
                "version": 3,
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
            Opened chat — резервная копия

            Здесь лежат все данные приложения: чаты, настройки, привязки проектов,
            GitHub token/label/репозитории и Codemagic token/App ID/workflow/ветки.
            Ссылки на сборки Codemagic тоже сохраняются.

            Структура:
              OpenedChat/latest.json              — указатель на последнюю копию (открытый)
              OpenedChat/backups/<id>/manifest.json — список файлов (открытый)
              OpenedChat/backups/<id>/bundle.enc   — один зашифрованный архив всех данных

            bundle.enc зашифрован AES-256-GCM. Ключ выводится из пароля MEGA
            через HKDF-SHA256 и не хранится в облаке. Без того же пароля MEGA
            расшифровать копию нельзя. manifest.json и latest.json не содержат
            текстов чатов или токенов и остаются открытыми для навигации.

            Старые копии с отдельными .enc-файлами по-прежнему читаются.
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

    func downloadBundle() async -> MemoryBackupBundle? {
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

            guard let latestText = try await loadText(at: latestPath),
                  let latestData = latestText.data(using: .utf8),
                  let latest = try? JSONSerialization.jsonObject(with: latestData) as? [String: Any],
                  let backupID = latest["backupID"] as? String,
                  let manifestPath = latest["manifest"] as? String else {
                return try await downloadLegacy()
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

            if let bundleName = manifest["bundle"] as? String {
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
        do {
            let result = try await bridge.call(
                method: "loadPath",
                arguments: [path],
                timeout: 150
            )
            return result["text"] as? String
        } catch let error as MegaBridgeError {
            switch error {
            case .timeout, .cancelled, .unavailable:
                throw error
            case .message:
                return nil
            }
        } catch {
            return nil
        }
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
