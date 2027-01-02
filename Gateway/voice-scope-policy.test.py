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
assert 'guard isCurrentScope(), !sendingDraft else' in composer
assert 'guard id == operationID, !Task.isCancelled, isCurrentScope()' in composer
assert 'guard id == operationID, !Task.isCancelled else' in composer
assert 'guard isCurrentScope() else { reset(); return }' in composer
refinement=service[service.index('static func refine('):service.index('/// Legacy AssemblyAI')]
assert 'try Task.checkCancellation()' in refinement and 'guard isCurrentScope()' in refinement
assert 'guard provider == .tinyASR' in refinement and 'return draft' in refinement
assert 'ClientVoiceTranscription.refine' not in composer and 'ClientVoiceTranscription.refine' not in recorder

manual=(r/'Sources/Views/SteelManualBrowser.swift').read_text()
assert 'Target.detachedFromTarget' in manual
assert 'if let next = SteelPageSelection.select(tabs) { Task { await self.switchTab(next.id) } }' in manual
assert 'A website can close the final page' in manual and 'failConnection()' in manual
assert 'cancelPending(target:old)' in manual and 'pendingTargets.removeValue(forKey:id)' in manual
assert 'not the server\'s explicit owner lease' in manual
print('Voice auth/chat scope and Steel closed/detached target recovery source checks passed')
