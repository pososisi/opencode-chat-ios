from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(name): return (root/name).read_text()
parser=read("Sources/Models/CLICredentialRequest.swift")
assert "tool.canInstall, tool.hasCredentialFields" in parser
assert "Set(object.keys) == [\"tool\"]" in parser
assert "fence == nil" in parser and "requests.contains(request)" in parser
card=read("Sources/Views/CLICredentialRequestCard.swift")
assert "CLICredentialsSheet(tool: tool" in card and "onStatus:" in card
assert "guard isCurrentScope() else { return }" in card and "onMutation:" in card and "onDismiss:" in card and "Передать статус агенту" not in card
assert "API access has not been tested" in card and "SecureField" not in card
# Shared pure presentation cache must partition its key by final-row
# authorization. The owner confirmation and live route checks stay in views.
shared=read("Sources/Views/ChatView.swift")
markup=shared.split("struct ChatAssistantMarkup {",1)[1].split("private struct ChatTimelineEntry",1)[0]
assert 'credentials = authoritative ? CLICredentialRequest.extract(reference.text) : (reference.text, [])' in markup
assert r'let key = "\(authoritative)|\(complete)|\(attachmentsAllowed)|\(text)"' in markup
assert '"[[opened-cli-key: "' in markup and 'static func requiresFinalValidation' in markup
for source,item in (("ChatView.swift","message"),("CodexDesk.swift","item")):
    view=read("Sources/Views/"+source)
    helper=view.split("private func assistantMarkup(for ",1)[1].split("\n    }",1)[0]
    assert "let authoritative = ChatAssistantMarkup.requiresFinalValidation(" in helper
    assert "&& isFinalVoiceReferenceRow("+item+")" in helper
    assert "authoritative: authoritative" in helper
    assert "let markup = assistantMarkup(for: "+item in view and "let credentials = markup.credentials" in view
    assert "isFinalVoiceReferenceRow("+item+")" in view.split("private func cliCredentialCards(",1)[1].split("\n    }",1)[0]
    assert "cliCredentialCards(credentials.requests" in view
    assert "capturedProfile != nil && EngineRegistry.shared.activeProfile?.id == capturedProfile" in view
    assert "voiceScope == capturedScope" in view and "guard current() else { return }" in view
    assert "queueAutomaticReceipt(.init(service: \"cli-hub\"" in view and "state: configured ? .configured : .notConfigured" in view
    # Automatic speech must not consume a final key-request card's marker.
    assert "CLICredentialRequest.suppressAutomaticSpeech(" in view
assert "opened-cli-key:" in read("Sources/Stores/AppStore.swift")
assert "opened-cli-key:" in read("Gateway/agent-instructions.mjs")
assert "opened-cli-key:" in read("Sources/Models/OpenedMenuRequest.swift")
print("CLI credential card entry points and scope policy verified")
