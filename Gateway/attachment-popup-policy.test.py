from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(p): return (root / p).read_text()
menu = read("Sources/Views/ComposerAttachmentMenu.swift")
gateway = read("Sources/Views/CodexDesk.swift")
open_code = read("Sources/Views/ChatView.swift")
tools = read("Sources/Views/GatewayComposerTools.swift")
assert "anchorPreference" in menu and "overlayPreferenceValue" in menu and "geometry[anchor.bounds]" in menu
assert ".shadow(color: .black.opacity" in menu
assert "Color.clear.contentShape(Rectangle())" in menu and ".onTapGesture { dismiss() }" in menu
assert ".blur(" not in menu and ".ultraThinMaterial" not in menu
# Native morph: actual source and destination are in one isolated overlay
# container, sourced from the existing composer anchor. No other glass
# surfaces are descendants of that container.
assert "GlassEffectContainer(spacing: 12)" in menu
assert ".glassEffect(.regular.interactive(), in: Circle())" in menu
assert ".glassEffect(.regular, in: shape)" in menu
assert '@Namespace private var glassNamespace' in menu
assert '.glassEffectID("attachment-button", in: glassNamespace)' in menu
assert '.glassEffectID("attachment-menu", in: glassNamespace)' in menu
assert menu.count(".glassEffectTransition(reduceMotion ? .identity : .matchedGeometry)") == 2
assert ".position(x: bounds.midX, y: bounds.midY)" in menu
assert "bounds.minY - 8" in menu
assert ".spring(response: 0.32, dampingFraction: 0.86)" in menu
assert "reduceMotion ? nil" in menu and "return !reduceTransparency" in menu
assert "shape.fill(.regularMaterial)" in menu and "shape.fill(Color(uiColor: .secondarySystemBackground))" in menu
assert ".scale(scale: 0.08, anchor: .bottomLeading).combined(with: .opacity)" in menu
assert "if presented {\n                    dismissSurface" in menu
assert "Color.clear.frame(width: 40, height: 40)" in menu
assert ".disabled(!enabled && !presented)" in menu
assert ".accessibilityLabel(Text(verbatim: attachmentMenuAccessibilityLabel))" in menu
assert "ViewThatFits(in: .vertical)" in menu and "ScrollView { card }" in menu
assert "guard action.enabled else { return }" in menu

for screen in (open_code,gateway):
    assert ".composerAttachmentPopup(presented:" in screen
    assert "ComposerAttachmentButton(presented:" in screen
    actions = screen.split("private var attachmentMenuActions",1)[1].split("private var attachmentCommandActions",1)[0]
    assert "Голосовой режим" not in actions and "Записать голосовое" not in actions
    for key in ("files","photos","camera"): assert 'id: "'+key+'"' in actions
    for title in ("@ — файл проекта","/ — команды","! — терминал проекта"): assert title in screen
assert 'insertComposerSymbol("@")' in open_code and 'insertComposerSymbol("/")' in open_code and 'insertComposerSymbol("!")' in open_code
assert "GatewayComposerFilePicker(api: api, project: directory)" in gateway
assert 'GatewayComposerCommandPicker(api: api)' in gateway
assert "TerminalTabView(codex: api, projectDirectory: directory, embedsNavigation: false)" in gateway
assert 'scope == api.profileScope, directory == currentFolder' in gateway
assert 'api.workspaceDirectory(path: path)' in tools and 'api.call("custom/list")' in tools
assert 'AgentMemoryRequest.validID(name)' in tools and 'onPick(command.name)' in tools
for screen in (open_code, gateway):
    assert 'VoiceMessageComposer(recorder: voiceNotes' in screen
    assert 'onSendText: sendVoiceText, onSendAudio: sendVoiceAudio' in screen
    assert 'openVoiceConversation()' not in screen
print("Shared attachment popup: native anchored glass morph, accessible fallback and local vignette; commands functional and recorder separate")
