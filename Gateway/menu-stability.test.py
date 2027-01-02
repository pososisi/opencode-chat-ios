"""Native menu anchors update only for changed semantic data, not polling.

The executable Foundation NativeMenuTree test is run by Codemagic; this
fixture verifies the actual SwiftUI/UIKit entrypoints use the same driver.
An iPhone remains necessary to verify native touch/appearance/presentation.
"""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def source(path): return (root / path).read_text()
def view(file): return source("Sources/Views/" + file)

stable = view("StableMenuContent.swift")
assert "Content: View>: View, Equatable" in stable
assert "lhs.snapshot == rhs.snapshot" in stable
assert "var body: some View { content() }" in stable
assert "@ObservedObject" not in stable and "@EnvironmentObject" not in stable
assert "leftID < rightID" in stable
assert "UUID(" not in stable and "Date(" not in stable and "hashValue" not in stable

tree = source("Sources/Models/NativeMenuTree.swift")
driver = tree.split("final class NativeMenuRevision",1)[1]
assert "actions = enabled ? tree.actionHandlers : [:]" in driver
assert "scopeGuard = enabled ? tree.scopeGuard : nil" in driver
assert "nodes != tree.nodes" in driver and "self.scope != scope" in driver and "self.enabled != enabled" in driver
perform = driver.split("func perform(",1)[1]
assert "guard self.generation == generation, let action = actions[id]," in perform
assert "scopeGuard?() != false else { return }" in perform
assert "action()" in perform
invalidate = driver.split("func invalidate()",1)[1].split("func perform(",1)[0]
assert "actions.removeAll()" in invalidate and "scopeGuard = nil" in invalidate
assert "scope = nil" in invalidate and "generation &+= 1" in invalidate
assert "func guarding(" in tree and "tree.scopeGuard = isCurrent" in tree
assert "tree.scopeGuard = { isCurrent() && previous() }" in tree
assert "if scopeGuard() { action() }" in tree and "materializeGuard()" in tree
submenu = tree.split("mutating func submenu(",1)[1].split("mutating func section(",1)[0]
assert submenu.index("guard enabled else {") < submenu.index("content(&child)")
assert "enabled: false, children: []" in submenu
bridge = view("PersistentNativeMenu.swift")
assert "UIButton(type: .custom)" in bridge and "button.showsMenuAsPrimaryAction = true" in bridge
assert "if changed {" in bridge and "button.menu = UIMenu(" in bridge
assert "driver.update(scope: scope, tree: tree, enabled: enabled)" in bridge
assert "dismantleUIView" in bridge and "revision.invalidate()" in bridge
assert ".overlay {" in bridge and "label()" in bridge
assert "UUID(" not in bridge and "Date(" not in bridge
assert "NativeMenuTree.swift Support/native-menu-tree.test.swift" in source("codemagic.yaml")

chat = view("ChatView.swift")
header = chat.split("private var chatMenuScope:", 1)[1].split("private var bottomInset:", 1)[0]
assert "store.menuReceiptScope" in header and "activeID" in header
assert "PersistentNativeMenu(scope: chatMenuScope, tree: chatMenu," in header
assert 'ChatHeaderButtonGlyph(symbol: "ellipsis")' in header
assert "let fresh = scopedSessionModels.first(where:" in chat and "return tree.guarding { chatMenuScope == scope }" in chat
refresh = chat.split("private func refreshSessionModels()",1)[1].split("    @State",1)[0]
assert "if sessionModelScope != scope" in refresh and "if sessionModels != models" in refresh
assert "scope == modelCatalogueScope" in refresh and "!Task.isCancelled" in refresh

codex = view("CodexModelsView.swift")
live = codex.split("struct CodexModelMenu:",1)[1]
assert "PersistentNativeMenu(scope: reviewerScope, tree: chatMenuTree," in live
assert 'ChatHeaderButtonGlyph(symbol: "ellipsis")' in live
assert "return tree.guarding { reviewerScope == scope && actionScopeIsCurrent() }" in live
menu = live.split("private var chatMenuTree:",1)[1].split("var body: some View",1)[0]
for field in ("api.engineID", "roleMenu(\"main\"", "roleMenu(\"reviewer\"", "api.supportsFast", "api.fast", "readOnly", "nativeMode", "locked", "accessLocked"):
    assert field in menu, field
for field in ("api.reachable", "api.windows", "api.limitsUpdated", "api.buildWatch", "UUID(", "Date("):
    assert field not in menu, field
review = live.split("private func loadReviewers()",1)[1].split("private func modelChoices",1)[0]
assert "if reviewerLoadedScope != scope {" in review
assert "reviewerScope == scope, reviewerLoadID == operation" in review
assert "if roleOptions != nextOptions { roleOptions = nextOptions }" in review
assert "if reviewerOptions != next { reviewerOptions = next }" in review
assert "if roleDefaults != nextDefaults { roleDefaults = nextDefaults }" in review
assert "if !roleCatalogueAvailable" in review
assert "guard available else {" in review and "A failed probe is not a catalogue result" in review
assert "StableMenuContent(snapshot: catalogSnapshot(groups))" in codex
assert "api.hiddenIDs(for: group.card.id)" in codex
assert "group.models.map { [$0.id, $0.title] }" in codex

for file in ("ModelsView.swift", "ProviderAPIsView.swift", "OmniRouteProviderListView.swift",
             "ProjectDetailView.swift", "ChatsView.swift", "CodexDesk.swift", "WorkspaceFileEditor.swift"):
    s = view(file)
    assert "StableMenuContent(snapshot:" in s, file
    assert "}.equatable()" in s, file
assert "store.isModelEnabled($0)" in view("ModelsView.swift")
assert r"group.models, id: \.uniqueKey" in view("ModelsView.swift")
assert "PersistentNativeMenu(scope: scope, tree: tree" in view("ModelsView.swift")
assert "PersistentNativeMenu(scope: scope, tree: tree" in view("ProviderAPIsView.swift")
assert "ForEach(group.models)" in codex
desk = view("CodexDesk.swift")
assert 'chatScope: id + "|" + currentFolder' in desk
assert "actionScopeIsCurrent:" in desk and "id == menuChat && selection == menuOpening" in desk
assert "@State private var readInternals = DeskReadInternals()" in desk
assert "@State private var readReceipt" not in desk
assert "if active != nextActive { active = nextActive }" in desk

app = source("Sources/Stores/AppStore.swift")
catalog = app.split("private func publishCatalog(",1)[1].split("func refreshAll()",1)[0]
assert "if self.providers != providers" in catalog and "if self.models != models" in catalog
assert "if defaultModel != loadedDefault" in catalog
assert "request == catalogRefreshGeneration" in app
gateway = source("Sources/Network/CodexGateway.swift")
choice = gateway.split("private func applyChoice(",1)[1].split("private func persistSelection(",1)[0]
assert "if model != value.model" in choice and "if effort != value.effort" in choice and "if fast != value.fast" in choice
assert "if !NSArray(array: models).isEqual(NSArray(array: fetched))" in gateway

main_integration = view("BuildCenter.swift")
project_menu = main_integration.split("struct ProjectIntegrationMenu {", 1)[1].split("struct ProjectIntegrationSheet", 1)[0]
assert "let snapshot: ProjectIntegrationMenuState.Snapshot" in project_menu
assert "@ObservedObject" not in project_menu
assert "if next != self.snapshot { self.snapshot = next }" in main_integration
assert "ProjectIntegrationMenu(project: selectedProject" in view("ChatsView.swift")
assert "ProjectIntegrationMenu(project: selectedIntegrationProject" in desk
assert "func append(to tree: inout NativeMenuTree)" in project_menu
assert "tree.submenu(githubTitle" in project_menu and "section.submenu(codemagicTitle" in project_menu
assert "section.item" in view("ChatsView.swift") and "WorkspaceChatSortMenu(sort: $chatSort, pinnedOnly: $pinnedOnly).append(to:" in desk

# All visible tap-to-open menus share the UIKit anchor/semantic revision; only
# standard long-press context interactions remain SwiftUI, isolated by row.
import re
for path in (root / "Sources/Views").glob("*.swift"):
    contents = re.sub(r"(?m)^\s*//.*$", "", path.read_text())
    assert not re.search(r"\bMenu\s*[({]|\.pickerStyle\(\.menu\)", contents), path.name
for file in ("ChatsView.swift", "CodexDesk.swift", "ProjectDetailView.swift", "WorkspaceFileEditor.swift"):
    s = view(file)
    assert ".contextMenu {" in s and "StableMenuContent(snapshot: MenuContentSnapshot(" in s
    assert "EngineRegistry.shared.activeProfile?.id == profile" in s
for file in ("FilesTabView.swift", "CodexTools.swift", "TerminalTabView.swift", "WorkspaceFileEditor.swift",
             "GitHubSettingsView.swift", "AgentActionCards.swift", "VoiceView.swift", "SteelBrowserCard.swift",
             "IntegrationCredentialControls.swift", "BuildCenter.swift", "AgentMemoryCards.swift"):
    s = view(file)
    assert "PersistentNativeMenu(" in s, file
assert "currentScope() == scope" in stable and "persistentChoiceMenu<Item: Identifiable" in stable
assert "persistentValuePicker<Value: Hashable>" in stable
for file in ("VoiceSettingsView.swift", "OpenAIVoiceSettings.swift", "SupertonicVoiceSettings.swift", "AzureSpeechVoiceSettings.swift",
             "ElevenLabsVoiceSettings.swift", "AppleVoiceSettings.swift", "DiagnosticsView.swift", "BuildCenter.swift"):
    assert "persistentValuePicker(scope:" in view(file), file
# Remain only inline/segmented pickers, never implicit menu-style List pickers.
for path in (root / "Sources/Views").glob("*.swift"):
    contents = re.sub(r"(?m)^\s*//.*$", "", path.read_text())
    assert len(re.findall(r"\bPicker\(", contents)) == len(re.findall(r"\.pickerStyle\(\.(?:inline|segmented)\)", contents)), path.name
for file in ("GroqSettingsView.swift", "DeepgramSettingsView.swift", "SpeechmaticsSettingsView.swift", "CustomProviderView.swift"):
    assert "persistentChoiceMenu(scope:" in view(file), file
picker_panel = view("ProjectPickerPanel.swift")
assert "presentedContent = content" in picker_panel and ".frame(width: presentedWidth)" in picker_panel
assert ".onChange(of: scope) { _ in expanded = false }" in picker_panel
assert "guard isCurrent(), visibleProjects.contains" in view("ChatsView.swift")
assert "guard isCurrent(), projects.contains(path)" in desk

picker = view("ModelPickerView.swift")
assert "menuNameOrder($0.name, $0.uniqueKey" in picker
assert "menuNameOrder($0.title, $0.id" in picker
assert 'section.item("model." + model.uniqueKey' in picker
print("Native menu revisions, poll isolation, latest validated actions, same-scope catalogue refresh and shared menu stability")
