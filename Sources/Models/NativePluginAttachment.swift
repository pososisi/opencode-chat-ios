import Foundation

/// A bounded embedded artifact carried by the authenticated native MCP result.
/// No links, resource URIs, arbitrary filenames, or private tool metadata are used.
struct NativePluginAttachment: Hashable, Identifiable, Sendable {
    static let maximumBytes = 20 * 1024 * 1024
    static let maximumCount = 4
    static let maximumEncodedBytes = ((maximumBytes + 2) / 3) * 4

    let id: String
    let mimeType: String
    let fileExtension: String
    let fileName: String
    struct NativeReference: Hashable, Sendable {
        let threadID: String
        let turnID: String
        let itemID: String
        let contentIndex: Int
        // In-memory equality only, never persisted or sent to the gateway.
        private let resultFingerprint: Int

        fileprivate init(threadID: String, turnID: String, itemID: String, contentIndex: Int, resultFingerprint: Int) {
            self.threadID = threadID
            self.turnID = turnID
            self.itemID = itemID
            self.contentIndex = contentIndex
            self.resultFingerprint = resultFingerprint
        }
    }

    private let encoded: String?
    let reference: NativeReference?

    var isAudio: Bool { mimeType.hasPrefix("audio/") }
    var isImage: Bool { mimeType.hasPrefix("image/") }

    private static let types: [String: String] = [
        "audio/wav": "wav", "audio/x-wav": "wav", "audio/mpeg": "mp3",
        "audio/aac": "aac", "audio/mp4": "m4a", "audio/x-m4a": "m4a",
        "audio/flac": "flac", "audio/ogg": "ogg", "audio/aiff": "aiff",
        "audio/x-aiff": "aiff", "audio/x-caf": "caf",
        "image/png": "png", "image/jpeg": "jpg", "image/gif": "gif",
        "image/webp": "webp", "image/heic": "heic",
        "application/pdf": "pdf", "application/zip": "zip",
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx",
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx",
        "application/vnd.openxmlformats-officedocument.presentationml.presentation": "pptx"
    ]

    /// Call only for a real thread/read item, never for user/assistant text parsed as JSON.
    static func extract(from item: [String: Any], threadID: String? = nil, turnID: String? = nil) -> [Self] {
        guard item["type"] as? String == "mcpToolCall",
              item["status"] as? String == "completed",
              let itemID = item["id"] as? String, !itemID.isEmpty,
              itemID.utf8.count <= 256,
              itemID.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              item["error"] == nil || item["error"] is NSNull,
              let result = item["result"] as? [String: Any],
              result["isError"] == nil || (result["isError"] as? Bool == false),
              result["error"] == nil || result["error"] is NSNull,
              let content = result["content"] as? [Any] else { return [] }

        var attachments: [Self] = []
        var encodedTotal = 0
        for (index, raw) in content.prefix(256).enumerated() {
            guard attachments.count < maximumCount else { break }
            guard let entry = raw as? [String: Any], let type = entry["type"] as? String else { continue }
            let mime: String?
            let blob: String?
            var reference: NativeReference?
            switch type {
            case "audio", "image":
                mime = entry["mimeType"] as? String
                blob = entry["data"] as? String
                guard mime?.hasPrefix(type + "/") == true else { continue }
            case "resource":
                guard let resource = entry["resource"] as? [String: Any],
                      resource["text"] == nil else { continue }
                mime = resource["mimeType"] as? String
                blob = resource["blob"] as? String
            case "resource_link":
                guard let threadID, let turnID,
                      safeIdentifier(threadID), safeIdentifier(turnID),
                      let uri = entry["uri"] as? String, !uri.isEmpty, uri.utf8.count <= 8192 else { continue }
                mime = entry["mimeType"] as? String
                blob = nil
                reference = .init(threadID: threadID, turnID: turnID, itemID: itemID, contentIndex: index, resultFingerprint: uri.hashValue)
            default: continue
            }
            guard let mime, let ext = types[mime] else { continue }
            if let blob {
                let length = blob.utf8.count
                guard length > 0, length <= maximumEncodedBytes, length % 4 == 0,
                      encodedTotal + length <= maximumEncodedBytes * 2 else { continue }
                encodedTotal += length
            } else if reference == nil { continue }
            attachments.append(.init(id: itemID + ":" + String(index),
                                     mimeType: mime, fileExtension: ext,
                                     fileName: "artifact-\(index + 1).\(ext)", encoded: blob, reference: reference))
        }
        return attachments
    }

    /// Owner-selected canonical project directory; generated unique leaf names never
    /// derive from plugin titles, URI paths or server content.
    func projectSavePath(directory: String, nonce: UUID = UUID()) -> String? {
        guard directory.hasPrefix("/"), directory != "/", directory.utf8.count <= 2048,
              !directory.hasSuffix("/"), (directory as NSString).standardizingPath == directory,
              directory.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              !directory.contains("\\"), !(directory as NSString).lastPathComponent.hasPrefix(".") else { return nil }
        let name = "plugin-artifact-" + nonce.uuidString.lowercased() + "." + fileExtension
        return (directory as NSString).appendingPathComponent(name)
    }

    private static func safeIdentifier(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 256 &&
        id.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    /// Owner-triggered only. Strict round-trip validation excludes whitespace,
    /// URL strings, malformed padding, and noncanonical encodings.
    func validatedBytes() -> Data? { encoded.flatMap(validate) }

    func validatedNativeResponse(mime: String, base64: String) -> Data? {
        guard reference != nil, mime == mimeType else { return nil }
        return validate(base64)
    }

    private func validate(_ encoded: String) -> Data? {
        guard !encoded.isEmpty, encoded.utf8.count <= Self.maximumEncodedBytes,
              encoded.utf8.count % 4 == 0,
              let data = Data(base64Encoded: encoded),
              !data.isEmpty, data.count <= Self.maximumBytes,
              data.base64EncodedString() == encoded,
              Self.validSignature(fileExtension, data) else { return nil }
        return data
    }

    private static func validSignature(_ ext: String, _ data: Data) -> Bool {
        let header = Array(data.prefix(32))
        func has(_ string: String, at offset: Int = 0) -> Bool {
            header.dropFirst(offset).starts(with: string.utf8)
        }
        let frame = header.count >= 2 && header[0] == 0xff && header[1] & 0xe0 == 0xe0
        let zip = header.starts(with: [0x50, 0x4b, 0x03, 0x04]) ||
                  header.starts(with: [0x50, 0x4b, 0x05, 0x06])
        switch ext {
        case "wav": return (has("RIFF") || has("RF64")) && has("WAVE", at: 8)
        case "mp3": return has("ID3") || frame
        case "aac": return header.count >= 2 && header[0] == 0xff && header[1] & 0xf6 == 0xf0
        case "m4a": return has("ftyp", at: 4)
        case "flac": return has("fLaC")
        case "ogg": return has("OggS")
        case "aiff": return has("FORM") && (has("AIFF", at: 8) || has("AIFC", at: 8))
        case "caf": return has("caff")
        case "png": return header.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
        case "jpg": return header.starts(with: [0xff, 0xd8, 0xff])
        case "gif": return has("GIF87a") || has("GIF89a")
        case "webp": return has("RIFF") && has("WEBP", at: 8)
        case "heic": return has("ftyp", at: 4) && ["heic", "heix", "mif1", "msf1"].contains { has($0, at: 8) }
        case "pdf": return has("%PDF-")
        case "zip", "docx", "xlsx", "pptx": return zip
        default: return false
        }
    }
}
