import SwiftUI
import UIKit

struct MarkdownText: View {
    let text: String

    var body: some View {
        SelectableText(
            text: Self.composed(text),
            font: Self.bodyFont,
            color: .label
        )
    }

    private enum Segment {
        case prose(String)
        case code(language: String, code: String)
    }

    private enum Block {
        case spacer
        case heading(level: Int, text: String)
        case bullet(marker: String, text: String)
        case quote(String)
        case paragraph(String)
    }

    static let bodyFont = UIFont.preferredFont(forTextStyle: .body)
    static let codeFont = UIFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)

    private final class CacheKey: NSObject {
        private let accent: String
        private let text: String

        init(accent: String, text: String) {
            self.accent = accent
            self.text = text
        }

        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(accent)
            hasher.combine(text)
            return hasher.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? CacheKey else { return false }
            return other.accent == accent && other.text == text
        }
    }

    private static let cache: NSCache<CacheKey, NSAttributedString> = {
        let cache = NSCache<CacheKey, NSAttributedString>()
        cache.countLimit = 160
        return cache
    }()

    private static func composed(_ text: String) -> NSAttributedString {
        let theme = ThemeStore.shared
        let key = CacheKey(
            accent: "\(theme.accentID)|\(theme.customHex ?? "")",
            text: text
        )
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let result = NSMutableAttributedString()

        for segment in parse(text) {
            switch segment {
            case .prose(let value):
                appendProse(value, to: result)
            case .code(let language, let code):
                appendCode(language: language, code: code, to: result)
            }
        }

        trimTrailingNewlines(result)
        cache.setObject(result, forKey: key)
        return result
    }

    private static func appendProse(_ raw: String, to output: NSMutableAttributedString) {
        for block in blocks(raw.components(separatedBy: "\n")) {
            switch block {
            case .spacer:
                let style = NSMutableParagraphStyle()
                style.minimumLineHeight = 5
                style.maximumLineHeight = 5
                output.append(
                    NSAttributedString(
                        string: "\n",
                        attributes: [
                            .font: UIFont.systemFont(ofSize: 5),
                            .paragraphStyle: style
                        ]
                    )
                )

            case .heading(let level, let text):
                let font = headingFont(level)
                let string = NSMutableAttributedString(
                    attributedString: attributed(text, font: font, color: .label)
                )
                let style = paragraphStyle(spacing: level <= 2 ? 6 : 4, lineSpacing: 1)
                style.paragraphSpacingBefore = 4
                apply(style, to: string)
                output.append(string)
                output.append(NSAttributedString(string: "\n", attributes: [.font: font]))

            case .bullet(let marker, let text):
                let style = paragraphStyle(spacing: 4, lineSpacing: 2)
                style.headIndent = 17
                style.firstLineHeadIndent = 0

                let string = NSMutableAttributedString()
                string.append(
                    NSAttributedString(
                        string: marker + "  ",
                        attributes: [
                            .font: bodyFont,
                            .foregroundColor: UIColor(AppTheme.accent)
                        ]
                    )
                )
                string.append(attributed(text, font: bodyFont, color: .label))
                apply(style, to: string)
                output.append(string)
                output.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont]))

            case .quote(let text):
                let style = paragraphStyle(spacing: 4, lineSpacing: 2)
                style.headIndent = 14
                style.firstLineHeadIndent = 0

                let string = NSMutableAttributedString()
                string.append(
                    NSAttributedString(
                        string: "▎  ",
                        attributes: [
                            .font: bodyFont,
                            .foregroundColor: UIColor(AppTheme.accent).withAlphaComponent(0.6)
                        ]
                    )
                )
                string.append(attributed(text, font: bodyFont, color: .secondaryLabel))
                apply(style, to: string)
                output.append(string)
                output.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont]))

            case .paragraph(let text):
                let string = NSMutableAttributedString(
                    attributedString: attributed(text, font: bodyFont, color: .label)
                )
                apply(paragraphStyle(spacing: 5, lineSpacing: 2), to: string)
                output.append(string)
                output.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont]))
            }
        }
    }

    private static func appendCode(
        language: String,
        code: String,
        to output: NSMutableAttributedString
    ) {
        var value = code
        while value.hasSuffix("\n") {
            value.removeLast()
        }
        guard !value.isEmpty else { return }

        let style = paragraphStyle(spacing: 6, lineSpacing: 2)
        style.headIndent = 10
        style.firstLineHeadIndent = 10
        style.paragraphSpacingBefore = 4

        let string = NSMutableAttributedString(
            string: value,
            attributes: [
                .font: codeFont,
                .foregroundColor: UIColor.label,
                .backgroundColor: UIColor.secondarySystemBackground.withAlphaComponent(0.65),
                .paragraphStyle: style
            ]
        )
        output.append(string)
        output.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont]))
    }

    private static func paragraphStyle(
        spacing: CGFloat,
        lineSpacing: CGFloat
    ) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = spacing
        style.lineSpacing = lineSpacing
        return style
    }

    private static func apply(_ style: NSParagraphStyle, to string: NSMutableAttributedString) {
        guard string.length > 0 else { return }
        string.addAttribute(
            .paragraphStyle,
            value: style,
            range: NSRange(location: 0, length: string.length)
        )
    }

    private static func trimTrailingNewlines(_ string: NSMutableAttributedString) {
        while string.length > 0 {
            let last = (string.string as NSString).character(at: string.length - 1)
            if last == 10 || last == 13 {
                string.deleteCharacters(
                    in: NSRange(location: string.length - 1, length: 1)
                )
            } else {
                break
            }
        }
    }

    private static func headingFont(_ level: Int) -> UIFont {
        let style: UIFont.TextStyle = level <= 2 ? .title3 : .headline
        let base = UIFont.preferredFont(forTextStyle: style)
        let traits = base.fontDescriptor.symbolicTraits.union(.traitBold)
        if let descriptor = base.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: descriptor, size: base.pointSize)
        }
        return base
    }

    private static let inlineMarkers = CharacterSet(charactersIn: "*_`[<\\&~")

    static func attributed(_ value: String, font: UIFont, color: UIColor) -> NSAttributedString {
        // Plain prose is the norm. Parsing it as markdown costs far more than
        // copying attributes, and during streaming this runs for every frame.
        guard value.rangeOfCharacter(from: inlineMarkers) != nil else {
            return NSAttributedString(
                string: value,
                attributes: [.font: font, .foregroundColor: color]
            )
        }

        let source = inline(value)
        let result = NSMutableAttributedString()

        for run in source.runs {
            let fragment = String(source[run.range].characters)
            let intent = run.inlinePresentationIntent
            var runFont = font
            var runColor = color

            if intent?.contains(.code) == true {
                runFont = UIFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
                runColor = UIColor(AppTheme.accent)
            } else {
                var traits = font.fontDescriptor.symbolicTraits
                if intent?.contains(.stronglyEmphasized) == true {
                    traits.insert(.traitBold)
                }
                if intent?.contains(.emphasized) == true {
                    traits.insert(.traitItalic)
                }
                if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
                    runFont = UIFont(descriptor: descriptor, size: font.pointSize)
                }
            }

            var attributes: [NSAttributedString.Key: Any] = [
                .font: runFont,
                .foregroundColor: runColor
            ]
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = UIColor.systemBlue
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }

            result.append(NSAttributedString(string: fragment, attributes: attributes))
        }

        return result
    }

    private static func blocks(_ lines: [String]) -> [Block] {
        var result: [Block] = []
        var paragraph: [String] = []

        func flush() {
            if !paragraph.isEmpty {
                result.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph.removeAll()
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flush()
                result.append(.spacer)
            } else if let heading = heading(trimmed) {
                flush()
                result.append(.heading(level: heading.level, text: heading.text))
            } else if let bullet = bullet(trimmed) {
                flush()
                result.append(.bullet(marker: bullet.marker, text: bullet.text))
            } else if trimmed.hasPrefix("> ") {
                flush()
                result.append(.quote(String(trimmed.dropFirst(2))))
            } else {
                paragraph.append(line)
            }
        }

        flush()
        return result
    }

    private struct Heading {
        let level: Int
        let text: String
    }

    private struct Bullet {
        let marker: String
        let text: String
    }

    private static func heading(_ line: String) -> Heading? {
        var level = 0
        for character in line {
            if character == "#" {
                level += 1
            } else {
                break
            }
        }
        guard level > 0, level <= 6 else { return nil }
        let rest = line.dropFirst(level)
        guard rest.hasPrefix(" ") else { return nil }
        let value = rest.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        return Heading(level: level, text: value)
    }

    private static func bullet(_ line: String) -> Bullet? {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            return Bullet(marker: "•", text: String(line.dropFirst(2)))
        }
        var digits = ""
        for character in line {
            if character.isNumber {
                digits.append(character)
            } else {
                break
            }
        }
        if !digits.isEmpty {
            let rest = line.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                return Bullet(marker: digits + ".", text: String(rest.dropFirst(2)))
            }
        }
        return nil
    }

    static func inline(_ value: String) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        options.failurePolicy = .returnPartiallyParsedIfPossible

        var string = (try? AttributedString(markdown: value, options: options)) ?? AttributedString(value)

        let runs = string.runs.map { run in
            (run.range, run.inlinePresentationIntent, run.link)
        }

        for (range, intent, link) in runs {
            if intent?.contains(.code) == true {
                string[range].font = .system(.body, design: .monospaced)
                string[range].foregroundColor = AppTheme.accent
            }
            if link != nil {
                string[range].foregroundColor = .blue
                string[range].underlineStyle = .single
            }
        }
        return string
    }

    private static func parse(_ text: String) -> [Segment] {
        var result: [Segment] = []
        var buffer = ""

        func flush() {
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result.append(.prose(buffer))
            }
            buffer = ""
        }

        var remaining = Substring(text)
        while !remaining.isEmpty {
            guard let fence = remaining.range(of: "```") else {
                buffer.append(contentsOf: remaining)
                break
            }

            buffer.append(contentsOf: remaining[remaining.startIndex..<fence.lowerBound])
            flush()

            var rest = remaining[fence.upperBound...]
            var language = ""
            if let newline = rest.firstIndex(of: "\n") {
                language = String(rest[rest.startIndex..<newline])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                rest = rest[rest.index(after: newline)...]
            }

            guard let closing = rest.range(of: "```") else {
                result.append(.code(language: language, code: String(rest)))
                remaining = Substring("")
                break
            }

            result.append(.code(language: language, code: String(rest[rest.startIndex..<closing.lowerBound])))
            remaining = rest[closing.upperBound...]
        }

        flush()
        return result.isEmpty ? [.prose(text)] : result
    }
}
