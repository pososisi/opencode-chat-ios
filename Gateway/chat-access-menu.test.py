"""Permission controls live in the chat ellipsis, not Settings or attachment menu."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(p): return (root/p).read_text()
for path in ['Sources/Views/SettingsView.swift','Sources/Views/CodexTabs.swift']:
    assert 'EnginePermissionsSettings' not in read(path)
desk=read('Sources/Views/CodexDesk.swift')
menu=read('Sources/Views/CodexModelsView.swift')
assert 'readOnly: $readOnly, nativeMode: nativeModeBinding' in desk
assert 'Toggle(isOn: $readOnly)' not in desk
assert 'NativeChatAccessMode.allCases' in menu
assert 'api.engineID == "claude"' in menu
assert '.disabled(locked || accessLocked)' in menu
assert 'mode == .plan && !api.supportsAdvisoryPlan' in menu
assert 'nativeMode != .blocked' in desk
for method in ['openVoiceConversation()', 'submitVoiceTranscript(_ text:', 'send(confirmedNative:']:
    assert 'guard nativeLaunchAllowed' in desk.split('func '+method,1)[1].split('\n    }',1)[0]
assert 'guard confirmedNative else' in desk
assert 'Запись технически не заблокирована' in desk
assert 'nativeMode.policy' in desk
assert 'Plan для новых чатов' in read('Sources/Views/ChatView.swift')
print('All chat access menus: native modes, advisory limits, launch block, voice and launch confirmations')
