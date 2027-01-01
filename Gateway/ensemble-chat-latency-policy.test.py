from pathlib import Path
root = Path(__file__).resolve().parent.parent
desk = (root/'Sources/Views/CodexDesk.swift').read_text()
reveal = (root/'Sources/Views/ChatWordReveal.swift').read_text()
history = (root/'Sources/Models/ProcessHistory.swift').read_text()
runtime = (root/'Gateway/ensemble-runtime.sh').read_text()
# Snapshot animation remains opt-in rather than changing other engines.
assert 'isEnsembleSnapshot: Bool = false' in reveal
assert 'scope.isEnsembleSnapshot ? 4 : 12' in reveal
assert 'scope.isEnsembleSnapshot ? 16_000_000 : 24_000_000' in reveal
assert 'text.utf8.count >= 1200' in reveal and 'text.contains("```")' in reveal
assert 'isEnsembleSnapshot: api.engineID == "ensemble"' in desk
assert 'Запускаем команду…' in desk
assert 'messages.last?.id.hasPrefix("pending:") == true' in desk
read = desk[desk.index('private func read() async throws'): ]
early = read.index('if api.engineID == "ensemble" {\n            guard !Task.isCancelled')
assert early < read.index('if messages != history { messages = history }', early) < read.index('await ProcessHistory.codexQueued')
assert 'case "ensembleAgentEvent":' in history
assert 'guard ensembleTeam, let member = ProcessTrace.name' in history
assert 'title = member + " · " + action' in history
assert 'summary.reportedModel = ensembleTeam ? nil' in history
# The upstream patch is byte-verified, not a blind replacement. It never
# weakens ready-screen stability or changes prompt injection timing.
chat_patch = runtime[runtime.index('ensemble_chat_mode_patch()'):runtime.index('ensemble_prepare()')]
assert 'digest(original)!=oldhash' in chat_patch and 'digest(updated)!=newhash' in chat_patch
assert 'READY_STABLE_MS' not in chat_patch and 'ready-screen' not in chat_patch
print('Ensemble latency policy passed')
