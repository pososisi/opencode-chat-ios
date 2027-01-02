import SwiftUI
import UIKit

struct MarkdownText: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text }
    @Environment(\.paletteRevision) private var paletteRevision
    let text: String

    var body: some View {
        let _ = paletteRevision
        let segments = Self.parsed(text)

        VStack(alignment: .leading, spacing: 10) {
            ForEach(segments.indices, id: \.self) { index in
                switch segments[index] {
                case .prose(let value):
                    ProseText(text: value).equatable()
                case .code(let language, let code):
                    CodeBlockView(language: language, code: code).equatable()
                case .table(let table):
                    MarkdownTableView(table: table).equatable()
                }
            }
        }
    }

    private enum Segment {
        case prose(String)
        case code(language: String, code: String)
        case table(MarkdownTable)
    }

    private final class SegmentBox: NSObject {
        let value: [Segment]
        init(_ value: [Segment]) { self.value = value }
    }

    // Theme-independent structure can survive scroll and palette updates.
    // Streaming snapshots and exceptionally large messages must not grow
    // this cache indefinitely.
    private static let segmentCache: NSCache<NSString, SegmentBox> = {
        let cache = NSCache<NSString, SegmentBox>()
        cache.countLimit = 192
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    private static func parsed(_ text: String) -> [Segment] {
        let key = text as NSString
        if let cached = segmentCache.object(forKey: key) { return cached.value }
        let segments = parse(text)
        let cost = key.length * 4 + segments.count * 64
        if cost <= 512 * 1024 {
            segmentCache.setObject(SegmentBox(segments), forKey: key, cost: cost)
        }
        return segments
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

    private static let cache: NSCache<NSString, NSAttributedString> = {
        let cache = NSCache<NSString, NSAttributedString>()
        cache.countLimit = 160
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    fileprivate static func composed(_ text: String) -> NSAttributedString {
        let theme = ThemeStore.shared
        let key = "\(theme.revision)|\(theme.accentID)|\(theme.customHex ?? "")|\(text)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let result = NSMutableAttributedString()

        for segment in parsed(text) {
            switch segment {
            case .prose(let value):
                appendProse(value, to: result)
            case .code(let language, let code):
                appendCode(language: language, code: code, to: result)
            case .table(let table):
                // Accessible plain-text fallback for a composed text run.
                appendProse(([table.headers] + table.rows).map { $0.joined(separator: "  •  ") }.joined(separator: "\n"), to: result)
            }
        }

        trimTrailingNewlines(result)
        // The UI must never mutate the instance retained in our cache.
        let immutable = NSAttributedString(attributedString: result)
        let cost = result.length * 8 + key.length * 2
        if cost <= 1024 * 1024 { cache.setObject(immutable, forKey: key, cost: cost) }
        return immutable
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

    private final class InlineBox: NSObject {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    private static let inlineCache: NSCache<NSString, InlineBox> = {
        let cache = NSCache<NSString, InlineBox>()
        cache.countLimit = 384
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    static func inline(_ value: String) -> AttributedString {
        let theme = ThemeStore.shared
        let key = "\(theme.revision)|\(theme.accentID)|\(theme.customHex ?? "")|\(value)" as NSString
        if let cached = inlineCache.object(forKey: key) { return cached.value }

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
        let cost = key.length * 8 + 64
        if cost <= 256 * 1024 {
            inlineCache.setObject(InlineBox(string), forKey: key, cost: cost)
        }
        return string
    }

    private static func appendProseSegments(_ text: String, to result: inout [Segment]) {
        let lines = text.components(separatedBy: "\n")
        var pending: [String] = []
        func flushProse() {
            let value = pending.joined(separator: "\n")
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(.prose(value))
            }
            pending.removeAll()
        }
        var index = 0
        while index < lines.count {
            if lines[index].contains("|"), let parsed = MarkdownTable.parse(lines, at: index) {
                flushProse()
                result.append(.table(parsed.table))
                index = parsed.next
            } else {
                pending.append(lines[index])
                index += 1
            }
        }
        flushProse()
    }

    private static func parse(_ text: String) -> [Segment] {
        var result: [Segment] = []
        var buffer = ""

        func flush() {
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                appendProseSegments(buffer, to: &result)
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

/// One run of regular message text. Kept separate from code blocks so a fence
/// becomes a real card instead of a few lines with a painted background.
private struct ProseText: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.text == rhs.text }
    @Environment(\.paletteRevision) private var paletteRevision
    let text: String

    var body: some View {
        let _ = paletteRevision
        SelectableText(
            text: MarkdownText.composed(
                text.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            font: MarkdownText.bodyFont,
            color: .label
        )
    }
}

/// Native, scrollable table card. All rows share the same column widths;
/// content wraps inside cells, while wide tables scroll horizontally.
private struct MarkdownTableView: View, Equatable {
    @Environment(\.paletteRevision) private var paletteRevision
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.table == rhs.table }
    let table: MarkdownTable
    @ScaledMetric(relativeTo: .subheadline) private var narrowColumn: CGFloat = 112
    @ScaledMetric(relativeTo: .subheadline) private var wideColumn: CGFloat = 212
    @ScaledMetric(relativeTo: .subheadline) private var standardColumn: CGFloat = 154

    var body: some View {
        let _ = paletteRevision
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                row(table.headers, header: true, shaded: true)
                ForEach(table.rows.indices, id: \.self) { index in
                    Divider()
                        .overlay(Color.primary.opacity(0.07))
                    row(table.rows[index], header: false, shaded: index % 2 == 1)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .background(JuiceCardBackground(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ values: [String], header: Bool, shaded: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(values.indices, id: \.self) { index in
                Text(MarkdownText.inline(values[index]))
                    .font(header ? .subheadline.weight(.semibold) : .subheadline)
                    .foregroundStyle(header ? AppTheme.accent : Color.primary)
                    .multilineTextAlignment(textAlignment(index))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(width: width(index), alignment: alignment(index))
                    .accessibilityAddTraits(header ? .isHeader : [])
            }
        }
        .background(header ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(shaded ? 0.035 : 0))
    }

    private func width(_ index: Int) -> CGFloat {
        if table.headers.count == 2 {
            return index == 0 ? narrowColumn : wideColumn
        }
        return standardColumn
    }

    private func alignment(_ index: Int) -> SwiftUI.Alignment {
        switch table.alignments[index] {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func textAlignment(_ index: Int) -> TextAlignment {
        switch table.alignments[index] {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

/// A fenced code block rendered as its own card inside the message. Long lines
/// scroll horizontally instead of wrapping into ragged continuation rows, the
/// language is labelled, and the whole block can be copied in one tap.
private struct CodeBlockView: View, Equatable {
    @Environment(\.paletteRevision) private var paletteRevision
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.language == rhs.language && lhs.code == rhs.code }
    let language: String
    let code: String

    @State private var copied = false

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? "код" : language.lowercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .accentActionForeground()
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "Скопировано" : "Копировать код")
            }
            .padding(.horizontal, 10)
            .padding(.top, 7)
            .padding(.bottom, 1)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(CodeSyntaxHighlighter.highlighted(code, language: language))
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JuiceCardBackground(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
