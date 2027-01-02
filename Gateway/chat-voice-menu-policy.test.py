from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(name): return (root / 'Sources' / 'Views' / name).read_text()
openchat=read('ChatView.swift').split('private var chatMenu: NativeMenuTree',1)[1].split('private var emptyState',1)[0]
managed=read('CodexModelsView.swift').split('private var chatMenuTree: NativeMenuTree',1)[1]
menu=read('ChatVoiceModelMenu.swift')
consent=read('ChatVoiceConsentControls.swift')
assert openchat.count('voiceMenu.append(to: &modelMenu')==2 # FREE and ordinary OpenCode
assert openchat.index('OpenCodeInlineModelMenu(')<openchat.index('voiceMenu.append(to: &modelMenu',openchat.index('OpenCodeInlineModelMenu('))<openchat.index('modelMenu.item("reasoning"')
assert managed.index('ChatVoiceModelMenu(store:')<managed.index('modelMenu.item("reasoning"')
assert 'currentScope: { reviewerScope }' in managed and 'actionScopeIsCurrent()' in managed
assert 'currentScope: { chatMenuScope }' in openchat
assert 'canAct: { !switchingVariant && !isBusy && !isPreparingSession && !voiceNotes.busy }' in openchat
assert 'canAct: { actionScopeIsCurrent() && !locked && !accessLocked }' in managed
assert menu.count('guard canAct(), currentScope() == scope') >= 3
assert 'tree.submenu(t("Голос", "Voice", "Голос")' in menu and 'menu.section(provider.title)' in menu
assert 'VoiceStudioPreferences.isCurrent(snapshot)' in menu and 'onVoiceStudioConsent(snapshot, row.model, row.voice)' in menu
assert 'VoiceStudioPreferences.authorize(tts: true' in consent and 'requested.chatScope == currentScope()' in consent and 'requested.runtimeScope == store.voiceStudioRuntimeScope' in consent
assert 'VoiceStudioPreferences.isCurrent(requested.snapshot)' in consent
assert 'ChatVoiceConsentControls' in read('ChatView.swift') and 'ChatVoiceConsentControls' in read('CodexModelsView.swift')
print('Chat voice menu: same native hierarchy under models, all engine paths, scoped selection and owner-confirmed VoiceStudio')
