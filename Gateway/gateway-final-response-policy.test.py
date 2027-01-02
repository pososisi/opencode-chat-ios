from pathlib import Path
root=Path(__file__).resolve().parents[1]
s=(root/'Sources/Views/CodexDesk.swift').read_text()
read=s.split('private func read(quiet: Bool = false) async throws',1)[1]
assert 'let receipt = readReceipt' in read and 'let scope = readScope' in read
assert 'receipt == readReceipt, sentActive == active' in read
assert 'receipt == readReceipt, sentActive == active else' in read.split('await ProcessHistory.codexQueued',1)[1]
assert 'elapsed < 45 && settlingReads < 65 && (finalPending || settlingAnswerHits < 2)' in read
assert read.index('if active != latestID { active = latestID }') < read.index('let nextActive = running ? latestID : ""')
assert 'if active != nextActive { active = nextActive }' in read
assert '@State private var readInternals = DeskReadInternals()' in s
assert 'nonmutating set { readInternals.receipt = newValue }' in s
assert '@State private var readReceipt = UUID()' not in s
assert 'let missing = success && answer.isEmpty' in read and 'if finalResponseMissing != missing { finalResponseMissing = missing }' in read
assert 'awaitingFinalResponse' in s and 'Receiving response…' in s
assert 'if !active.isEmpty && !awaitingFinalResponse {' in s and '.disabled(awaitingFinalResponse || !canSend)' in s
assert 'readReceipt = UUID(); settlingTurn = nil; settlingReads = 0; settlingStarted = nil; settlingAnswerSignature = nil; settlingAnswerHits = 0; finalResponseMissing = false' in s
assert 'await reload(quiet: true)' in s and 'if failures < 6 { continue }' in s
assert 'if finalResponseMissing && active.isEmpty && !retry {' in s and 'Потяните чат вниз, чтобы проверить ответ.' in s and '.refreshable {' in s and 'await reload(); poll = UUID()' in s
assert 'The turn completed, but the response text has not arrived yet.' in s
assert 'finalReplyCache.reconciled(cleanEnsembleFeed(rawTurns), scope: cacheScope)' in read and 'finalReplyCache.remember(turns, scope: cacheScope)' in read
assert 'finalReplyCache = DeskFinalReplyCache()' in s
assert 'priorText.hasPrefix(incomingText)' in s
assert 'openedFinalPending' in read
assert 'let answer = rawTerminal ? confirmedAnswer :' in read and 'settlingAnswerSignature == signature' in read
print('Gateway final response: scoped read receipts, bounded terminal settle, stable visible replies, manual recovery; no separate voice-dialogue latch')
