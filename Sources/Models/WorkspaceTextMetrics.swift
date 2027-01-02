import Foundation

/// An index for the editor's UTF-16 selection offsets. Rebuild only when the
/// document changes, not on cursor moves or unrelated SwiftUI invalidations.
struct WorkspaceTextMetrics {
    private let source: NSString
    private let breaks: [NSRange]
    private let ascii: Bool
    let byteCount: Int
    var lines: Int { breaks.count + 1 }

    init(_ text: String) {
        source = text as NSString
        byteCount = text.utf8.count
        ascii = text.utf8.allSatisfy { $0 < 0x80 }

        var ranges: [NSRange] = []
        if ascii {
            // ASCII code is the common case. CRLF is one Character/newline.
            var offset = 0
            for byte in text.utf8 {
                if byte == 0x0a, let previous = ranges.last,
                   previous.length == 1, NSMaxRange(previous) == offset,
                   source.character(at: previous.location) == 0x0d {
                    ranges[ranges.count - 1].length = 2
                } else if (0x0a...0x0d).contains(byte) {
                    ranges.append(NSRange(location: offset, length: 1))
                }
                offset += 1
            }
        } else {
            // Keep Character.isNewline semantics for Unicode line separators.
            var offset = 0
            for character in text {
                let length = character.utf16.count
                if character.isNewline {
                    ranges.append(NSRange(location: offset, length: length))
                }
                offset += length
            }
        }
        breaks = ranges
    }

    func position(atUTF16Offset selectionOffset: Int) -> (line: Int, column: Int) {
        let offset = max(0, min(selectionOffset, source.length))
        var lower = 0
        var upper = breaks.count
        // Number of complete newline characters before the selection.
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if NSMaxRange(breaks[middle]) <= offset { lower = middle + 1 }
            else { upper = middle }
        }
        if lower < breaks.count, breaks[lower].location < offset {
            // An unusual cursor inside CRLF: match NSString's prior prefix
            // calculation instead of treating the partial newline as text.
            let prefix = source.substring(to: offset)
            return (prefix.reduce(1) { $1.isNewline ? $0 + 1 : $0 },
                    (prefix.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last?.count ?? 0) + 1)
        }
        let start = lower > 0 ? NSMaxRange(breaks[lower - 1]) : 0
        let column = ascii ? offset - start + 1 :
            source.substring(with: NSRange(location: start, length: offset - start)).count + 1
        return (lower + 1, column)
    }
}
