from pathlib import Path
root = Path(__file__).resolve().parent.parent
desk = (root/'Sources/Views/CodexDesk.swift').read_text()
reveal = (root/'Sources/Views/ChatWordReveal.swift').read_text()
history = (root/'Sources/Models/ProcessHistory.swift').read_text()
runtime = (root/'Gateway/ensemble-runtime.sh').read_text()
# Snapshot animation remains opt-in rather than changing other engines.
assert 'isEnsembleSnapshot: Bool = false' in reveal
word_policy = (root/'Sources/Models/EnsembleWordRevealPolicy.swift').read_text()
assert 'EnsembleWordRevealPolicy.plan(text: text, previous: previous)' in reveal
assert 'EnsembleWordRevealPolicy.shouldAnimate(text)' in reveal
assert 'let frames = 12' in reveal and 'let delay: UInt64 = 24_000_000' in reveal
assert 'let stride = words.count <= 24 ? 1 : 2' in word_policy
assert 'maxBytes = 1200' in word_policy and 'maxFrames = 40' in word_policy
assert '!reduceMotion, !voiceOver, !immediateSnapshot' in reveal
assert 'scope.ledger.set(text, for: key)' in reveal
assert 'isEnsembleSnapshot: api.engineID == "ensemble"' in desk
assert 'Отправляем запрос…' in desk and 'Ждём первый ответ…' in desk
assert 'messages.last?.id.hasPrefix("pending:") == true' in desk
read = desk[desk.index('private func read(quiet: Bool = false) async throws'): ]
early = read.index('if api.engineID == "ensemble" {\n            guard !Task.isCancelled')
assert early < read.index('if messages != history { messages = history }', early) < read.index('scheduleEnsembleTrace(turns: turns', early)
assert read.index('scheduleEnsembleTrace(turns: turns', early) < read.index('} else {\n            let fresh = await ProcessHistory.codexQueued')
assert 'await ProcessHistory.codexLiveQueued' in desk
assert 'liveTraceQueue.async' in history
assert 'DeskLatestSnapshotWorker' in desk
assert 'retainRunning: true' in read
assert 'terminalTurns.contains(id)' in desk
assert 'let definitiveEnsemble' in read and 'if !definitiveEnsemble, success' in read
assert 'async let archived = ProcessHistory.loadQueued' in desk
assert 'var immediate = api.engineID == "ensemble"' in desk
assert 'allowWakeRetry: !boundedPoll, activeEnsemblePoll: boundedPoll' in read
assert 'case "ensembleAgentEvent":' in history
assert 'guard ensembleTeam, ProcessTrace.name(item["openedMember"] as? String) != nil' in history
assert 'EnsembleMemberPresentation.resolve(item: item, turn: turn)' in history
assert 'title = member + " · " + action' in history
assert 'summary.reportedModel = ensembleTeam ? nil' in history
assert 'openedFormationPending' in desk and '.forming' in desk
assert 'ensembleTimingDescription(turn)' in history
assert 'Gateway observations, not model latency' in history
# The upstream patch is byte-verified, not a blind replacement. It never
# weakens ready-screen stability or changes prompt injection timing.
chat_patch = runtime[runtime.index('ensemble_chat_mode_patch()'):runtime.index('ensemble_prepare()')]
assert 'digest(original)!=oldhash' in chat_patch and 'digest(updated)!=newhash' in chat_patch
assert 'READY_STABLE_MS' not in chat_patch and 'ready-screen' not in chat_patch
print('Ensemble latency policy passed')
