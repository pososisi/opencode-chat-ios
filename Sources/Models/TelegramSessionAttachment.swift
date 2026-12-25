import Foundation

/// A Telegram Desktop login folder is a credential, not a chat attachment.
/// Recognition examines file names/ZIP directory metadata only, never session keys.
enum TelegramSessionAttachment {
    static func sensitiveName(_ name: String) -> Bool {
        let last = (name as NSString).lastPathComponent.lowercased()
        return last == "tdata" || last.hasPrefix("tdata.") || last.hasPrefix("tdata-") ||
            last.hasPrefix("tdata_") || last == "key_data" || last == "key_datas" ||
            last == "key_data0" || last == "key_data1" ||
            last == "gotd.cli.yaml" || last.hasPrefix("gotd.session.") || last.hasPrefix("gotd.peers.")
    }

    static func looksLikeSession(name: String, data: Data) -> Bool {
        if sensitiveName(name) { return true }
        // ZIP central directory file names are normally readable without
        // decompressing anything. Ignore non-ZIP content and malformed offsets.
        guard data.count >= 22 else { return false }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            func u16(_ p: Int) -> Int? {
                guard p >= 0, p <= raw.count - 2 else { return nil }
                return Int(raw[p]) | Int(raw[p + 1]) << 8
            }
            func u32(_ p: Int) -> Int? {
                guard let a = u16(p), let b = u16(p + 2) else { return nil }
                return a | b << 16
            }
            let first = max(0, raw.count - 65_557)
            var eocd: Int?
            for p in stride(from: raw.count - 22, through: first, by: -1) {
                if u32(p) == 0x06054b50, let comment = u16(p + 20), p + 22 + comment == raw.count {
                    eocd = p; break
                }
            }
            guard let end = eocd, let entries = u16(end + 10), entries <= 8192,
                  let start = u32(end + 16), let size = u32(end + 12),
                  start <= end, size <= end - start else { return false }
            var offset = start
            let limit = start + size
            for _ in 0..<entries {
                guard offset <= limit - 46, u32(offset) == 0x02014b50,
                      let length = u16(offset + 28), let extra = u16(offset + 30), let comment = u16(offset + 32),
                      length <= limit - offset - 46, extra + comment <= limit - offset - 46 - length else { return false }
                let range = (offset + 46)..<(offset + 46 + length)
                let path = String(decoding: raw[range], as: UTF8.self).replacingOccurrences(of: "\\", with: "/")
                if path.split(separator: "/").contains(where: { sensitiveName(String($0)) }) { return true }
                offset += 46 + length + extra + comment
            }
            return false
        }
    }
}
