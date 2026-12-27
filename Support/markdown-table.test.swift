import Foundation

@main
enum MarkdownTableTests {
    static func main() {
        let lines = [
            "Ниже перечислены доступные категории.",
            "| Категория | Что входит |",
            "|-----------|------------|",
            "| **Accounts** | Управление учётными записями и аутентификация |",
            "| **Search** | Веб-поиск и автоматизация браузера |",
            "",
            "Если нужна информация, дайте знать!"
        ]
        let parsed = MarkdownTable.parse(lines, at: 1)!
        precondition(parsed.table.headers == ["Категория", "Что входит"])
        precondition(parsed.table.rows == [
            ["**Accounts**", "Управление учётными записями и аутентификация"],
            ["**Search**", "Веб-поиск и автоматизация браузера"]
        ])
        precondition(parsed.next == 5)

        let formatting = MarkdownTable.parse([
            "Name | Value | Count",
            ":--- | :---: | ---:",
            #"A \| B | `x|y` | 42"#,
            "| **Bold** | [link](https://example.org) | |",
            "| partial",
            "Done"
        ], at: 0)!
        precondition(formatting.table.alignments == [.leading, .center, .trailing])
        precondition(formatting.table.rows[0] == [#"A \| B"#, "`x|y`", "42"])
        precondition(formatting.table.rows[1] == ["**Bold**", "[link](https://example.org)", ""])
        precondition(formatting.table.rows[2] == ["partial", "", ""])
        precondition(formatting.next == 5)

        precondition(MarkdownTable.parse(["A | B", "plain | text"], at: 0) == nil)
        precondition(MarkdownTable.parse(["A | B", "-- | ---"], at: 0) == nil)
        precondition(MarkdownTable.parse(["a | b | c", "---|---"], at: 0) == nil)
        let malformed = MarkdownTable.parse(["A | B", "--- | ---", "1 | 2 | 3", "Text"], at: 0)!
        precondition(malformed.table.rows.isEmpty && malformed.next == 2)
        print("Markdown tables: real header/separator, wrapped text, alignment, escaped pipes, inline code, incomplete and malformed rows")
    }
}
