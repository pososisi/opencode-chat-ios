"""Voice request source policy; runs without API credentials, devices or network."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
network = root / "Sources/Network"
https = (network / "VoiceProviderHTTPS.swift").read_text()
assert "URLSessionConfiguration.ephemeral" in https
assert "configuration.httpCookieStorage = nil" in https
assert "configuration.urlCredentialStorage = nil" in https
assert "configuration.urlCache = nil" in https
assert "configuration.httpShouldSetCookies = false" in https
assert 'url.scheme?.lowercased() == "https"' in https
assert "allowedHosts.contains(host)" in https
assert "url.user == nil, url.password == nil" in https
assert "url.port == nil || url.port == 443" in https
assert "guard trusted(request.url, allowedHosts: allowedHosts)" in https
assert "trusted(response.url, allowedHosts: allowedHosts)" in https
# Task-specific redirect denial also governs explicitly supplied sessions.
assert "session.data(for: request, delegate: RejectRedirects())" in https
assert "willPerformHTTPRedirection" in https
assert "completionHandler(nil)" in https
assert https.count("Task.checkCancellation()") >= 2

clients = {name: (network / (name + "Client.swift")).read_text() for name in ("Groq", "Deepgram", "Speechmatics")}
for name, source in clients.items():
    assert "URLSession = VoiceProviderHTTPS.session" in source, name
    assert "VoiceProviderHTTPS.data(for: request" in source, name
    assert "session.data(for:" not in source, name
    assert "catch is CancellationError" in source, name
    assert "error.code == .cancelled" in source, name
    assert "Self.errorMessage(from: data)" not in source, name
    assert "private static func errorMessage" not in source, name
    assert 'вернул ошибку HTTP' in source, name

assert 'case "https://api.groq.com/openai/v1": host = "api.groq.com"' in clients["Groq"]
assert 'case "https://api.openai.com/v1": host = "api.openai.com"' in clients["Groq"]
assert 'default: throw VoiceProviderHTTPS.TransportError.untrustedURL' in clients["Groq"]
assert 'allowedHosts: ["api.deepgram.com"]' in clients["Deepgram"]
for host in ("eu1.asr.api.speechmatics.com", "us1.asr.api.speechmatics.com", "au1.asr.api.speechmatics.com", "preview.tts.speechmatics.com"):
    assert host in clients["Speechmatics"]
speechmatics = clients["Speechmatics"]
cleanup = speechmatics[speechmatics.index("private func deleteJob("):speechmatics.index("private func fetchTranscript(")]
assert "guard Self.validJobID(jobID)" in cleanup
assert 'request.httpMethod = "DELETE"' in cleanup
assert "_ = try? await send(request)" in cleanup
assert "Task.detached(priority: .utility)" in speechmatics and "await self.deleteJob(jobID: jobID" in speechmatics
assert "Self.validJobID(job.id)" in speechmatics
assert "try await Task.sleep" in speechmatics and "try? await Task.sleep" not in speechmatics
openai = (network / "OpenAIVoiceClient.swift").read_text()
# OpenAI TTS is still a credentialed HTTPS/WSS client, but client
# recordings are no longer eligible for any external transcription.
assert "static func transcribe(" not in openai and "GroqClient(baseURL: endpoint)" not in openai
assert 'wss://api.openai.com/v1/realtime' in openai and 'Bearer ' in openai
assert '"ballad"' in openai and all(voice not in openai for voice in ('"fable"', '"nova"', '"onyx"'))
assert "guard voices.contains(voice)" in openai
store = (root / "Sources/Stores/AppStore.swift").read_text()
for provider, method in (("groq", "disconnectGroq"), ("speechmatics", "disconnectSpeechmatics"), ("deepgram", "disconnectDeepgram")):
    start = store.index("func " + method + "(")
    end = store.index("\n    func ", start + 1)
    deletion = store[start:end]
    assert "KeychainStore.delete(" in deletion, provider
    assert f"speechProvider == .{provider}" in deletion and "speechProvider = .system" in deletion, provider
    assert "ClientVoiceProvider.current" not in deletion, provider
openai_settings = (root / "Sources/Views/OpenAIVoiceSettings.swift").read_text()
assert "KeychainStore.delete(OpenAIVoiceClient.keyName)" in openai_settings
assert "ClientVoiceProvider.current" not in openai_settings
client = (network / "ClientVoiceTranscription.swift").read_text()
assert 'static var current: Self { .tinyASR }' in client and 'guard provider == .tinyASR' in client
print("Voice HTTPS, TTS key removal, and local-only client transcription policy passed")
