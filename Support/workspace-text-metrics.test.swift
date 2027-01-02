import Foundation

@main struct WorkspaceTextMetricsTests {
    static func legacy(_ text: String, _ offset: Int) -> (Int, Int, Int, Int) {
        let ns = text as NSString
        let prefix = ns.substring(to: min(offset, ns.length))
        return (prefix.reduce(1) { $1.isNewline ? $0 + 1 : $0 },
                (prefix.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last?.count ?? 0) + 1,
                text.reduce(1) { $1.isNewline ? $0 + 1 : $0 },
                text.utf8.count)
    }

    static func main() {
        for text in ["", "hello", "a\nb\n", "\n\r\r\n\u{000B}\u{000C}", "Код\r\nТест", "é\u{0085}🧑‍💻\u{2028}🇺🇦\u{2029}e\u{0301}\n"] {
            let index = WorkspaceTextMetrics(text)
            var offsets = [0, (text as NSString).length]
            // Include CRLF interiors and only valid scalar boundaries on Linux.
            var offset = 0
            for scalar in text.unicodeScalars { offset += scalar.utf16.count; offsets.append(offset) }
            for offset in offsets {
                let actual = index.position(atUTF16Offset: offset)
                let expected = legacy(text, offset)
                precondition(actual.line == expected.0 && actual.column == expected.1 &&
                    index.lines == expected.2 && index.byteCount == expected.3,
                    "\(text.debugDescription) at \(offset): \(actual) != \(expected)")
            }
        }
        let document = String(repeating: "let example = 1234567890 // test\n", count: 5000)
        let offsets = (0..<500).map { ($0 * 1379) % (document as NSString).length }
        let t0 = Date()
        var oldChecksum = 0
        for offset in offsets {
            let value = legacy(document, offset)
            oldChecksum += value.0 + value.1 + value.2 + value.3
        }
        let oldTime = Date().timeIntervalSince(t0)
        let t1 = Date()
        let index = WorkspaceTextMetrics(document)
        var newChecksum = 0
        for offset in offsets {
            let value = index.position(atUTF16Offset: offset)
            newChecksum += value.line + value.column + index.lines + index.byteCount
        }
        let newTime = Date().timeIntervalSince(t1)
        precondition(oldChecksum == newChecksum)
        print(String(format: "Workspace cursor index: 500 selections, legacy %.3fs, indexed %.3fs", oldTime, newTime))
    }
}
