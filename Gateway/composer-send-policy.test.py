"""Regression: both chat composers hand off the message before waiting on the server."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
desk = (root / "Sources/Views/CodexDesk.swift").read_text()
gateway = desk.split("private func send(confirmedNative:", 1)[1].split("private func read()", 1)[0]
openchat = (root / "Sources/Views/ChatView.swift").read_text()
send = openchat.split("private func send(forcePrompt:", 1)[1].split("private func performSend", 1)[0]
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
assert 'try await api.call("turn/start", params, allowWakeRetry: false)' in gateway
assert 'Task.sleep' not in gateway
assert send.index("let text = draft") < send.index('draft = ""') < send.index("performSend(text: text")
assert send.index("TelegramSessionAttachment.looksLikeSession") < send.index('draft = ""')
assert perform.index("outgoing.append(echo)") < perform.index("isPreparingSession = true") < perform.index("Task { @MainActor")
assert "await store.sendPrompt(" in perform and "await store.syncProjectInstructions(" not in perform
assert 'Task.sleep' not in perform
assert 'if sendAttemptID == attempt { isPreparingSession = false }' in perform
print("Immediate optimistic send, no delayed composer reset, scoped failure recovery and no duplicate instruction sync")

# A native-disabled gateway must never silently ignore the visible Send button.
native_gate = gateway.split("guard api.nativeToolsAvailable else {", 1)[1].split("guard confirmedNative", 1)[0]
assert "sendIssue =" in native_gate and "return" in native_gate
composer = desk.split("private var composer: some View", 1)[1].split("private var mediaPolicy", 1)[0]
assert "if let sendIssue" in composer and "L10n.diagnostic(sendIssue)" in composer
assert "sendIssue = L10n.error(error)" in gateway
assert "opening == selection, api.nativeAuthScope == roleAuthScope" in gateway
assert "guard confirmedNative || !needsNativeLaunchConfirmation" in gateway
destination = desk.split(".navigationDestination(isPresented: $showingThread)", 1)[1].split(".sheet(isPresented: $creating)", 1)[0]
assert ".alert(" in destination and "isPresented: $confirmNativeTurn" in destination and "send(confirmedNative: true)" in destination
assert "confirmNativeTurn = false\n        sendIssue = nil" in desk.split("private func resetThread", 1)[1]
print("Native send errors visible in active chat, draft preserved, one-run consent attached to chat")
