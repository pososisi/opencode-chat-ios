"""Scope fences for asynchronous voice capture and cloud final-pass delivery."""
from pathlib import Path
r=Path(__file__).resolve().parents[1]
chat=(r/'Sources/Views/ChatView.swift').read_text()
desk=(r/'Sources/Views/CodexDesk.swift').read_text()
composer=(r/'Sources/Views/VoiceMessageComposer.swift').read_text()
service=(r/'Sources/Network/ClientVoiceTranscription.swift').read_text()
recorder=(r/'Sources/Stores/VoiceMessageRecorder.swift').read_text()
for source in (chat,desk):
    assert 'let scope = voiceScope' in source
    assert 'scopeID: scope, isCurrentScope: { voiceScope == scope }' in source
assert 'store.storageKey(activeID) + "|" + store.menuReceiptScope' in chat
assert 'readScope + "|" + selection.uuidString + "|" + id' in desk
assert 'api.nativeAuthScope + "|" + api.providerID' in desk
assert '.onChange(of: scopeID) { _ in reset() }' in composer
assert 'isCurrentScope: @MainActor () -> Bool' in composer
assert 'guard isCurrentScope(), !sendingDraft, !refining else' in composer
assert 'id == operationID && isCurrentScope() && ClientVoiceProvider.current == provider' in composer
refinement=service[service.index('static func refine('):service.index('private enum ClientVoiceWAV')]
assert 'try Task.checkCancellation()' in refinement and 'guard isCurrentScope()' in refinement
assert refinement.index('try checkScope()') < refinement.index('AssemblyAIClient.transcribe')
assert refinement.index('try checkScope()',refinement.index('ClientVoiceWAV.make')) < refinement.index('switch provider')
assert refinement.rindex('try checkScope()') < refinement.index('let cleaned')
assert composer[:composer.index('private func sendDraft(asText: Bool)')].count('ClientVoiceTranscription.refine') == 0
assert composer.count('ClientVoiceTranscription.refine') == 1
assert 'ClientVoiceTranscription.refine' not in recorder

manual=(r/'Sources/Views/SteelManualBrowser.swift').read_text()
assert 'Target.detachedFromTarget' in manual
assert 'if let next = tabs.last { Task { await self.switchTab(next.id) } }' in manual
assert 'A website can close the final page' in manual and 'failConnection()' in manual
assert 'cancelPending(target:old)' in manual and 'pendingTargets.removeValue(forKey:id)' in manual
assert 'not the server\'s explicit owner lease' in manual
print('Voice auth/chat scope and Steel closed/detached target recovery source checks passed')
