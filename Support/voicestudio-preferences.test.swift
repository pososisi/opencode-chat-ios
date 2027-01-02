import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Test-only credential vault. Production uses the real Security Keychain.
enum KeychainStore {
    nonisolated(unsafe) private static var store: [String: String] = [:]
    static func read(_ slot: String) -> String? { store[slot] }
    static func save(_ value: String, for slot: String) -> Bool { store[slot] = value; return true }
    static func delete(_ slot: String) { store[slot] = nil }
}

@main
struct VoiceStudioPreferencesTest {
    private static let base = "https://studio.test:9443/voice"
    private static let secondBase = "https://other.test/voice"
    private static let key = "owner-test-secret-key"
    private static let changedKey = "another-test-secret"
    private static func fixtures(_ expectedKey: String) -> VoiceStudioClient.Transport {
        return { request, _ in
            precondition(request.httpMethod == "GET" && request.httpBody == nil)
            let url = request.url!
            let auth = request.value(forHTTPHeaderField: "Authorization")
            // Metadata requires auth; anonymous probe fails, only exact
            // supplied key succeeds. No synthesis or STT request is made.
            if auth != "Bearer " + expectedKey {
                return (Data(), HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            }
            let data: String
            switch url.path {
            case "/voice/.well-known/voicestudio-speech":
                data = """
                {"protocol":"voicestudio.speech.v1","service":"VoiceStudio","endpoints":{"tts_engines":{"path":"/engines/tts","transport":"http","method":"GET"},"batch_transcription":{"path":"/v1/audio/transcriptions","transport":"http","method":"POST"}}}
                """
            case "/voice/v1/models":
                data = """
                {"data":[{"id":"voiceA","owned_by":"voicestudio","voicestudio":{"kind":"tts","alias_for_active_engine":false}},{"id":"voiceB","owned_by":"voicestudio","voicestudio":{"kind":"tts","alias_for_active_engine":false}},{"id":"asrA","owned_by":"voicestudio","voicestudio":{"kind":"stt","alias_for_active_engine":false}}]}
                """
            case "/voice/engines/tts":
                data = """
                {"active":"voiceA","backends":[{"id":"voiceA","display_name":"A","available":true,"supports_cloning":true},{"id":"voiceB","display_name":"B","available":true,"supports_cloning":false,"preset_voices":["preset-b"]}]}
                """
            case "/voice/engines/asr":
                data = """
                {"active":"asrA","enabled":true,"backends":[{"id":"asrA","display_name":"Recognition","available":true}]}
                """
            case "/voice/v1/audio/voices":
                data = """
                {"voices":[{"id":"profile-1","voice_id":"profile-1","name":"Saved profile","type":"profile"}]}
                """
            default: preconditionFailure("Unexpected wire route")
            }
            return (Data(data.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    @MainActor static func main() async throws {
        var resets = 0
        let initial = try await VoiceStudioPreferences.verify(endpoint: base, replacementKey: key,
            useNoKey: false, expected: nil, transport: fixtures(key), onTrustBoundaryChanged: { resets += 1 })
        precondition(resets == 1 && initial.hasKey && initial.authenticationRequired)
        precondition(!initial.ttsReady && !initial.sttReady && !initial.ttsAuthorized && !initial.sttAuthorized)
        precondition(initial.voices(for: "voiceA").map(\.id) == ["profile-1"])
        precondition(initial.voices(for: "voiceB").map(\.id) == ["preset-b"])
        do {
            _ = try VoiceStudioPreferences.select(ttsModel: "voiceB", voiceID: "profile-1", sttModel: nil, expected: initial)
            preconditionFailure("Incompatible voice allowed")
        } catch VoiceStudioPreferences.Failure.invalidChoice {}
        let ready = try VoiceStudioPreferences.select(ttsModel: "voiceA", voiceID: "profile-1", sttModel: "asrA", expected: initial)
        precondition(ready.ttsReady && ready.sttReady && !ready.ttsAuthorized && !ready.sttAuthorized)
        precondition(ready.credentialFingerprint == initial.credentialFingerprint && !VoiceStudioPreferences.isCurrent(initial))
        let agent = try VoiceStudioPreferences.authorize(tts: true, expected: ready)
        precondition(agent.ttsAuthorized && !agent.sttAuthorized)
        let both = try VoiceStudioPreferences.authorize(tts: false, expected: agent)
        precondition(both.ttsAuthorized && both.sttAuthorized)
        do {
            _ = try VoiceStudioPreferences.client(for: initial)
            preconditionFailure("stale snapshot allowed")
        } catch VoiceStudioPreferences.Failure.stale {}
        _ = try VoiceStudioPreferences.client(for: both)

        let refreshed = try await VoiceStudioPreferences.verify(endpoint: base, replacementKey: nil,
            useNoKey: false, expected: both, transport: fixtures(key), onTrustBoundaryChanged: { resets += 1 })
        precondition(refreshed.credentialFingerprint == both.credentialFingerprint && resets == 1)
        precondition(refreshed.ttsAuthorized && refreshed.sttAuthorized && refreshed.ttsReady && refreshed.sttReady)
        do {
            _ = try await VoiceStudioPreferences.verify(endpoint: secondBase, replacementKey: nil, useNoKey: false, expected: refreshed,
                transport: { _, _ in preconditionFailure("Old key sent to a new destination") })
            preconditionFailure("Unapproved endpoint accepted")
        } catch VoiceStudioPreferences.Failure.missingKey {}
        do {
            _ = try await VoiceStudioPreferences.verify(endpoint: base, replacementKey: "wrong-key", useNoKey: false, expected: refreshed, transport: fixtures(key))
            preconditionFailure("Wrong key accepted")
        } catch {}
        precondition(VoiceStudioPreferences.snapshot == refreshed)
        guard let raw = KeychainStore.read("opened.voicestudio.credentials.configuration") else { preconditionFailure("Missing atomic record") }
        precondition(raw.contains(key) && !String(reflecting: refreshed).contains(key))
        let replaced = try await VoiceStudioPreferences.verify(endpoint: secondBase, replacementKey: changedKey, useNoKey: false, expected: refreshed,
            transport: fixtures(changedKey), onTrustBoundaryChanged: { resets += 1 })
        precondition(replaced.credentialFingerprint != refreshed.credentialFingerprint && resets == 2)
        precondition(!replaced.ttsReady && !replaced.sttReady && !replaced.ttsAuthorized && !replaced.sttAuthorized)
        precondition(!VoiceStudioPreferences.isCurrent(refreshed))
        try VoiceStudioPreferences.disconnect(expected: replaced)
        precondition(VoiceStudioPreferences.snapshot == nil && KeychainStore.read("opened.voicestudio.credentials.configuration") == nil)
        print("VoiceStudio preferences: atomic record, exact credential and selection scope, incompatible voice, separately persisted consent, failed edit retention, endpoint replacement and disconnect passed")
    }
}
