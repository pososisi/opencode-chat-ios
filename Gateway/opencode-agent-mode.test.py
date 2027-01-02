"""Check native OpenCode v2 Plan/Build integration (no fabricated read-only flag)."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(name): return (root / name).read_text()
model = read("Sources/Models/Models.swift")
client = read("Sources/Network/OpenCodeClient.swift")
store = read("Sources/Stores/AppStore.swift")
view = read("Sources/Views/ChatView.swift")
settings = read("Sources/Views/CodexTabs.swift")

assert "case build, plan" in model and "var agent: String? = nil" in model
for method in ("withTitle", "withModel"):
    section = model.split("func " + method, 1)[1].split("\n    }", 1)[0]
    assert "agent: agent" in section
create = client.split("func createSession(directory:", 1)[1].split("func fetchSession", 1)[0]
assert 'if let agent { body["agent"] = agent.rawValue }' in create
assert "confirmed.agent == agent.rawValue" in create
switch = client.split("func switchAgent(", 1)[1].split("func switchModel(", 1)[0]
assert switch.index('get("/api/session/active")') < switch.index('/agent", method: "POST"')
assert "guard active.data[sessionID] == nil" in switch
assert 'body: ["agent": agent.rawValue]' in switch
assert switch.index("try await fetchSession") < switch.index("confirmed.agent == agent.rawValue")

assert "storageKey(OpenCodeAgentMode.defaultPlanKey)" in store
assert "withAgent(defaultOpenCodeAgent?.rawValue)" in store
assert "agent: agent ?? defaultOpenCodeAgent" in store
assert "changingAgentSessions.insert(sessionID)" in store
assert "!changingAgentSessions.contains(sessionID)" in store
assert "sessions[index].withAgent(confirmed.agent)" in store
assert "EnginePermissionsSettings" not in settings
assert "Plan для новых чатов" in view
assert "OpenCodeAgentMode.defaultPlanKey" in view
assert "for mode in OpenCodeAgentMode.allCases" in view
access = view.split('access.submenu(CatalogLanguage.text("Доступ агента"', 1)[1].split('tree.section { management', 1)[0]
assert "enabled: !isBusy && !isPreparingSession && !switchingAccess" in access
assert "checked: currentSession.agent == mode.rawValue" in access and "selectOpenCodeAgent(mode)" in access
assert "checked: value" in access and "planByDefault = !value" in access
# Recordings remain local; only submission creates the session and
# preserves the selected native Plan/Build agent on the server.
assert "agent: session.agent.flatMap" in view
assert "let pendingSession = currentSession" in view
assert "agent: pending.agent.flatMap" not in view
assert "performSend(text: text, files: [], forcePrompt: true)" in view
assert "switchOpenCodeAgent(sessionID: expected, to: mode)" in view
assert "&& !switchingAccess" in view
print("OpenCode native agent mode: profile default, confirmed new and existing sessions, no permission-policy rewrites, idle-only switching")
