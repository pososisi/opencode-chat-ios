import SwiftUI
import UIKit

struct MarkdownText: View {
    let text: String

    private enum Segment {
        case prose(String)
        case code(language: String, code: String)
    }

    private var segments: [Segment] {
        Self.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .prose(let value):
                    prose(value)
                case .code(let language, let code):
                    codeBlock(language: language, code: code)
                }
            }
        }
    }

    private enum Block {
        case spacer
        case heading(level: Int, text: String)
        case bullet(marker: String, text: String)
        case quote(String)
        case paragraph(String)
    }

    @ViewBuilder
    private func prose(_ raw: String) -> some View {
        let blocks = Self.blocks(raw.components(separatedBy: "\n"))
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .spacer:
            Color.clear.frame(height: 3)
        case .heading(let level, let text):
            let font = Self.headingFont(level)
            SelectableText(
                text: Self.attributed(text, font: font, color: .label),
                font: font,
                color: .label
            )
            .padding(.top, level <= 2 ? 4 : 2)
        case .bullet(let marker, let text):
            HStack(alignment: .top, spacing: 7) {
                Text(marker)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(minWidth: 14, alignment: .trailing)
                SelectableText(
                    text: Self.attributed(text, font: Self.bodyFont, color: .label),
                    font: Self.bodyFont,
                    color: .label
                )
            }
            .padding(.leading, 2)
        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                Capsule()
                    .fill(AppTheme.accent.opacity(0.5))
                    .frame(width: 3)
                SelectableText(
                    text: Self.attributed(text, font: Self.bodyFont, color: .secondaryLabel),
                    font: Self.bodyFont,
                    color: .secondaryLabel
                )
            }
            .padding(.vertical, 1)
        case .paragraph(let text):
            SelectableText(
                text: Self.attributed(text, font: Self.bodyFont, color: .label),
                font: Self.bodyFont,
                color: .label
            )
        }
    }

    static let bodyFont = UIFont.preferredFont(forTextStyle: .body)
    static let codeFont = UIFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)

    private static func headingFont(_ level: Int) -> UIFont {
        let style: UIFont.TextStyle = level <= 2 ? .title3 : .headline
        let base = UIFont.preferredFont(forTextStyle: style)
        let traits = base.fontDescriptor.symbolicTraits.union(.traitBold)
        if let descriptor = base.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: descriptor, size: base.pointSize)
        }
        return base
    }

    static func attributed(_ value: String, font: UIFont, color: UIColor) -> NSAttributedString {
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

    private func codeBlock(language: String, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Button {
                    UIPasteboard.general.string = code
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Скопировать код")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.05))

            ScrollView(.vertical, showsIndicators: true) {
                SelectableText(
                    text: NSAttributedString(
                        string: code,
                        attributes: [
                            .font: Self.codeFont,
                            .foregroundColor: UIColor.label
                        ]
                    ),
                    font: Self.codeFont,
                    color: .label
                )
                .padding(10)
            }
            .frame(maxHeight: 360)
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
        )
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
