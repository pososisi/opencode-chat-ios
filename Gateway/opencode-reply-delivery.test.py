from pathlib import Path

root = Path(__file__).resolve().parents[1]
store = (root / 'Sources/Stores/AppStore.swift').read_text()
view = (root / 'Sources/Views/ChatView.swift').read_text()
wait = store.split('private func waitForReply(', 1)[1].split('private func updateProgress(', 1)[0]
send = store.split('func sendPrompt(', 1)[1].split('func runShell(', 1)[0]
fetch = store.split('private func fetchAndPublishMessages(', 1)[1].split('private func setMessages(', 1)[0]
recover = store.split('func recoverCompletedReply(', 1)[1].split('private func currentMessageClient(', 1)[0]
# Success idle cannot return before determining whether terminal visible data exists.
idle = wait.split('if let idle = newMessages.last(where: { $0.isIdle })', 1)[1].split('let hasRunningTool', 1)[0]
assert idle.count('return hadError') == 1 and 'if idle.outcome == "failed"' in idle
assert 'if idleObservedAt == nil { idleObservedAt = Date() }' in idle
assert 'terminalVisible' in wait and 'last.map' in wait and '$0.isFinished' in wait
assert 'terminalReplySignature == answerSignature' in wait and 'completionHits >= 2' in wait
assert 'toolOnly && idleAge >= 20' in wait and 'idleAge >= 60' in wait
assert 'replyDeliveryNotices[sessionID] = OpenCodeReplyDeliveryNotice(' in wait
assert 'kind: toolOnly ? .toolOnly : .awaitingReply' in wait
# No final unguarded GET can overwrite the settled authoritative transcript.
assert 'client.fetchMessages(' not in send
assert 'client.fetchMessages(' not in wait
assert 'fetchAndPublishMessages(' in send and 'fetchAndPublishMessages(' in wait
assert 'messageFetchSerial &+= 1' in fetch and 'revision >= (appliedMessageFetch[sessionID] ?? 0)' in fetch
assert 'epoch == messageConnectionEpoch' in fetch and fetch.count('currentMessageClient(client)') == 2
assert fetch.count('isCurrentPrompt(sessionID, attempt: $0)') == 2
assert fetch.count('!allowBusy && busySessions.contains(sessionID)') == 2
assert 'promptAttempts[sessionID] == attempt' in send and 'promptAttempts.removeValue(forKey: sessionID)' in send
# Receipt identity prevents phone/server clock skew and cross-turn attribution.
assert '$0.id == receiptID && $0.isUser' in store and 'receiptCreatedAt.addingTimeInterval(-5)' in store
assert '.prefix { !$0.isUser || $0.isAgentEvent }' in store
# Late reads are finite, scoped, read-only, and only launched from a visible chat.
assert 'for delay in [0, 1, 2, 4, 6, 10, 15]' in recover
assert 'sendPrompt(' not in recover and 'fetchAndPublishMessages' in recover
assert 'replyDeliveryNotices[sessionID]?.id == noticeID' in recover
assert 'replyDeliveryNotices.removeValue(forKey: sessionID)' in recover
assert '.task(id: lateReplyTaskID)' in view and 'guard !isBusy, scenePhase == .active, store.isNetworkActive' in view
assert 'Завершено без итогового текстового ответа' in view and 'Сервер ещё не передал итоговый ответ' in view
assert 'OpenCodeReplyObservationError.transcriptUnavailable' in wait and 'kind: .statusUnknown' in send
assert 'if observationLost && replyDeliveryNotices[sessionID] == nil && !hasTerminalReply(cachedTurn)' in send
assert 'proven[item.id]' in fetch and 'setMessages(reconciled, for: sessionID)' in fetch
assert 'let reconciled = messages.map' in fetch and 'old.isFinished' in fetch
assert 'Проверить ответ' in view and 'lateReplyRetry = UUID()' in view
assert 'String(scenePhase == .active)' in view and 'String(store.isNetworkActive)' in view
print('OpenCode delayed final receipt, bounded read-only recovery, scoped publication, and neutral tool-only UI policy: PASS')
