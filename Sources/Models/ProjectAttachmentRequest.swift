import Foundation

/// An assistant may propose an existing file, never a URL or automatic transfer.
struct ProjectAttachmentRequest: Hashable {
    let path: String
    let title: String
    static let maximumBytes: Int64 = 128 * 1024 * 1024
    static let chunkSize = 1024 * 1024

    static func validPath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 512,
              path.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              path.rangeOfCharacter(from: CharacterSet(charactersIn: "\\:%?#")) == nil else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count <= 64 else { return false }
        return components.allSatisfy { component in
            let part = String(component)
            guard !part.isEmpty, !part.hasPrefix("."),
                  part == part.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
            let name = part.lowercased()
            return ![
                #"\.(?:har|pem|key|p12|pfx|jks|keystore|kdbx|session)(?:\.|$)"#,
                #"^(?:id_rsa|id_ed25519|id_ecdsa|id_dsa|credentials|token|secrets?|passwords?|private[_-]?key|api[_-]?key)"#,
                #"^(?:auth\.json|authorized_keys|known_hosts|netrc|npmrc|git-credentials|env(?:\..*)?)$"#
            ].contains { name.range(of: $0, options: .regularExpression) != nil }
        }
    }

    /// Reject text playlists / markup disguised as playable media. Unknown
    /// or unsupported signatures can still be explicitly shared as files.
    static func permitsMediaPreview(extension ext: String, header: Data) -> Bool {
        let bytes = Array(header.prefix(32))
        func has(_ text: String, at offset: Int = 0) -> Bool {
            bytes.dropFirst(offset).starts(with: text.utf8)
        }
        let mp4 = has("ftyp", at: 4)
        let frameSync = bytes.count >= 2 && bytes[0] == 0xff && bytes[1] & 0xe0 == 0xe0
        switch ext {
        case "wav": return (has("RIFF") || has("RF64")) && has("WAVE", at: 8)
        case "aiff": return has("FORM") && (has("AIFF", at: 8) || has("AIFC", at: 8))
        case "caf": return has("caff")
        case "flac": return has("fLaC")
        case "mp3", "aac": return has("ID3") || frameSync
        case "m4a", "mp4", "mov", "m4v": return mp4
        case "jpg", "jpeg": return bytes.starts(with: [0xff, 0xd8, 0xff])
        case "png": return bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
        case "gif": return has("GIF87a") || has("GIF89a")
        case "heic": return mp4 && ["heic", "heix", "mif1", "msf1"].contains { has($0, at: 8) }
        case "webp": return has("RIFF") && has("WEBP", at: 8)
        default: return false
        }
    }

    static func parse(_ line: String) -> Self? {
        let prefix = "[[opened-file: "
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(prefix), trimmed.hasSuffix("]]"), trimmed.utf8.count <= 2048,
              let object = try? JSONSerialization.jsonObject(with: Data(trimmed.dropFirst(prefix.count).dropLast(2).utf8)) as? [String: String],
              Set(object.keys).isSubset(of: ["path", "title"]),
              let path = object["path"], validPath(path) else { return nil }
        let title = object["title"] ?? (path as NSString).lastPathComponent
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.utf8.count <= 160,
              title.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return Self(path: path, title: title)
    }

    static func extract(_ text: String) -> (text: String, requests: [Self]) {
        var fence: (Character, Int)?
        var kept: [String] = []
        var requests: [Self] = []
        var paths = Set<String>()
        for line in text.components(separatedBy: "\n") {
            let line = line.hasSuffix("\r") ? String(line.dropLast()) : line
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let leading = line.prefix { $0 == " " || $0 == "\t" }
            let indented = leading.count >= 4 || leading.contains("\t")
            if !indented, let marker = trimmed.first,
               marker == "`" || marker == "~", trimmed.prefix(while: { $0 == marker }).count >= 3 {
                let length = trimmed.prefix(while: { $0 == marker }).count
                if let active = fence {
                    if active.0 == marker && length >= active.1 &&
                        trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces).isEmpty { fence = nil }
                } else { fence = (marker, length) }
                kept.append(line)
            } else if fence == nil, !indented, let request = parse(line) {
                if requests.count < 5 && paths.insert(request.path).inserted { requests.append(request) }
            } else { kept.append(line) }
        }
        return (kept.joined(separator: "\n"), requests)
    }
}
