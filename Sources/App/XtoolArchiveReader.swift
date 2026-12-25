import Foundation
import CryptoKit

/// NSFileCoordinator.cancel() is specifically intended to interrupt an
/// outstanding coordination request, including from another thread.
private final class XtoolFileCoordination: @unchecked Sendable {
    let coordinator = NSFileCoordinator(filePresenter: nil)
    func cancel() { coordinator.cancel() }
}

actor XtoolArchiveReader {
    static let maxBytes: Int64 = 32 * 1024 * 1024 * 1024
    let url: URL
    private var file: FileHandle?
    private var access = false
    private var size: Int64 = 0
    private var offset: Int64 = 0
    private var hash = SHA256()

    init(url: URL, alreadyAccessing: Bool = false) {
        self.url = url
        self.access = alreadyAccessing
    }

    func prepare() async throws -> Int64 {
        if !access { access = url.startAccessingSecurityScopedResource() }
        guard url.pathExtension.lowercased() == "xip" else {
            throw GatewayError("Select a regular Xcode .xip archive (maximum 32 GB).")
        }
        // iCloud may initially provide a placeholder rather than local bytes.
        // Ask for the complete file, wait off the UI actor, and remain cancellable.
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
                                        .ubiquitousItemDownloadingErrorKey]
        let cloud = try? url.resourceValues(forKeys: keys)
        if cloud?.isUbiquitousItem == true,
           cloud?.ubiquitousItemDownloadingStatus == .notDownloaded {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            let deadline = Date().addingTimeInterval(3600)
            while true {
                try Task.checkCancellation()
                var refreshed = url
                refreshed.removeAllCachedResourceValues()
                let state = try refreshed.resourceValues(forKeys: keys)
                if state.ubiquitousItemDownloadingStatus == .current || state.ubiquitousItemDownloadingStatus == .downloaded { break }
                if let failure = state.ubiquitousItemDownloadingError { throw failure }
                guard Date() < deadline else {
                    throw GatewayError("iCloud download did not finish. Download the XIP in Files and retry.")
                }
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        try Task.checkCancellation()
        // Coordinate with Files, including non-iCloud file providers. The open
        // descriptor pins the actual file; no multi-gigabyte in-memory copy.
        let coordination = XtoolFileCoordination()
        var coordinationError: NSError?
        var opened: Result<(FileHandle, Int64), Error>?
        await withTaskCancellationHandler(operation: {
            coordination.coordinator.coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordinationError) { readable in
                opened = Result {
                    let info = try readable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                    guard info.isRegularFile == true, info.isSymbolicLink != true,
                          let length = info.fileSize, length >= 4, Int64(length) <= Self.maxBytes else {
                        throw GatewayError("Select a regular Xcode .xip archive (maximum 32 GB).")
                    }
                    let handle = try FileHandle(forReadingFrom: readable)
                    do {
                        guard try handle.read(upToCount: 4) == Data([0x78, 0x61, 0x72, 0x21]) else {
                            throw GatewayError("Not a valid Xcode XIP archive.")
                        }
                        try handle.seek(toOffset: 0)
                        return (handle, Int64(length))
                    } catch {
                        try? handle.close()
                        throw error
                    }
                }
            }
        }, onCancel: { coordination.cancel() })
        if let coordinationError {
            if let opened, case .success(let result) = opened { try? result.0.close() }
            throw coordinationError
        }
        guard let opened else { throw GatewayError("Archive unavailable") }
        let result = try opened.get()
        file = result.0
        size = result.1
        try Task.checkCancellation()
        return size
    }

    func next(maxCount: Int) throws -> Data {
        try Task.checkCancellation()
        guard let file else { throw GatewayError("Archive unavailable") }
        let remaining = size - offset
        guard remaining > 0 else { return Data() }
        let count = Int(min(remaining, Int64(maxCount)))
        var bytes = Data()
        bytes.reserveCapacity(count)
        while bytes.count < count {
            try Task.checkCancellation()
            guard let part = try file.read(upToCount: count - bytes.count), !part.isEmpty else {
                throw GatewayError("Archive changed while importing.")
            }
            bytes.append(part)
        }
        if offset == 0, !bytes.starts(with: [0x78, 0x61, 0x72, 0x21]) {
            throw GatewayError("Not a valid Xcode XIP archive.")
        }
        hash.update(data: bytes)
        offset += Int64(bytes.count)
        return bytes
    }

    func digest() throws -> String {
        guard let file, offset == size, (try file.read(upToCount: 1) ?? Data()).isEmpty else {
            throw GatewayError("Archive changed while importing.")
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func close() {
        try? file?.close()
        file = nil
        if access { url.stopAccessingSecurityScopedResource(); access = false }
    }
}
