"""Every assistant bubble attributes the engine and the turn's model, not UI selection."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
chat=(root/'Sources/Views/ChatView.swift').read_text()
desk=(root/'Sources/Views/CodexDesk.swift').read_text()
server=(root/'Gateway/server.mjs').read_text()
assert 'struct ModelAttributionCaption: View' in chat
assert 'modelLabel: message.isUser ? nil : MessageModelLabel.title' in chat
assert 'lastUserModel = message.model' in chat and 'models[message.id] = lastUserModel' in chat
assert 'priorModel: priorModels[message.id]' in chat
assert '.openCodeFree ? "opencode free" : "opencode"' in chat
assert 'ModelAttributionCaption(label: model)' in chat
assert 'MessageModelLabel.desk(engineID: api.engineID, engine: api.engineName, turn: turn, item: item' in desk
assert 'MessageBubble(isUser: false, isError: true, modelLabel:' in desk
assert 'submittedModelSnapshots[id + ":" + key] = model' in desk
assert 'Модель неизвестна' in chat
assert 'openedActualModel"] as? String, turn["openedActualModel"] as? String' in chat
assert 'if engineID == "ensemble"' in chat and 'Команда' in chat
assert 'noteCodexMetadata(selectedID,params.threadId,tid,{requested:params.model' in server
assert 'model/rerouted' in server and 'enrichCodexHistory(selectedID,response)' in server
print('Message attribution: shared label, assistant/error rows, prior model, native reroute, unknown history')

assert 'openedMemberProgram' in chat and 'openedRequestedModel' in chat and 'выбрана' in chat
assert 'cleanEnsembleFeed(finalReplyCache.reconciled(cleanEnsembleFeed(rawTurns)' in desk
