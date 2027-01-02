import Foundation

/// A final assistant message may propose only a known, installed-capable CLI
/// identifier. Credentials, names, destinations and commands never come from
/// the proposal. The local catalog owns every field in the secure form.
struct CLICredentialRequest: Hashable {
    let toolID: String

    /// Even rejected malformed markers can include sensitive-looking payloads.
    /// Never send marker-bearing text to an automatic speech provider.
    static func suppressAutomaticSpeech(_ text: String) -> Bool {
        text.range(of: "[[opened-cli-key:", options: .caseInsensitive) != nil
    }

    private static func parse(_ line: String) -> Self? {
        // Strict, elementary JSON syntax: exactly one literal "tool" field.
        // Do not accept duplicate keys, URLs, overrides or escaped slugs.
        let prefix = "[[opened-cli-key: "
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(prefix), trimmed.hasSuffix("]]"),
              trimmed.utf8.count <= 192 else { return nil }
        let payload = String(trimmed.dropFirst(prefix.count).dropLast(2))
        let pattern = #"^\s*\{\s*"tool"\s*:\s*"[a-z][a-z0-9_-]{0,47}"\s*\}\s*$"#
        guard payload.range(of: pattern, options: .regularExpression) == payload.startIndex..<payload.endIndex,
              let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: String],
              Set(object.keys) == ["tool"],
              let slug = object["tool"],
              let tool = CLIHubCatalog.tool(slug), tool.canInstall, tool.hasCredentialFields
        else { return nil }
        return Self(toolID: slug)
    }

    /// The caller must vet a complete authoritative assistant row. This
    /// extractor itself rejects examples in Markdown fences, quotes, and
    /// indented code; invalid/malformed markers remain ordinary message text.
    static func extract(_ text: String) -> (text: String, requests: [Self]) {
        var fence: (character: Character, length: Int)?
        var retained: [String] = []
        var requests: [Self] = []
        for line in text.components(separatedBy: .newlines) {
            let clean = line.trimmingCharacters(in: .whitespaces)
            if let marker = clean.first, marker == "`" || marker == "~",
               clean.prefix(while: { $0 == marker }).count >= 3 {
                let count = clean.prefix(while: { $0 == marker }).count
                if let open = fence {
                    if marker == open.character, count >= open.length,
                       clean.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty { fence = nil }
                } else {
                    fence = (marker, count)
                }
                retained.append(line)
            } else if fence == nil, !line.hasPrefix("    "), !line.hasPrefix("\t"),
                      let request = parse(line) {
                if !requests.contains(request) { requests.append(request) }
            } else {
                retained.append(line)
            }
        }
        return (retained.joined(separator: "\n"), requests)
    }
}
