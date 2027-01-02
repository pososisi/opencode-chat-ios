import Foundation

/// Known language identifiers for voice menus and integration metadata.
/// No inferred language from provider/model names, and no tag for unknown
/// codes. Russia/Ukraine use the exact display spelling requested by owner.
enum VoiceLanguageTags {
    static let coreMultilingual = ["en", "ru", "uk"]

    private static let labels: [String: String] = [
        "en": "#english", "ru": "#Russia", "uk": "#Ukraine", "ar": "#arabic",
        "fr": "#french", "de": "#german", "es": "#spanish", "it": "#italian",
        "pt": "#portuguese", "pl": "#polish", "nl": "#dutch", "ja": "#japanese",
        "ko": "#korean", "zh": "#chinese", "hi": "#hindi", "tr": "#turkish",
        "cs": "#czech", "sv": "#swedish", "fi": "#finnish", "da": "#danish",
        "nb": "#norwegian", "no": "#norwegian", "el": "#greek", "ro": "#romanian",
        "hu": "#hungarian", "bg": "#bulgarian", "sk": "#slovak", "sl": "#slovenian",
        "hr": "#croatian", "sr": "#serbian", "lt": "#lithuanian", "lv": "#latvian",
        "et": "#estonian", "vi": "#vietnamese", "th": "#thai", "id": "#indonesian",
        "ms": "#malay", "fa": "#persian", "he": "#hebrew", "ta": "#tamil",
        "tl": "#filipino", "fil": "#filipino", "yue": "#cantonese"
    ]

    private static let aliases: [String: String] = [
        "english": "en", "russian": "ru", "ukrainian": "uk", "arabic": "ar",
        "russia": "ru", "ukraine": "uk", "русский": "ru", "російська": "ru",
        "украинский": "uk", "українська": "uk", "العربية": "ar",
        "french": "fr", "german": "de", "spanish": "es", "italian": "it",
        "portuguese": "pt", "polish": "pl", "dutch": "nl", "japanese": "ja",
        "korean": "ko", "chinese": "zh", "hindi": "hi", "turkish": "tr",
        "eng": "en", "rus": "ru", "ukr": "uk", "ara": "ar", "deu": "de",
        "fra": "fr", "spa": "es", "ita": "it", "por": "pt", "pol": "pl",
        "jpn": "ja", "kor": "ko", "zho": "zh"
    ]

    static func tags(for languages: [String]) -> [String] {
        var seen = Set<String>()
        let tags = languages.compactMap { raw -> String? in
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let alias = aliases[cleaned] { return labels[alias] }
            // Only a syntactically valid locale, not arbitrary prefix-match.
            let locale = cleaned.replacingOccurrences(of: "_", with: "-")
            guard locale.range(of: #"^[a-z]{2,3}(?:-[a-z0-9]{2,8})*$"#, options: .regularExpression) != nil,
                  let primary = locale.split(separator: "-").first else { return nil }
            let code = String(primary)
            return labels[aliases[code] ?? code]
        }.filter { seen.insert($0).inserted }
        // Display the user's primary languages first; preserve source order
        // for other documented languages.
        let priority = ["#english", "#Russia", "#Ukraine"]
        return priority.filter(tags.contains) + tags.filter { !priority.contains($0) }
    }

    static func suffix(for languages: [String]) -> String {
        let known = tags(for: languages)
        guard !known.isEmpty else { return "" }
        return " · " + known.prefix(6).joined(separator: " ")
    }
}
