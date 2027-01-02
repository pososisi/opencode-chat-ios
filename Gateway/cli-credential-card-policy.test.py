from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(name): return (root/name).read_text()
parser=read("Sources/Models/CLICredentialRequest.swift")
assert "tool.canInstall, tool.hasCredentialFields" in parser
assert "Set(object.keys) == [\"tool\"]" in parser
assert "fence == nil" in parser and "requests.contains(request)" in parser
card=read("Sources/Views/CLICredentialRequestCard.swift")
assert "CLICredentialsSheet(tool: tool" in card and "onStatus:" in card
assert "guard isCurrentScope() else { return }" in card and "if configured && !statusSent" in card
assert "API access has not been tested" in card and "SecureField" not in card
for source,guard in (("ChatView.swift","let authoritative = isFinalVoiceReferenceRow(message)"),("CodexDesk.swift","let credentials = isFinalVoiceReferenceRow(item)")):
    view=read("Sources/Views/"+source)
    assert guard in view and "CLICredentialRequest.extract(" in view
    assert "cliCredentialCards(credentials.requests" in view
    assert "capturedProfile != nil && EngineRegistry.shared.activeProfile?.id == capturedProfile" in view
    assert "voiceScope == capturedScope" in view and "guard current() else { return }" in view
    assert "CLI credential configured: " in view and "API access has not been tested." in view
    # Automatic speech must not consume a final key-request card's marker.
    assert "CLICredentialRequest.suppressAutomaticSpeech(" in view
assert "opened-cli-key:" in read("Sources/Stores/AppStore.swift")
assert "opened-cli-key:" in read("Gateway/agent-instructions.mjs")
assert "opened-cli-key:" in read("Sources/Models/OpenedMenuRequest.swift")
print("CLI credential card entry points and scope policy verified")
