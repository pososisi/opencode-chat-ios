import Foundation

/// A proposal from a final assistant answer, not a command that executes by
/// parsing. The client chooses only an earlier, locally verified voice note.
struct VoiceStudioReferenceRequest: Equatable {
    let text: String
    let instructions: String

    static func extract(_ raw: String) -> (text: String, request: Self?) {
        let prefix = "[[opened-voice-reference: "
        var lines = raw.components(separatedBy: "\n")
        var fence: (character: Character, length: Int)?
        var match: (Int, Self)?
        for (index, line) in lines.enumerated() {
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let character = clean.first, character == "`" || character == "~" {
                let count = clean.prefix(while: { $0 == character }).count
                if count >= 3 {
                    if let current = fence {
                        if current.character == character && count >= current.length &&
                            clean.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty { fence = nil }
                    } else { fence = (character, count) }
                    continue
                }
            }
            guard fence == nil, clean.hasPrefix(prefix) else { continue }
            // Ambiguous or malformed proposals remain ordinary visible text.
            guard match == nil, clean.hasSuffix("]]"), clean.utf8.count <= 4096 else { return (raw, nil) }
            let payload = String(clean.dropFirst(prefix.count).dropLast(2))
            guard let value = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
                  Set(value.keys).isSubset(of: ["text", "instructions"]),
                  let text = value["text"] as? String,
                  let instructions = (value["instructions"] ?? "") as? String,
                  safe(text, max: 600, empty: false), safe(instructions, max: 300, empty: true)
            else { return (raw, nil) }
            match = (index, .init(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                  instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        guard let (index, request) = match else { return (raw, nil) }
        lines.remove(at: index)
        return (lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), request)
    }

    private static func safe(_ value: String, max: Int, empty: Bool) -> Bool {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return (empty || !text.isEmpty) && text.count <= max && text.utf8.count <= max * 4
            && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            && !text.contains("[[") && !text.contains("]]")
            && text.range(of: "(?i)(?:https?://|sk-[A-Za-z0-9_-]{12,}|gsk_[A-Za-z0-9_-]{12,}|gh[pousr]_[A-Za-z0-9_-]{12,}|Bearer\\s+\\S{16,}|-----BEGIN [A-Z ]+PRIVATE KEY-----)", options: .regularExpression) == nil
    }
}
