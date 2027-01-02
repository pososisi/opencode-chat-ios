"""Source-level regression: connection scope change drops only read caches, not user data."""
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / "Sources/Stores/AppStore.swift").read_text()
observer = source[source.index("@Published private(set) var connection:"):source.index("@Published var serverInfo:")]
assert "if oldValue != connection" in observer
assert observer.index("if oldValue != connection") < observer.index("resetConnectionReadCache()")
reset = source[source.index("private func resetConnectionReadCache()"):source.index("func disconnect()")]
for value in (
    "messageConnectionEpoch = UUID()", "lease.cancel()", "lease = OpenCodeNetworkLease()",
    "sessionsByProject = [:]", "messagesBySession = [:]", "progressBySession = [:]",
    "pendingPermissions = [:]", "pendingQuestions = [:]", "pendingForms = [:]",
    "promptAttempts.removeAll()", "transcriptRevisions.removeAll()", "progressInputs.removeAll()",
):
    assert value in reset, value
for forbidden in ("UserDefaults", "KeychainStore", "ProcessHistory", "DraftStore", "VoiceNoteStore", "FileManager",
                  "deleteSession", "deleteProject", "removeItem", "closedProjectIDs"):
    assert forbidden not in reset, forbidden
publish = source[source.index("private func fetchAndPublishMessages("):source.index("private func setMessages(")]
assert publish.index("guard epoch == messageConnectionEpoch") < publish.index("var proven:")
assert "currentMessageClient(client)" in publish
fence = source[source.index("private func currentMessageClient("):source.index("private func isCurrentPrompt(")]
assert "client.lease === lease" in fence
assert "connection.password == client.password" in fence
for name in ("refreshPermissions", "refreshQuestions"):
    method = source[source.index(f"private func {name}("):]
    method = method[:method.index("\n    }")]
    assert "client: OpenCodeClient" in method
    assert "guard currentMessageClient(client), !Task.isCancelled else { return }" in method
print("OpenCode scope changes reset read caches and fence stale transcript and interaction receipts")
