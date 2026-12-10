import CryptoKit
import Foundation

enum BackupCryptoError: LocalizedError {
    case invalidKey
    case encryptionFailed
    case decryptionFailed

    var errorDescription: String? {
        switch self {
        case .invalidKey:
            return "Не удалось получить ключ шифрования из пароля MEGA."
        case .encryptionFailed:
            return "Не удалось зашифровать архив."
        case .decryptionFailed:
            return "Не удалось расшифровать архив. Проверьте, что пароль MEGA тот же, что при создании резервной копии."
        }
    }
}

struct BackupCrypto {
    let key: SymmetricKey

    static func derive(email: String, password: String) -> BackupCrypto {
        let material = Data((email.lowercased() + ":" + password).utf8)
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: material),
            salt: Data("OpenedChat.MEGA.Backup.v2".utf8),
            info: Data("AES-256-GCM".utf8),
            outputByteCount: 32
        )
        return BackupCrypto(key: key)
    }

    func seal(_ data: Data) throws -> String {
        do {
            guard let combined = try AES.GCM.seal(data, using: key).combined else {
                throw BackupCryptoError.encryptionFailed
            }
            return combined.base64EncodedString()
        } catch {
            throw BackupCryptoError.encryptionFailed
        }
    }

    func seal(_ text: String) throws -> String {
        try seal(Data(text.utf8))
    }

    func open(_ base64: String) throws -> Data {
        guard let data = Data(base64Encoded: base64),
              let box = try? AES.GCM.SealedBox(combined: data) else {
            throw BackupCryptoError.decryptionFailed
        }
        do {
            return try AES.GCM.open(box, using: key)
        } catch {
            throw BackupCryptoError.decryptionFailed
        }
    }

    func openText(_ base64: String) throws -> String {
        guard let text = String(data: try open(base64), encoding: .utf8) else {
            throw BackupCryptoError.decryptionFailed
        }
        return text
    }
}
