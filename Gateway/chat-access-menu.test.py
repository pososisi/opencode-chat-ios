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
assert 'enabled: !locked && !accessLocked' in menu
assert 'guard !locked, !accessLocked, reviewerScope == scope' in menu
assert 'if !locked && !accessLocked && reviewerScope == scope { readOnly = true }' in menu
assert 'if !locked && !accessLocked && reviewerScope == scope { readOnly = false }' in menu
assert 'mode == .plan && !api.supportsAdvisoryPlan' in menu
assert 'nativeMode != .blocked' in desk
# The recorder can only appear when launch is permitted. Both recording
# choices still use the normal send() validation and explicit native consent.
voice = desk.split('private var voiceShortcut:', 1)[1].split('private var prepared:', 1)[0]
assert 'nativeLaunchAllowed' in voice and 'active.isEmpty' in voice
voice_send = desk.split('private var voiceSendAllowed:', 1)[1].split('private func sendVoiceText(', 1)[0]
assert 'nativeLaunchAllowed' in voice_send and 'showingThread' in voice_send and '!confirmNativeTurn' in voice_send and 'active.isEmpty' in voice_send
for method in ['sendVoiceText(', 'sendVoiceAudio(']:
    callback = desk.split('func '+method,1)[1].split('\n    }',1)[0]
    assert 'guard voiceSendAllowed' in callback and 'if canSend { send() }' in callback
assert 'guard nativeLaunchAllowed' in desk.split('func send(confirmedNative:',1)[1].split('\n    }',1)[0]
assert 'guard confirmedNative || !needsNativeLaunchConfirmation else' in desk
assert 'api.nativeAccessRequired && !["hermes", "ensemble"].contains(api.engineID)' in desk
assert 'if ["hermes", "ensemble"].contains(api.engineID) && mode == .confirm' in menu
assert 'guard api.nativeToolsAvailable else' in desk
assert 'OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS' in read("Gateway/install.sh")
assert 'Each team run requires confirmation' not in read("Sources/Views/ServicePicker.swift")
assert 'Запись технически не заблокирована' in desk
assert 'nativeMode.policy' in desk
gateway=read('Sources/Network/CodexGateway.swift')
assert 'if engineID == "hermes" && name == "hermes-agent" { return false }' in gateway
assert 'if engineID == "hermes" { return } // Provider configuration must remain reachable.' in gateway
assert 'OpenCodeInlineModelMenu(models: visible, providers: api.hermesCatalogProviders' in menu
assert 'Dictionary(grouping: api.hermesCatalogModels, by:' in menu
assert 'hermesProviderSection' not in menu
assert 'setHermesProviderVisible(groupID, !provider.active)' in menu
assert 'let target = info["id"] as? String ?? group.id' in menu and 'if current() != nil { deletingID = target; confirmDelete = true }' in menu
assert 'hermesProviderIdentity(item)' in gateway and 'if hermesProvidersSupported { try await loadHermesProviders() }' in gateway
assert 'isPresented: $confirmNativeTurn' in desk and 'send(confirmedNative: true)' in desk
assert 'voiceNeedsNativeConfirmation' not in desk
assert 'Plan для новых чатов' in read('Sources/Views/ChatView.swift')
print('All chat access menus: native modes, advisory limits, launch block, inline recording uses ordinary launch confirmations')
