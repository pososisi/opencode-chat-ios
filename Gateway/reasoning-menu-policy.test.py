"""Each chat exposes one depth picker and a separate advertised speed control."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(p): return (root/p).read_text()
codex=read("Sources/Views/CodexModelsView.swift").split("struct CodexModelMenu:",1)[1]
levels=codex.split("if !levels.isEmpty {",1)[1].split("if api.supportsFast {",1)[0]
assert 'modelMenu.item("reasoning", ReasoningDepth.title' in levels and "action: openReasoningSlider" in levels
assert "ForEach(levels" not in levels and ".submenu(" not in levels
speed=codex.split("if api.supportsFast {",1)[1].split("tree.section { access",1)[0]
assert 'modelMenu.item("speed.toggle"' in speed and "checked: enabled" in speed and "api.setFast(!enabled)" in speed and ".submenu(" not in speed
assert "api.levels.contains(value)" in codex
chat=read("Sources/Views/ChatView.swift")
other=chat.split("private var otherVariants:",1)[1].split("private func openReasoningSlider",1)[0]
assert "!$0.isFast && !depths.contains($0.id)" in other
assert "private var fastVariants: [ModelVariant]" in chat
control=chat.split("private func fastModeControl(",1)[1].split("private var chatMenu:",1)[0]
assert "faster.count == 1, normal.count == 1" in control
assert "fastVariants.count == 1" in control and 'tree.item("speed.toggle"' in control and 'tree.item("speed.variant.toggle"' in control
assert "checked: active" in control and "selectSpeed(active ? baseModel : fastModel)" in control
assert "selectFastVariant(active ? nil : variant.id)" in control
assert "for variant in fastVariants" in control and "for model in speedModels" in control
menu=chat.split("private var chatMenu:",1)[1].split("private func ",1)[0]
assert "fastModeControl" in menu and "action: openReasoningSlider" in menu
assert "ForEach(reasoningVariants" not in menu and "for variant in reasoningVariants" not in menu and "omniRoutePriorityReady" in menu
assert "fastModeActive" in chat and "note: selectedFastVariant ?" in chat
print("One depth slider, independent advertised speed, native exclusive variants, FREE priorities preserved")
