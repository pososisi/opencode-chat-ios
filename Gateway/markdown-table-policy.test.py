"""Ensure all engines use shared table rendering; parser fixtures run in Swift CI."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
md = (root / "Sources/Views/MarkdownText.swift").read_text()
parser = (root / "Sources/Models/MarkdownTable.swift").read_text()
chat = (root / "Sources/Views/ChatView.swift").read_text()
codex = (root / "Sources/Views/CodexDesk.swift").read_text()
assert "case table(MarkdownTable)" in md
assert "case .table(let table):" in md and "MarkdownTableView(table: table)" in md
assert "appendProseSegments(buffer, to: &result)" in md
assert "MarkdownTable.parse(lines, at: index)" in md
assert "ScrollView(.horizontal, showsIndicators: true)" in md
assert "MarkdownText.inline(values[index])" in md and "table.alignments[index]" in md
assert "headers.count >= 2" in parser and "separators.count == headers.count" in parser
assert "hyphens.count >= 3" in parser and "codeFence == 0" in parser
assert "MarkdownText(text: rendered)" in chat
assert "MessageBubble(isUser: false" in codex
assert "build/markdown-table-test" in (root / "codemagic.yaml").read_text()
print("Markdown table rendering shared by OpenCode and gateway engines; Swift fixture queued for next CI")
