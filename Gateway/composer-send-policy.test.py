"""Regression: both chat composers hand off the message before waiting on the server."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
gateway = (root / "Sources/Views/CodexDesk.swift").read_text().split("private func send(confirmedNative:", 1)[1].split("private func read()", 1)[0]
openchat = (root / "Sources/Views/ChatView.swift").read_text()
send = openchat.split("private func send()", 1)[1].split("private func performSend", 1)[0]
perform = openchat.split("private func performSend", 1)[1].split("private func retry", 1)[0]
# Validation first; capture original, clear immediately, display optimistic bubble,
# and start the async transport without introducing a debounce or artificial wait.
assert gateway.index("let original = draft") < gateway.index('draft = ""') < gateway.index("messages.append(DeskMessage") < gateway.index("api.run {")
assert gateway.index("guard !api.busy") < gateway.index('draft = ""')
assert 'draft = ""' not in gateway.split("api.run {", 1)[1]
assert 'if draft == original' not in gateway
assert 'draft = [original, draft]' in gateway
assert 'unsent[recoveryKey] = [original, unsent[recoveryKey]' in gateway
assert gateway.index("submitted = true") < gateway.rindex("guard opening == selection")
assert 'try await api.call("turn/start", params)' in gateway
assert 'Task.sleep' not in gateway
assert send.index("let text = draft") < send.index('draft = ""') < send.index("performSend(text: text")
assert send.index("TelegramSessionAttachment.looksLikeSession") < send.index('draft = ""')
assert perform.index("outgoing.append(echo)") < perform.index("isPreparingSession = true") < perform.index("Task { @MainActor")
assert "await store.sendPrompt(" in perform and "await store.syncProjectInstructions(" not in perform
assert 'Task.sleep' not in perform
assert 'if sendAttemptID == attempt { isPreparingSession = false }' in perform
print("Immediate optimistic send, no delayed composer reset, scoped failure recovery and no duplicate instruction sync")
