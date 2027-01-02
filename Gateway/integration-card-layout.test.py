"""Keep grouped info cards continuous and refreshes out of the List rows."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
views = root / "Sources/Views"
def read(name):
    return (views / name).read_text()

catalog = read("CodexIntegrations.swift").split("private struct IntegrationCategoryView: View", 1)[1].split("private struct ResearchSettings: View", 1)[0]
memory = read("AgentMemoryCards.swift").split("struct AgentMemorySettings: View", 1)[1]
row = read("IntegrationServiceRow.swift")
# Dismiss still refreshes real state, but the spinner belongs to navigation,
# not to an extra temporary rounded section underneath the tab bar.
for screen in (catalog, memory):
    assert "onClose: { Task { await reload() } }" in screen
    assert "if loading { ProgressView().frame(maxWidth: .infinity) }" not in screen
    assert "ToolbarItem(placement: .navigationBarTrailing)" in screen
    assert "ProgressView().controlSize(.small)" in screen.split(".toolbar {",1)[1].split(".task",1)[0]
assert ".sheet(isPresented: $showing, onDismiss: onClose)" in row
assert ".refreshable { await reload() }" in catalog
assert ".refreshable { await reload(force: true) }" in memory
# Headers drawn inside grouped sections must not carry a second rounded
# background; the same group background must cover the other rows.
for file, next_section in (
    ("Context7Settings.swift", "            Section {\n                if busy"),
    ("BrowserDevelopmentCLISettings.swift", "            if installed { ManagedIntegrationToggle"),
    ("AgentSkillsSettings.swift", "            ForEach(groups.indices"),
):
    body = read(file).split("IntegrationDetailHeader(",1)[1].split(next_section,1)[0]
    assert "embeddedInSection: true)" in body, file
    assert body.rstrip().endswith("}.listRowBackground(AppTheme.cardBackground)"), file
# Existing single-card mode must still match list rows.
assert ".listRowBackground(embeddedInSection ? AppTheme.cardBackground : Color.clear)" in row
# Catch future mixed usage of the header with sibling rows. The dependency
# sheet is a ScrollView with individually rounded cards, not a List section.
for file in views.glob("*.swift"):
    source = file.read_text()
    for match in re.finditer(r"IntegrationDetailHeader\(", source):
        depth, idx = 1, match.end()
        quoted = escaped = False
        while idx < len(source) and depth:
            char = source[idx]
            if quoted:
                if escaped: escaped = False
                elif char == "\\": escaped = True
                elif char == '"': quoted = False
            elif char == '"': quoted = True
            elif char == "(": depth += 1
            elif char == ")": depth -= 1
            idx += 1
        assert depth == 0, file
        if not source[idx:].lstrip().startswith("}") and file.name != "IntegrationDependencyCard.swift":
            assert "embeddedInSection: true" in source[match.start():idx], file
print("Integration lists: refresh is outside row geometry; all mixed information headers use a continuous grouped card.")
