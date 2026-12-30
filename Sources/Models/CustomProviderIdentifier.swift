import Foundation

/// New OpenCode provider IDs are generated from the visible name. Existing
/// server IDs and catalog presets are never rewritten.
enum CustomProviderIdentifier {
    private static let reserved: Set<String> = ["opencode", "openai", "chatgpt", "omniroute", "opened-omniroute", "__proto__", "constructor", "prototype"]

    static func unique(name: String, occupied: Set<String> = []) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        let folded = latin.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        let characters = folded.map { character -> Character in
            character.isASCII && (character.isLetter || character.isNumber) ? character : "-"
        }
        let slug = String(characters).split(separator: "-").joined(separator: "-")
        let base = String((slug.isEmpty ? "custom" : slug).prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let unavailable = reserved.union(occupied.map { $0.lowercased() })
        var candidate = base
        var index = 2
        while unavailable.contains(candidate) {
            let suffix = "-\(index)"
            candidate = String(base.prefix(80 - suffix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "-")) + suffix
            index += 1
        }
        return candidate
    }
}
