import Foundation

/// Assistant's display-only proposal. It cannot download by itself.
struct ProjectVideoRequest: Hashable {
    let path: String
    let title: String
    let reference: String?

    struct SilentReference {
        let path: String
        let size: Int
        let sha256: String
        var source: URL {
            URL(string: "https://github.com/21ar/open-ui/blob/9cb21bdeb84792eefdb07a08a99145890113c048/library/" + path)!
        }
        var download: URL {
            URL(string: "https://raw.githubusercontent.com/21ar/open-ui/9cb21bdeb84792eefdb07a08a99145890113c048/library/" + path)!
        }
    }
    // Immutable, independently inspected video-only references. No arbitrary
    // source URLs supplied by an assistant may be loaded by the app.
    static let silentReferences: [String: SilentReference] = [
        "1127289636": .init(path: "by-app/Grok/shots/1015-grok-chat-menu-interaction/video.mp4", size: 277695, sha256: "4eea55b0327f24fff97aa4e002cce67fef88c5507bdbf167101e9038ca4bd1d9"),
        "1390420469": .init(path: "by-app/Grok/shots/2017-grok-app-connected-pulse-animation/video.mp4", size: 264351, sha256: "6cfcb77f9028150be02910afc46231730333dd9cea58fd0dff01cc65289dc3fd"),
        "1211154797": .init(path: "by-app/Grok/shots/1541-grok-pull-down-to-go-back-interaction/video.mp4", size: 4280841, sha256: "ce5621e226cb04c7cc083e6fce92aeee05cfed56563f008a1ef251dbe7a5de87")
    ]
    var silentReference: SilentReference? { reference.flatMap { Self.silentReferences[$0] } }
    static let maximumBytes = 16 * 1024 * 1024

    static func validPath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 512, !path.hasPrefix("/"),
              !path.contains("\\"), !path.contains(":"), !path.contains("%"),
              !path.contains("?"), !path.contains("#"),
              path.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              (path as NSString).pathExtension.lowercased() == "mp4" else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".")
        }
    }

    static func parse(_ line: String) -> Self? {
        let prefix = "[[opened-video: "
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(prefix), trimmed.hasSuffix("]]"), trimmed.utf8.count <= 1400,
              let object = try? JSONSerialization.jsonObject(with: Data(trimmed.dropFirst(prefix.count).dropLast(2).utf8)) as? [String: String],
              Set(object.keys).isSubset(of: ["path", "title", "reference"]) else { return nil }
        let path: String
        let reference: String?
        if let code = object["reference"] {
            guard object["path"] == nil, let known = silentReferences[code] else { return nil }
            path = known.path
            reference = code
        } else {
            guard let value = object["path"], validPath(value) else { return nil }
            path = value
            reference = nil
        }
        let title = object["title"] ?? (path as NSString).lastPathComponent
        guard !title.isEmpty, title.utf8.count <= 160,
              title.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return Self(path: path, title: title, reference: reference)
    }

    static func extract(_ text: String) -> (text: String, requests: [Self]) {
        var fence: (Character, Int)?
        var retained: [String] = []
        var requests: [Self] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = trimmed.first, marker == "`" || marker == "~",
               trimmed.prefix(while: { $0 == marker }).count >= 3 {
                let length = trimmed.prefix(while: { $0 == marker }).count
                if let active = fence {
                    if active.0 == marker && length >= active.1 &&
                        trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces).isEmpty { fence = nil }
                } else { fence = (marker, length) }
                retained.append(line)
            } else if fence == nil, !line.hasPrefix("    "), !line.hasPrefix("\t"),
                      let request = parse(line) {
                if requests.count < 3 && !requests.contains(request) { requests.append(request) }
            } else { retained.append(line) }
        }
        return (retained.joined(separator: "\n"), requests)
    }

    static func validMP4(_ data: Data) -> Bool {
        guard data.count >= 16, data.count <= maximumBytes else { return false }
        return data.dropFirst(4).prefix(4).elementsEqual([0x66, 0x74, 0x79, 0x70])
    }
}
