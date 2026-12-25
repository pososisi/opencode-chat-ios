"""Each chat exposes one depth picker and a separate advertised speed control."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(p): return (root/p).read_text()
codex=read("Sources/Views/CodexModelsView.swift").split("struct CodexModelMenu:",1)[1]
levels=codex.split("if !levels.isEmpty {",1)[1].split("if api.supportsFast {",1)[0]
assert "Button(action: openReasoningSlider)" in levels
assert "ForEach(levels" not in levels and "Menu {" not in levels
speed=codex.split("if api.supportsFast {",1)[1].split("Divider()",1)[0]
assert "Toggle(isOn: Binding" in speed and "api.setFast(value)" in speed and "Menu {" not in speed
assert "api.levels.contains(value)" in codex
chat=read("Sources/Views/ChatView.swift")
other=chat.split("private var otherVariants:",1)[1].split("private func openReasoningSlider",1)[0]
assert "!$0.isFast && !depths.contains($0.id)" in other
assert "private var fastVariants: [ModelVariant]" in chat
control=chat.split("private var fastModeControl:",1)[1].split("private var chatMenu:",1)[0]
assert "faster.count == 1, normal.count == 1" in control
assert "fastVariants.count == 1" in control and "Toggle(isOn:" in control
assert "ForEach(fastVariants)" in control and "ForEach(speedModels" in control
menu=chat.split("private var chatMenu:",1)[1].split("private func ",1)[0]
assert "fastModeControl" in menu and "Button(action: openReasoningSlider)" in menu
assert "ForEach(reasoningVariants" not in menu and "omniRoutePriorityReady" in menu
assert "fastModeActive" in chat and "note: selectedFastVariant ?" in chat
print("One depth slider, independent advertised speed, native exclusive variants, FREE priorities preserved")
