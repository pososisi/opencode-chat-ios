import Foundation

/// A pipe table is a separate block, never an inline Markdown paragraph.
/// This parser deliberately requires a real header/separator pair so ordinary
/// pipes and horizontal rules don't turn into tables.
struct MarkdownTable: Equatable {
    enum Alignment: Equatable {
        case leading, center, trailing
    }

    let headers: [String]
    let alignments: [Alignment]
    let rows: [[String]]

    static func parse(_ lines: [String], at start: Int) -> (table: MarkdownTable, next: Int)? {
        guard start >= 0, start + 1 < lines.count,
              let headers = splitRow(lines[start]), headers.count >= 2,
              let separators = splitRow(lines[start + 1]), separators.count == headers.count else { return nil }

        let alignments = separators.compactMap(separatorAlignment)
        guard alignments.count == headers.count else { return nil }

        var rows: [[String]] = []
        var next = start + 2
        while next < lines.count, let cells = splitRow(lines[next]), cells.count <= headers.count {
            // A short row can occur as text streams in or contain empty cells.
            // Retain its visible content; a longer malformed row remains prose.
            rows.append(cells + Array(repeating: "", count: headers.count - cells.count))
            next += 1
        }
        return (MarkdownTable(headers: headers, alignments: alignments, rows: rows), next)
    }

    private static func separatorAlignment(_ raw: String) -> Alignment? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        let leading = value.hasPrefix(":")
        let trailing = value.hasSuffix(":")
        var hyphens = value
        if leading { hyphens.removeFirst() }
        if trailing && !hyphens.isEmpty { hyphens.removeLast() }
        guard hyphens.count >= 3, hyphens.allSatisfy({ $0 == "-" }) else { return nil }
        if leading && trailing { return .center }
        return trailing ? .trailing : .leading
    }

    /// Split only unescaped pipes outside code spans. Preserve the cell's
    /// Markdown so emphasis, links and inline code are rendered normally.
    private static func splitRow(_ raw: String) -> [String]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let chars = Array(trimmed)
        var cells: [String] = []
        var cell = ""
        var codeFence = 0
        var sawPipe = false
        var endsWithPipe = false
        var index = 0

        while index < chars.count {
            let char = chars[index]
            if char == "\\" && index + 1 < chars.count {
                cell.append(char)
                cell.append(chars[index + 1])
                index += 2
                endsWithPipe = false
                continue
            }
            if char == "`" {
                var end = index + 1
                while end < chars.count && chars[end] == "`" { end += 1 }
                let length = end - index
                if codeFence == 0 { codeFence = length }
                else if codeFence == length { codeFence = 0 }
                cell.append(contentsOf: chars[index..<end])
                index = end
                endsWithPipe = false
                continue
            }
            if char == "|" && codeFence == 0 {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
                sawPipe = true
                endsWithPipe = true
            } else {
                cell.append(char)
                endsWithPipe = false
            }
            index += 1
        }
        guard sawPipe else { return nil }
        cells.append(cell.trimmingCharacters(in: .whitespaces))
        if chars.first == "|" { cells.removeFirst() }
        if endsWithPipe && !cells.isEmpty { cells.removeLast() }
        return cells.isEmpty ? nil : cells
    }
}
