import Foundation

struct MessageFile: Decodable, Hashable {
    struct Source: Decodable, Hashable {
        let type: String?
        let uri: String?
    }

    let name: String?
    let mime: String?
    let uri: String?
    let source: Source?
    // Native OpenCode V2 stores user prompt attachments as {data: Base64,
    // mime, source: { type: "inline" }}. The old decoder discarded these
    // bytes, leaving only the paperclip filename in reconciled history.
    let data: String?

    private var inlineBase64: (mime: String, encoded: String)? {
        guard let data, !data.isEmpty, data.utf8.count <= 28 * 1024 * 1024,
              source?.type == nil || source?.type == "inline",
              let mime, (mime.hasPrefix("image/") || mime.hasPrefix("video/") || mime.hasPrefix("audio/")),
              mime.range(of: #"^[a-zA-Z0-9]+/[a-zA-Z0-9.+-]+$"#, options: .regularExpression) != nil else { return nil }
        return (mime, data)
    }

    var hasInlineMedia: Bool { inlineBase64 != nil || legacyInlineURI != nil }

    var inlineMediaURI: String? {
        if let attachment = inlineBase64 {
            return "data:" + attachment.mime + ";base64," + attachment.encoded
        }
        return legacyInlineURI
    }

    private var legacyInlineURI: String? {
        for value in [uri, source?.uri].compactMap({ $0 }) {
            guard value.utf8.count <= 28 * 1024 * 1024,
                  (value.hasPrefix("data:image/") || value.hasPrefix("data:video/") || value.hasPrefix("data:audio/")),
                  let comma = value.firstIndex(of: ","),
                  value[..<comma].hasSuffix(";base64") else { continue }
            return value
        }
        return nil
    }

    /// Convert only uploaded inline bytes, never resolve a network or file URI.
    /// Canonical base64 and the 20 MiB payload bound are enforced after decode.
    func decodedInlineMedia() -> (mime: String, data: Data)? {
        let attachment: (mime: String, encoded: String)
        if let native = inlineBase64 {
            attachment = native
        } else {
            guard let uri = legacyInlineURI, let comma = uri.firstIndex(of: ","),
                  uri.hasPrefix("data:"), uri[..<comma].hasSuffix(";base64") else { return nil }
            let mime = String(uri[uri.index(uri.startIndex, offsetBy: 5)..<comma].dropLast(";base64".count))
            guard mime.range(of: #"^[a-zA-Z0-9]+/[a-zA-Z0-9.+-]+$"#, options: .regularExpression) != nil else { return nil }
            attachment = (mime, String(uri[uri.index(after: comma)...]))
        }
        guard let bytes = Data(base64Encoded: attachment.encoded),
              !bytes.isEmpty, bytes.count <= 20 * 1024 * 1024,
              bytes.base64EncodedString() == attachment.encoded else { return nil }
        return (attachment.mime, bytes)
    }

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        if let uri, !uri.isEmpty, !uri.hasPrefix("data:") {
            return URL(string: uri)?.lastPathComponent ?? uri
        }
        return "Файл"
    }
}
