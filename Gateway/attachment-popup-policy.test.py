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
# The real source stays in the composer. No replacement placeholder or
# always-running duplicated glass control in the overlay.
button = menu.split("struct ComposerAttachmentButton:", 1)[1].split("private struct ComposerAttachmentCard", 1)[0]
overlay = menu.split("private struct ComposerAttachmentPopupModifier:", 1)[1]
assert 'Image(systemName: "paperclip")' in button
assert button.count(".frame(width: ComposerAttachmentGeometry.buttonDiameter, height: ComposerAttachmentGeometry.buttonDiameter)") == 2
assert ".fixedSize()" in button and ".contentShape(Circle())" in button
assert ".glassEffect(.regular.interactive(), in: Circle())" in button
assert "if reduceMotion { glyph.glassEffect(.regular, in: Circle()) }" in button
assert ".onChange(of: anchor?.enabled == true)" in overlay and "if !available { presentation.close() }" in overlay
assert ".glassEffect(.regular, in: shape)" in overlay
assert "ComposerAttachmentGeometry(viewport: geometry.size, source: bounds)" in overlay
assert "UnitPoint(x: layout.pivot.x, y: layout.pivot.y)" in overlay
assert ".frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)" in overlay
assert ".scale(scale: 0.04, anchor: pivot).combined(with: .opacity)" in overlay
assert 'Image(systemName: "paperclip")' not in overlay and "Color.clear.frame(width: 40" not in menu
assert ".spring(response: 0.32, dampingFraction: 0.86)" in menu
assert "reduceMotion ? nil" in menu and "!reduceTransparency" in menu
assert "shape.fill(.regularMaterial)" in menu and "shape.fill(Color(uiColor: .secondarySystemBackground))" in menu
assert ".allowsHitTesting(anchor?.enabled == true && presentation.presented)" in overlay
assert "if presentation.presented {" in overlay
assert ".accessibilityLabel(Text(verbatim: attachmentMenuAccessibilityLabel))" in button
assert "ViewThatFits(in: .vertical)" in menu and "ScrollView { rows }" in menu
assert "guard presentation.presented, action.enabled else { return }" in menu
assert "guard let current, current.enabled else { dismiss(); return }" in overlay
assert "current.perform()" in overlay
assert "ComposerAttachmentAnchorValue(bounds: $0, enabled: enabled)" in button
# Actions and menu presentation are isolated from the expensive transcript.
assert "attachments: @autoclosure @escaping () -> [ComposerAttachmentAction]" in menu
assert "commands: @autoclosure @escaping () -> [ComposerAttachmentAction]" in menu
assert "attachments: attachments(), commands: presentation.commandsExpanded ? commands() : []" in overlay
assert "@ObservedObject var presentation: ComposerAttachmentPresentation" in overlay
assert "let presentation: ComposerAttachmentPresentation" in button
assert "if !presented && commandsExpanded { commandsExpanded = false }" in menu

for screen in (open_code,gateway):
    assert ".composerAttachmentPopup(presentation: attachmentPopup," in screen
    assert "ComposerAttachmentButton(presentation: attachmentPopup)" in screen
    assert "@State private var attachmentPopup = ComposerAttachmentPresentation()" in screen
    assert "composerAttachmentTransition(reduceMotion: reduceMotion)" in screen
    assert "composerAttachmentsAnimation(reduceMotion: reduceMotion)" in screen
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
print("Shared attachment popup: fixed paperclip, actual center pivot, local glass, lazy actions and identity-scoped attachment transitions; commands and recorder preserved")
