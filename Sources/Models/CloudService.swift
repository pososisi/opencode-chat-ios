import Foundation

enum CloudServiceKind: String, CaseIterable, Identifiable {
    case mega
    case googleDrive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mega:
            return "MEGA"
        case .googleDrive:
            return "Google Drive"
        }
    }

    var subtitle: String {
        switch self {
        case .mega:
            return "Облачная память чатов"
        case .googleDrive:
            return "Скоро"
        }
    }

    var isAvailable: Bool { self == .mega }
}

enum CloudServiceError: LocalizedError {
    case notImplemented

    var errorDescription: String? {
        switch self {
        case .notImplemented:
            return "MEGA-синхронизация появится в следующем обновлении."
        }
    }
}

protocol CloudSyncService {
    var kind: CloudServiceKind { get }
    func upload(_ data: Data, filename: String) async throws
    func download() async throws -> Data
}

struct MegaCloudService: CloudSyncService {
    let kind: CloudServiceKind = .mega

    func upload(_ data: Data, filename: String) async throws {
        throw CloudServiceError.notImplemented
    }

    func download() async throws -> Data {
        throw CloudServiceError.notImplemented
    }
}
