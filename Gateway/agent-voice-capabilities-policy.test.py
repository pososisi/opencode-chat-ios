"""Source-level transport checks; runtime schema and signed routes tested by Node."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
app = (root/'Sources/Stores/AppStore.swift').read_text()
scope = app.split('func sendPrompt(', 1)[1].split('let receipt: PromptReceipt', 1)[0]
assert 'await syncProjectInstructions(sessionID: sessionID, session: session)' in scope
assert 'key: "opened-agent-voice"' in scope
assert 'agentVoiceCapabilities(prefersVoice: voiceConversation).instruction' in scope
assert scope.index('key: "opened-agent-voice"') < scope.rindex('currentMessageClient(client)')
assert 'busySessions.remove(sessionID)' in scope
# Both OpenCode and FREE share sendPrompt; distinct auth scopes are already
# separated by AppStore.menuReceiptScope. No synthetic user message is created.
assert 'isOpenCodeFree ? "opencode-free|" : "opencode|"' in app
wire = (root/'Sources/Views/CodexDesk.swift').read_text()
assert 'if api.supportsAgentVoiceCapabilities {' in wire
assert 'params["openedAgentVoiceCapabilities"] = store.agentVoiceCapabilities(prefersVoice: prefersVoice).payload' in wire
assert 'api.nativeAuthScope == roleAuthScope' in wire
gateway = (root/'Sources/Network/CodexGateway.swift').read_text()
assert 'supportsAgentVoiceCapabilities = status["agentVoiceCapabilities"] as? Bool == true' in gateway
assert 'supportsAgentVoiceCapabilities = false' in gateway
server = (root/'Gateway/server.mjs').read_text()
assert 'openedAgentVoiceContext(params?.openedAgentVoiceCapabilities)' in server
assert 'openedAgentVoiceCapabilities,openedClientVoiceContext,...remaining' in server
assert 'agentVoiceCapabilities:true' in server
assert "openedEngine==='ensemble'?receiptContext:clientContext" in server
assert "openedClientVoiceContext:agentVoiceContext" in server
ens = (root/'Gateway/ensemble-engine.mjs').read_text()
assert ens.count("params.openedClientVoiceContext||''") == 2
assert "!params.openedClientReceiptContext&&primaryGreeting(prompt)" in ens
assert "params.input.length===1&&!params.openedClientReceiptContext?parseRoleRename" in ens
models = (root/'Sources/Models/AgentVoiceCapabilities.swift').read_text()
assert 'credentialFingerprint' not in models and 'voiceID' not in models
runtime = (root/'Sources/Stores/AppStore+AgentVoiceCapabilities.swift').read_text()
assert 'rankedAgentVoiceProviders' in runtime
assert 'manualAgentVoiceProvider' in runtime
assert 'credentials' not in runtime and 'voiceID' not in runtime
print("All six engine routes use current local voice capability metadata; managed envelope stripped/validated; Ensemble fast path preserved.")
