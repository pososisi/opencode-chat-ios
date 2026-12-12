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
            Text(Self.inline(text))
                .font(.system(level <= 2 ? .title3 : .headline, weight: .bold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.top, level <= 2 ? 4 : 2)
        case .bullet(let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(marker)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(minWidth: 14, alignment: .trailing)
                Text(Self.inline(text))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.leading, 2)
        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                Capsule()
                    .fill(AppTheme.accent.opacity(0.5))
                    .frame(width: 3)
                Text(Self.inline(text))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 1)
        case .paragraph(let text):
            Text(Self.inline(text))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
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
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
