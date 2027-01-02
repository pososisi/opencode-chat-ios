import Foundation

/// A delivered snapshot gets a short visual reveal, never blocking the
/// server lifecycle or speech. Long/code-heavy messages appear atomically.
enum EnsembleWordRevealPolicy {
    static let maxBytes = 1200
    static let maxWords = 80
    static let maxFrames = 40

    struct Plan {
        let frames: [String]
        let delayNanoseconds: UInt64
    }

    static func shouldAnimate(_ text: String) -> Bool {
        guard text.utf8.count < maxBytes,
              !text.contains("\u{60}\u{60}\u{60}"), !text.contains("~~~"), !text.contains("\n|") else { return false }
        let words = text.split(whereSeparator: \.isWhitespace)
        return !words.isEmpty && words.count <= maxWords
    }

    static func plan(text: String, previous: String) -> Plan? {
        guard shouldAnimate(text), text.hasPrefix(previous), previous != text else { return nil }
        let start = text.index(text.startIndex, offsetBy: previous.count)
        var words: [String.Index] = []
        var index = start
        // Continue at the last displayed prefix, never retype earlier words.
        while index < text.endIndex {
            while index < text.endIndex && text[index].isWhitespace { index = text.index(after: index) }
            while index < text.endIndex && !text[index].isWhitespace { index = text.index(after: index) }
            words.append(index)
        }
        guard !words.isEmpty else { return nil }
        let grouped = markdownSpans(in: text)
        let stride = words.count <= 24 ? 1 : 2
        let delay: UInt64 = words.count <= 12 ? 55_000_000 : (stride == 1 ? 35_000_000 : 32_000_000)

        var frames: [String] = []
        var position = stride - 1
        while position < words.count {
            let end = words[position]
            // Keep complete inline code, emphasis, links, and list markers
            // together rather than render dangling Markdown syntax.
            if !grouped.contains(where: { $0.lowerBound < end && end < $0.upperBound }) {
                let candidate = String(text[..<end])
                if candidate != previous && frames.last != candidate { frames.append(candidate) }
                position += stride
            } else {
                position += 1
            }
        }
        if frames.last != text { frames.append(text) }
        guard frames.count <= maxFrames else { return nil }
        return Plan(frames: frames, delayNanoseconds: delay)
    }

    private static let inlinePatterns = [
        #"\x60[^\x60\n]+\x60"#,
        #"\*\*[^*\n]+\*\*"#,
        #"(?<!\*)\*[^*\n]+\*(?!\*)"#,
        #"__[^_\n]+__"#,
        #"(?<!\w)_[^_\n]+_(?!\w)"#,
        #"~~[^~\n]+~~"#,
        #"!?\[[^\]\n]+\]\([^\n)]+\)"#,
        #"<[^>\n]+>"#,
        #"(?m)^\s*(?:#{1,6}|[-+*>]|[0-9]+[.)])\s+\S+"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static func markdownSpans(in text: String) -> [Range<String.Index>] {
        let full = NSRange(text.startIndex..<text.endIndex, in: text)
        return inlinePatterns.flatMap { pattern in
            pattern.matches(in: text, range: full).compactMap { Range($0.range, in: text) }
        }
    }
}
