import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
enum VoiceStudioReferenceTests {
    static let base = "https://voice.example.test:8443/vs"
    static let key = "test-owner-credential"
    static let model = "omnivoice"
    static let scope = String(repeating: "a", count: 64)
    static let profileID = "a1b2c3d4"
    static let refText = "Local reference transcript"
    static func wav(seconds: Int) -> Data {
        let sampleBytes = 32_000 * seconds
        func le(_ value: Int, bytes: Int) -> [UInt8] {
            (0..<bytes).map { UInt8((value >> ($0*8)) & 255) }
        }
        var d = Data("RIFF".utf8); d.append(contentsOf:le(36+sampleBytes, bytes:4))
        d.append(Data("WAVEfmt ".utf8)); d.append(contentsOf:le(16,bytes:4))
        for (v,n) in [(1,2),(1,2),(16_000,4),(32_000,4),(2,2),(16,2)] { d.append(contentsOf:le(v,bytes:n)) }
        d.append(Data("data".utf8)); d.append(contentsOf:le(sampleBytes,bytes:4))
        d.append(Data(repeating:1,count:sampleBytes))
        return d
    }
    static func json(_ obj: Any) -> Data { try! JSONSerialization.data(withJSONObject: obj) }
    final class Mock {
        var hasProfile = false
        var profileName = ""
        var basis = ""
        var referenceText = ""
        var posts = 0
        var synths = 0
        var deletions = 0
        var failAttestation = false
        var admin = true
        let consent: VoiceStudioReferenceConsent
        init(_ consent: VoiceStudioReferenceConsent) { self.consent = consent }
        func handle(_ req: URLRequest, _ limit: Int) async throws -> (Data, URLResponse) {
            precondition(req.url!.absoluteString.hasPrefix(base + "/"), "cross-host request")
            precondition(req.value(forHTTPHeaderField:"Cookie") == nil)
            func reply(_ data: Data, _ status: Int = 200) -> (Data, URLResponse) {
                (data, HTTPURLResponse(url:req.url!,statusCode:status,httpVersion:nil,headerFields:nil)!)
            }
            let path = String(req.url!.path.dropFirst("/vs".count))
            if req.value(forHTTPHeaderField:"Authorization") == nil {
                precondition(req.httpMethod == "GET")
                return reply(Data(),401)
            }
            precondition(req.value(forHTTPHeaderField:"Authorization") == "Bearer " + key)
            func profile() -> Data {
                json(["id":profileID,"name":profileName,"kind":"clone","ref_audio_path":profileID+".wav",
                      "locked_audio_path":"","ref_text":referenceText,"consent_basis":basis])
            }
            switch (req.httpMethod, path) {
            case ("GET","/api/auth/whoami"):
                return reply(json(["kind":admin ? "api_key":"pin","transport":"header","capabilities":admin ? ["admin","consume"]:["consume"]]))
            case ("GET","/.well-known/voicestudio-speech"):
                return reply(json(["protocol":"voicestudio.speech.v1","service":"VoiceStudio","endpoints":[
                    "tts_engines":["path":"/engines/tts","transport":"http","method":"GET"],
                    "batch_transcription":["path":"/v1/audio/transcriptions","transport":"http","method":"POST"]]]))
            case ("GET","/v1/models"):
                return reply(json(["data":[["id":model,"owned_by":"voicestudio","voicestudio":["kind":"tts","alias_for_active_engine":false]]]]))
            case ("GET","/engines/tts"):
                return reply(json(["active":model,"backends":[["id":model,"display_name":"OmniVoice","available":true,"supports_cloning":true]]]))
            case ("GET","/engines/asr"):
                return reply(json(["active":"off","enabled":false,"backends":[]]))
            case ("GET","/v1/audio/voices"):
                var rows = [["id":"other-voice","voice_id":"other-voice","name":"Existing","type":"profile"]]
                if hasProfile { rows.append(["id":profileID,"voice_id":profileID,"name":profileName,"type":"profile"]) }
                return reply(json(["voices":rows]))
            case ("POST","/profiles"):
                posts += 1
                precondition(!hasProfile)
                precondition(req.value(forHTTPHeaderField:"Content-Type")!.hasPrefix("multipart/form-data; boundary="))
                let body = req.httpBody!
                let text = String(decoding:body,as:UTF8.self)
                precondition(body.range(of:wav(seconds:1)) != nil)
                precondition(text.contains("name=\"ref_audio\"; filename=\"reference.wav\""))
                precondition(text.contains("name=\"kind\"\r\n\r\nclone"))
                precondition(text.contains("name=\"name\"\r\n\r\n"+consent.profileName))
                precondition(text.contains("name=\"ref_text\"\r\n\r\n"+refText))
                precondition(!text.contains(scope) && !text.contains(key))
                hasProfile = true; profileName = consent.profileName; referenceText = refText
                return reply(profile())
            case ("POST","/profiles/"+profileID+"/attestation"):
                if failAttestation { return reply(Data(),403) }
                let body = try JSONSerialization.jsonObject(with:req.httpBody!) as! [String:String]
                precondition(body == ["basis":consent.basis.rawValue])
                basis = consent.basis.rawValue
                return reply(json(["id":profileID,"consent_basis":basis,"consent_attested_at":"2027-01-02T00:00:00Z"]))
            case ("GET","/profiles/"+profileID):
                return hasProfile ? reply(profile()) : reply(Data(),404)
            case ("DELETE","/profiles/"+profileID):
                precondition(hasProfile)
                deletions += 1; hasProfile = false
                return reply(json(["deleted":profileID]))
            case ("POST","/v1/audio/speech"):
                synths += 1
                let body = try JSONSerialization.jsonObject(with:req.httpBody!) as! [String:Any]
                precondition(body["voice"] as? String == profileID && body["model"] as? String == model)
                precondition(body["instructions"] as? String == "calm")
                precondition(body["input"] as? String == "Generated response")
                precondition(body["response_format"] as? String == "wav")
                return reply(wav(seconds:1))
            default: preconditionFailure("unexpected VoiceStudio route")
            }
        }
    }
    static func main() async throws {
        precondition(VoiceStudioReferenceAudio.duration(wav(seconds:1)) == 1)
        precondition(VoiceStudioReferenceAudio.duration(wav(seconds:30)) == 30)
        precondition(VoiceStudioReferenceAudio.duration(wav(seconds:31)) == nil)
        precondition(VoiceStudioReferenceAudio.duration(Data(wav(seconds:1).dropLast())) == nil)
        let consent = VoiceStudioReferenceConsent(scope:scope,basis:.speakerPermission)
        precondition(VoiceStudioReferenceConsent.validPublicID(consent.publicID))
        let mock = Mock(consent)
        let client = try VoiceStudioClient(endpoint:base,key:key,transport:mock.handle)
        let reference = try await client.uploadReference(wav:wav(seconds:1),transcript:refText,model:model,consent:consent)
        precondition(reference.publicID == consent.publicID && reference.profileID == profileID)
        precondition(reference.scope == scope && reference.endpoint == base && reference.basis == .speakerPermission)
        precondition(reference.expiresAt.timeIntervalSince(reference.createdAt) == 24*3600)
        precondition(mock.posts == 1 && mock.synths == 0 && mock.basis == "speaker_permission")
        let visible = try await client.discover()
        precondition(visible.voices.allSatisfy { $0.id != profileID }) // isolated from regular voice picker
        do {
            _ = try await client.uploadReference(wav:wav(seconds:1),transcript:refText,model:model,consent:consent)
            preconditionFailure("duplicate creation accepted")
        } catch VoiceStudioClient.Failure.referenceUnconfirmed {}
        do {
            _ = try await client.synthesize(text:"Generated response",model:model,reference:reference,scope:"different",instructions:"calm")
            preconditionFailure("cross-chat reference used")
        } catch VoiceStudioClient.Failure.referenceConsent {}
        do {
            _ = try await client.synthesize(text:"Generated response",model:model,reference:reference,scope:scope,instructions:"calm",beforeGeneration:{throw CancellationError()})
            preconditionFailure("revoked generation accepted")
        } catch is CancellationError {}
        precondition(mock.synths == 0)
        let speech = try await client.synthesize(text:"Generated response",model:model,reference:reference,scope:scope,instructions:"calm")
        precondition(VoiceStudioClient.validWAV(speech) && mock.synths == 1)
        try await client.deleteReference(reference,scope:scope)
        precondition(!mock.hasProfile && mock.deletions == 1)

        let deniedConsent = VoiceStudioReferenceConsent(scope:scope,basis:.ownVoice)
        let denied = Mock(deniedConsent); denied.admin = false
        let deniedClient = try VoiceStudioClient(endpoint:base,key:key,transport:denied.handle)
        do {
            _ = try await deniedClient.uploadReference(wav:wav(seconds:1),transcript:refText,model:model,consent:deniedConsent)
            preconditionFailure("consumer could store reference")
        } catch VoiceStudioClient.Failure.unauthorized {}
        precondition(denied.posts == 0)

        let revokedConsent = VoiceStudioReferenceConsent(scope:scope,basis:.speakerPermission)
        let revoked = Mock(revokedConsent)
        let revokedClient = try VoiceStudioClient(endpoint:base,key:key,transport:revoked.handle)
        do {
            _ = try await revokedClient.uploadReference(wav:wav(seconds:1),transcript:refText,model:model,consent:revokedConsent,beforeUpload:{throw CancellationError()})
            preconditionFailure("revoked permission leaked audio")
        } catch is CancellationError {}
        precondition(revoked.posts == 0)
        // Same deterministic note ID is safe to explicitly retry only because
        // scope was revoked before any POST was attempted.
        let retried = try await revokedClient.uploadReference(wav:wav(seconds:1),transcript:refText,model:model,consent:revokedConsent)
        precondition(revoked.posts == 1)
        try await revokedClient.deleteReference(retried,scope:scope)

        // Lost POST response: no remote ID known locally; recover only the
        // exact profile name from the journal and never make another profile.
        let pendingConsent = VoiceStudioReferenceConsent(scope:scope,basis:.speakerPermission)
        let pending = Mock(pendingConsent)
        pending.hasProfile = true; pending.profileName = pendingConsent.profileName; pending.referenceText = refText
        let pendingClient = try VoiceStudioClient(endpoint:base,key:key,transport:pending.handle)
        do {
            _ = try await pendingClient.deletePendingReference(pendingConsent,scope:scope,expectedEndpoint:"https://other.example")
            preconditionFailure("cross-server pending cleanup accepted")
        } catch VoiceStudioClient.Failure.referenceConsent {}
        let removed = try await pendingClient.deletePendingReference(pendingConsent,scope:scope,expectedEndpoint:base)
        precondition(removed && pending.deletions == 1 && !pending.hasProfile)

        let failedConsent = VoiceStudioReferenceConsent(scope:scope,basis:.speakerPermission)
        let failed = Mock(failedConsent); failed.failAttestation = true
        let failedClient = try VoiceStudioClient(endpoint:base,key:key,transport:failed.handle)
        do {
            _ = try await failedClient.uploadReference(wav:wav(seconds:1),transcript:refText,model:model,consent:failedConsent)
            preconditionFailure("attestation failure accepted")
        } catch VoiceStudioClient.Failure.referenceUnconfirmed {}
        precondition(failed.posts == 1 && failed.deletions == 1 && !failed.hasProfile && failed.synths == 0)
        print("VoiceStudio reference: bounded WAV, exact native profile storage, speaker-permission attestation, scoped generation, cancellation, duplicate prevention, cleanup")
    }
}
