import Foundation
import CryptoKit

actor XtoolArchiveReader {
    static let maxBytes: Int64 = 32 * 1024 * 1024 * 1024
    let url: URL
    private var file: FileHandle?
    private var access = false
    private var size: Int64 = 0
    private var offset: Int64 = 0
    private var hash = SHA256()

    init(url: URL) { self.url = url }

    func prepare() throws -> Int64 {
        access = url.startAccessingSecurityScopedResource()
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard url.pathExtension.lowercased() == "xip", info.isRegularFile == true,
              let length = info.fileSize, length >= 4, Int64(length) <= Self.maxBytes else {
            throw GatewayError("Select a regular Xcode .xip archive (maximum 32 GB).")
        }
        size = Int64(length)
        file = try FileHandle(forReadingFrom: url)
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
