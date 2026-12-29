"""Static regression: native menus/catalog Lists are keyed by visible content, not live telemetry.

These tests validate the actual production entrypoints; physical scrolling and
menu behavior still require a real iPhone UI test on iOS 16/26.
"""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def view(file):
    return (root / "Sources/Views" / file).read_text()

stable = view("StableMenuContent.swift")
assert "Content: View>: View, Equatable" in stable
assert "lhs.snapshot == rhs.snapshot" in stable
assert "var body: some View { content() }" in stable
assert "@ObservedObject" not in stable and "@EnvironmentObject" not in stable
assert "leftID < rightID" in stable
assert "UUID(" not in stable and "Date(" not in stable and "hashValue" not in stable

chat = view("ChatView.swift")
header_key = chat.split("private var chatMenuSnapshot:", 1)[1].split("private var topBar:", 1)[0]
for field in ("store.menuReceiptScope", "activeID", "currentSession.model", "currentSession.agent",
              "modelRows", "providerNames", "availableModelVariants", "isBusy", "planByDefault"):
    assert field in header_key, field
for field in ("messagesBySession", "progressBySession", ".latency", ".reachable", "windows", "UUID(", "Date("):
    assert field not in header_key, field
assert "StableMenuContent(snapshot: chatMenuSnapshot)" in chat
assert "let fresh = sessionModels.first(where:" in chat

codex = view("CodexModelsView.swift")
key = codex.split("private var menuSnapshot:", 1)[1].split("var body: some View", 1)[0]
for field in ("api.menuReceiptScope", "chatScope", "api.engineID", "api.model", "hermesModels",
              "hermesProviders", "regularModels", "api.effort", "api.fast", "readOnly",
              "nativeMode.rawValue", "locked", "accessLocked"):
    assert field in key, field
for field in ("api.reachable", "api.windows", "api.limitsUpdated", "api.buildWatch", "UUID(", "Date("):
    assert field not in key, field
assert "StableMenuContent(snapshot: menuSnapshot)" in codex
assert "StableMenuContent(snapshot: catalogSnapshot(groups))" in codex
assert "api.hiddenIDs(for: group.card.id)" in codex
assert "StableMenuContent(snapshot: MenuContentSnapshot(api.menuReceiptScope," in codex
assert "group.models.map { [$0.id, $0.title] }" in codex

for file in ("ModelsView.swift", "ProviderAPIsView.swift", "OmniRouteProviderListView.swift",
             "ProjectDetailView.swift", "ChatsView.swift", "CodexDesk.swift"):
    source = view(file)
    assert "StableMenuContent(snapshot:" in source, file
    assert "}.equatable()" in source, file
assert "store.isModelEnabled($0)" in view("ModelsView.swift")
assert r"group.models, id: \.uniqueKey" in view("ModelsView.swift")
assert "ForEach(group.models)" in codex
assert 'chatScope: id + "|" + currentFolder' in view("CodexDesk.swift")

main_integration = view("BuildCenter.swift")
project_menu = main_integration.split("struct ProjectIntegrationMenu: View", 1)[1].split("struct ProjectIntegrationSheet", 1)[0]
assert "let snapshot: ProjectIntegrationMenuState.Snapshot" in project_menu
assert "@ObservedObject" not in project_menu
assert "if next != self.snapshot { self.snapshot = next }" in main_integration
assert "menuContent(for: selectedProject)" in view("ChatsView.swift")
assert "menuContent(for: selectedIntegrationProject)" in view("CodexDesk.swift")
picker = view("ModelPickerView.swift")
assert "menuNameOrder($0.name, $0.uniqueKey" in picker
assert "menuNameOrder($0.title, $0.id" in picker
assert r"ForEach(group.models, id: \.uniqueKey)" in picker
print("Stable menu snapshots: engine/profile/chat scopes, selection, visible catalog, provider mutations, deterministic order, no telemetry keys")
