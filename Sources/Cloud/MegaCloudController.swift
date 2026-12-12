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

    var rememberedEmail: String {
        defaults.string(forKey: emailKey) ?? ""
    }

    func login(email: String, password: String, secondFactorCode: String) async -> Bool {
        isBusy = true
        errorMessage = nil
        statusText = nil
        defer { isBusy = false }

        do {
            let result = try await bridge.call(
                method: "login",
                arguments: [email, password, secondFactorCode]
            )

            let name = result["name"] as? String ?? ""
            let spaceUsed = (result["spaceUsed"] as? NSNumber)?.int64Value ?? 0
            let spaceTotal = (result["spaceTotal"] as? NSNumber)?.int64Value ?? 0

            account = Account(
                email: email,
                name: name,
                spaceUsed: spaceUsed,
                spaceTotal: spaceTotal
            )
            crypto = BackupCrypto.derive(email: email, password: password)
            defaults.set(email, forKey: emailKey)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func logout() async {
        _ = try? await bridge.call(method: "logout")
        account = nil
        crypto = nil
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

        isBusy = true
        errorMessage = nil
        statusText = nil
        defer { isBusy = false }

        do {
            let backupRoot = "\(rootFolder)/backups/\(bundle.id)"
            let entries = bundle.files.sorted { $0.key < $1.key }
            let total = entries.count

            for (index, entry) in entries.enumerated() {
                statusText = "Шифруем и загружаем \(index + 1) из \(total): \(entry.key)"
                let sealed = try crypto.seal(entry.value)
                _ = try await bridge.call(
                    method: "savePath",
                    arguments: ["\(backupRoot)/\(entry.key).enc", sealed]
                )
            }

            statusText = "Записываем manifest и указатель на копию…"
            let files = bundle.files.keys.sorted()
            let manifest: [String: Any] = [
                "app": "OpenedChat",
                "format": "openedchat-backup",
                "version": 2,
                "backupID": bundle.id,
                "createdAt": ISO8601DateFormatter().string(from: bundle.createdAt),
                "encryption": "AES-256-GCM",
                "keyDerivation": "HKDF-SHA256 from MEGA password",
                "sessionCount": bundle.sessionCount,
                "projectCount": bundle.projectCount,
                "fileCount": files.count,
                "files": files
            ]
            let manifestText = Self.jsonString(manifest)
            _ = try await bridge.call(
                method: "savePath",
                arguments: ["\(backupRoot)/manifest.json", manifestText]
            )

            let latest: [String: Any] = [
                "app": "OpenedChat",
                "version": 2,
                "backupID": bundle.id,
                "manifest": "\(backupRoot)/manifest.json"
            ]
            _ = try await bridge.call(
                method: "savePath",
                arguments: [latestPath, Self.jsonString(latest)]
            )

            let readme = """
            Opened chat — резервная копия

            Здесь лежат все данные приложения: чаты, настройки, привязки проектов,
            GitHub token/label/репозитории и Codemagic token/App ID/workflow/ветки.
            Ссылки на сборки Codemagic тоже сохраняются.

            Структура:
              OpenedChat/latest.json              — указатель на последнюю копию (открытый)
              OpenedChat/backups/<id>/manifest.json — список файлов (открытый)
              OpenedChat/backups/<id>/chats/...    — зашифрованные чаты
              OpenedChat/backups/<id>/github.json.enc
              OpenedChat/backups/<id>/codemagic.json.enc
              OpenedChat/backups/<id>/settings.json.enc

            Все файлы с данными зашифрованы AES-256-GCM. Ключ выводится из пароля
            MEGA через HKDF-SHA256 и не хранится в облаке. Без того же пароля MEGA
            расшифровать копию нельзя. manifest.json и latest.json не содержат
            текстов чатов или токенов и остаются открытыми для навигации.
            """
            _ = try await bridge.call(method: "savePath", arguments: [readmePath, readme])

            await refreshAccount()
            statusText = "Сохранено в MEGA: \(bundle.sessionCount) чатов, \(files.count) файлов, всё зашифровано"
            return true
        } catch {
            errorMessage = error.localizedDescription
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

        isBusy = true
        errorMessage = nil
        statusText = nil
        defer { isBusy = false }

        do {
            guard let latestText = try await loadText(at: latestPath),
                  let latestData = latestText.data(using: .utf8),
                  let latest = try? JSONSerialization.jsonObject(with: latestData) as? [String: Any],
                  let backupID = latest["backupID"] as? String,
                  let manifestPath = latest["manifest"] as? String else {
                return try await downloadLegacy()
            }

            guard let manifestText = try await loadText(at: manifestPath),
                  let manifestData = manifestText.data(using: .utf8),
                  let manifest = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
                  let relativeFiles = manifest["files"] as? [String] else {
                errorMessage = "В MEGA не найден manifest резервной копии."
                return nil
            }

            let backupRoot = "\(rootFolder)/backups/\(backupID)"
            let encryptedPaths = relativeFiles.map { "\(backupRoot)/\($0).enc" }
            let loaded = try await bridge.call(method: "loadPaths", arguments: [encryptedPaths])
            guard let rawFiles = loaded["files"] as? [String: Any] else {
                errorMessage = "MEGA не вернула файлы резервной копии."
                return nil
            }

            var files: [String: String] = [:]
            for relative in relativeFiles {
                let encryptedPath = "\(backupRoot)/\(relative).enc"
                guard let base64 = rawFiles[encryptedPath] as? String else {
                    throw BackupCryptoError.decryptionFailed
                }
                files[relative] = try crypto.openText(base64)
            }

            let createdAt = (manifest["createdAt"] as? String)
                .flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
            let sessionCount = (manifest["sessionCount"] as? NSNumber)?.intValue
                ?? files.keys.filter { $0.hasPrefix("chats/") }.count
            let projectCount = (manifest["projectCount"] as? NSNumber)?.intValue ?? 0

            await refreshAccount()
            statusText = "Загружено из MEGA: \(sessionCount) чатов, \(files.count) файлов"
            return MemoryBackupBundle(
                id: backupID,
                createdAt: createdAt,
                files: files,
                sessionCount: sessionCount,
                projectCount: projectCount
            )
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func downloadLegacy() async throws -> MemoryBackupBundle? {
        guard let result = try? await bridge.call(method: "load", arguments: [legacyFileName]),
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
            let result = try await bridge.call(method: "loadPath", arguments: [path])
            return result["text"] as? String
        } catch {
            return nil
        }
    }

    private func refreshAccount() async {
        guard let account else { return }
        if let result = try? await bridge.call(method: "account", arguments: []),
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
