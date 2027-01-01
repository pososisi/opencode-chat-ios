from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(p): return (root / p).read_text()
menu = read("Sources/Views/ComposerAttachmentMenu.swift")
gateway = read("Sources/Views/CodexDesk.swift")
open_code = read("Sources/Views/ChatView.swift")
tools = read("Sources/Views/GatewayComposerTools.swift")
assert "anchorPreference" in menu and "overlayPreferenceValue" in menu and "geometry[anchor]" in menu
assert ".shadow(color: .black.opacity" in menu
assert "Color.clear.contentShape(Rectangle())" in menu and ".onTapGesture { dismiss() }" in menu
assert ".blur(" not in menu and ".ultraThinMaterial" not in menu
assert ".easeInOut(duration: 0.20)" in menu and ".offset(y: 12).combined(with: .opacity)" in menu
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
print("Shared attachment popup: anchored vignette only, all three commands functional; recorder remains a separate inline composer control")
