from pathlib import Path
r=Path(__file__).resolve().parents[1]
openchat=(r/'Sources/Views/ChatView.swift').read_text()
gateway=(r/'Sources/Views/CodexDesk.swift').read_text()
assert 'if store.messagesBySession[activeID] == nil && !isDraft {\n            if outgoing.isEmpty && failures.isEmpty && !isPreparingSession && !isBusy && runningShell == nil {' in openchat
assert 'if loading {\n                            if messages.isEmpty && active.isEmpty && !api.busy {' in gateway
assert 'outgoing.append(echo)' in openchat and 'messages.append(DeskMessage(id: optimisticID' in gateway
assert 'bottomStatusRow' in openchat and 'WorkingBubble(progress: progress)' in openchat and 'ThinkingGlyph(size: 15)' in gateway
assert 'else if retry' in gateway and 'emptyState' in openchat
print('First message does not trigger history-loading spinner; genuine history loading and agent progress remain.')
