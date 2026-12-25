"""Regression checks for per-card reveal geometry and native List groups."""
from pathlib import Path

root = Path(__file__).resolve().parents[1] / "Sources/Views"
shared = (root / "WorkspaceChatPrint.swift").read_text()
for filename in ("ChatsView.swift", "CodexDesk.swift"):
    source = (root / filename).read_text()
    hidden, live = source.split("} else if !chatPrint.displaysRows(reduceMotion: reduceMotion) {", 1)[1].split("                } else {", 1)
    assert "WorkspaceChatPrintPlaceholder(state: $chatPrint, id:" in hidden
    assert ".listRowBackground(Color.clear)" in hidden
    assert ".listRowSeparator(.hidden)" in hidden
    assert "Button" not in hidden and ".swipeActions" not in hidden and ".contextMenu" not in hidden
    live = live.split("            } header:", 1)[0]
    assert "Button" in live and ".swipeActions" in live
    assert live.index(".swipeActions") < live.index(".listRowBackground(WorkspaceChatPrintCardBackground())")
    assert ".listRowInsets(WorkspaceChatPrintLayout.insets)" in hidden and ".listRowInsets(WorkspaceChatPrintLayout.insets)" in live
    assert "WorkspaceChatPrintRow" not in source
    assert "rows: printRows, state: $chatPrint" in source
    assert ".scrollDisabled(canRevealChats && !chatPrint.displaysRows" in source
    assert "chatPrint.settleImmediately()" in source

assert ".hidden()" in shared and "reduceMotion || revealed" in shared
assert "transaction.disablesAnimations = true" in shared
assert "next.revealed = true" in shared and "next.printing = false" in shared
assert "rowFrames[id] = frame" in shared
assert "measured[row.id]" in shared and "cardFrame.intersects(viewport)" in shared
assert "for index in flights.indices" in shared
assert "progress = CGFloat(index + 1)" in shared
assert "Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))" in shared
assert "max(0, min(1, progress - CGFloat(index)))" in shared
assert ".background { WorkspaceChatPrintCardBackground() }" in shared
assert shared.index(".background { WorkspaceChatPrintCardBackground() }") < shared.index(".position(x: target.midX, y: y)")
assert "target.width, height: target.height" in shared and "target.midY - startY" in shared
assert "next.settleImmediately()" in shared

# For differently sized rows, a progress step moves only the current card
# in exact vertical alignment; other rows are fixed at start/end.
def fraction(progress, index):
    return max(0, min(1, progress - index))
viewport = 740
targets = [(156, 62), (232, 84), (308, 52)]
for index in range(len(targets)):
    for progress in [index, index + .5, index + 1]:
        for row, (mid_y, height) in enumerate(targets):
            start = viewport + height / 2
            position = start + (mid_y - start) * fraction(progress, row)
            if row < index:
                assert position == mid_y
            elif row > index:
                assert position - height / 2 >= viewport
            else:
                assert mid_y <= position <= start
                if progress == index + 1:
                    assert position == mid_y
print("Chat print: separate measured targets, sequential one-card motion, shared backing, transparent placeholders, atomic native handoff")
