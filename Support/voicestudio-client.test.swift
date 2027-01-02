import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
enum VoiceStudioClientTests {
    static let key = "fixture-owner-bearer"
    static let base = "https://voice.example.test:9443/proxy/voice"
    static let wav = Data([
        82,73,70,70, 38,0,0,0, 87,65,86,69,
        102,109,116,32, 16,0,0,0, 1,0,1,0,
        128,62,0,0, 0,125,0,0, 2,0,16,0,
        100,97,116,97, 2,0,0,0, 1,0
    ])
    static func json(_ value: String) -> Data { Data(value.utf8) }
    static func response(_ req: URLRequest, status: Int = 200, url: URL? = nil) -> HTTPURLResponse {
        HTTPURLResponse(url: url ?? req.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }
    static let discovery = json("""
      {"protocol":"voicestudio.speech.v1","service":"VoiceStudio","endpoints":{
       "tts_engines":{"path":"/engines/tts","transport":"http","method":"GET"},
       "batch_transcription":{"path":"/v1/audio/transcriptions","transport":"http","method":"POST"}},
       "tts_engines":{"installed-tts":{"display_name":"Installed Speech","languages":["en","uk","ru"],"modes":["clone","preset_voices"]},
       "missing-tts":{"display_name":"Not Installed","languages":["en"],"modes":["clone"]}}}
      """)
    static let tts = json("""
      {"active":"installed-tts","backends":[
       {"id":"installed-tts","display_name":"Installed Speech","available":true,"routing_status":"cpu_only","supports_cloning":true,
        "preset_voices":["preset-a"],"preset_voice_names":{"preset-a":"Preset A"},"default_voice":"preset-a"},
       {"id":"missing-tts","display_name":"Missing","available":false},
       {"id":"broken-tts","display_name":"Unavailable","available":true,"routing_status":"unavailable"}]}
      """)
    static let asr = json("""
      {"active":"installed-asr","enabled":true,"backends":[
        {"id":"installed-asr","display_name":"Installed ASR","available":true,"routing_status":"cpu_only"},
        {"id":"other-asr","display_name":"Other ASR","available":true}]}
      """)
    static let models = json("""
      {"data":[
       {"id":"tts-1","owned_by":"voicestudio","voicestudio":{"kind":"tts","alias_for_active_engine":true}},
       {"id":"installed-tts","owned_by":"voicestudio","voicestudio":{"kind":"tts","alias_for_active_engine":false}},
       {"id":"broken-tts","owned_by":"voicestudio","voicestudio":{"kind":"tts","alias_for_active_engine":false}},
       {"id":"installed-asr","owned_by":"voicestudio","voicestudio":{"kind":"stt","alias_for_active_engine":false}},
       {"id":"capture-asr","owned_by":"voicestudio","voicestudio":{"kind":"stt","alias_for_active_engine":false}}]}
      """)
    static let voices = json("""
      {"voices":[{"id":"alloy","voice_id":"alloy","name":"Alloy","type":"openai_alias"},
       {"id":"profile-id","voice_id":"profile-id","name":"Owner Voice","type":"profile"},
       {"id":"mismatch","voice_id":"other","name":"Mismatch","type":"profile"}]}
      """)
    static func main() async throws {
        precondition(VoiceStudioClient.normalizedEndpoint(base + "/v1/") == base)
        precondition(VoiceStudioClient.normalizedEndpoint("http://voice.example.test") == nil)
        precondition(VoiceStudioClient.normalizedEndpoint("https://user@voice.example.test/proxy") == nil)
        precondition(VoiceStudioClient.normalizedEndpoint("https://voice.example.test/proxy/../v1") == nil)
        precondition(VoiceStudioClient.normalizedEndpoint("https://voice.example.test/proxy%2fsecret") == nil)
        precondition(VoiceStudioClient.normalizedEndpoint(base + "?token=x") == nil)
        precondition(VoiceStudioClient.normalizedEndpoint(base + "#x") == nil)
        precondition(VoiceStudioClient.validWAV(wav))
        let prefixed = Data([0,0,0]) + wav
        precondition(VoiceStudioClient.validWAV(prefixed[3...]))
        precondition(!VoiceStudioClient.validWAV(json("{\"error\":true}")))
        precondition(!VoiceStudioClient.validWAV(Data(wav.dropLast())))

        let client = try VoiceStudioClient(endpoint: base + "/v1", key: key) { req, limit in
            precondition(req.url!.absoluteString.hasPrefix(base + "/"))
            precondition(req.url!.scheme == "https" && req.url!.port == 9443)
            precondition(req.value(forHTTPHeaderField: "Cookie") == nil)
            let path = req.url!.path
            if req.value(forHTTPHeaderField: "Authorization") == nil {
                precondition(req.httpMethod == "GET")
                return (Data(), response(req, status: 401))
            }
            precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
            if path.hasSuffix("/.well-known/voicestudio-speech") { return (discovery, response(req)) }
            if path.hasSuffix("/engines/tts") { return (tts, response(req)) }
            if path.hasSuffix("/engines/asr") { return (asr, response(req)) }
            if path.hasSuffix("/v1/models") { return (models, response(req)) }
            if path.hasSuffix("/v1/audio/voices") { return (voices, response(req)) }
            if path.hasSuffix("/v1/audio/speech") {
                precondition(req.httpMethod == "POST" && limit >= wav.count)
                let body = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
                precondition(body["model"] as? String == "installed-tts")
                precondition(body["voice"] as? String == "profile-id")
                precondition(body["input"] as? String == "Hello")
                precondition(body["response_format"] as? String == "wav")
                precondition(body["language"] as? String == "uk")
                return (wav, response(req))
            }
            if path.hasSuffix("/v1/audio/transcriptions") {
                precondition(req.httpMethod == "POST")
                precondition(req.value(forHTTPHeaderField: "Content-Type")!.hasPrefix("multipart/form-data; boundary="))
                precondition(req.httpBody!.range(of: wav) != nil)
                let body = String(decoding: req.httpBody!, as: UTF8.self)
                precondition(body.contains("name=\"model\"\r\n\r\ninstalled-asr"))
                precondition(body.contains("name=\"response_format\"\r\n\r\njson"))
                precondition(body.contains("name=\"language\"\r\n\r\nru"))
                return (json("{\"text\":\"  hello transcription  \"}"), response(req))
            }
            preconditionFailure("unexpected route")
        }
        let catalog = try await client.discover()
        precondition(catalog.authenticationRequired && catalog.authenticationVerified)
        precondition(catalog.ttsEngines.map(\.id) == ["installed-tts"])
        precondition(catalog.ttsEngines.first?.languages == ["en","uk","ru"])
        precondition(catalog.voices(for: "installed-tts").map(\.id) == ["profile-id","preset-a"])
        precondition(catalog.activeSTT?.id == "installed-asr")
        let audio = try await client.synthesize(text: "Hello", model: "installed-tts", voice: "profile-id", language: "uk")
        precondition(audio == wav)
        let text = try await client.transcribe(wav: wav, model: "installed-asr", language: "ru")
        precondition(text == "hello transcription")

        let readOnly = try VoiceStudioClient(endpoint: base) { req, _ in
            precondition(req.httpMethod == "GET" && req.value(forHTTPHeaderField: "Authorization") == nil)
            let path = req.url!.path
            if path.hasSuffix("/.well-known/voicestudio-speech") { return (discovery, response(req)) }
            if path.hasSuffix("/v1/models") { return (models, response(req)) }
            if path.hasSuffix("/v1/audio/voices") { return (voices, response(req)) }
            return (Data(), response(req, status: 403))
        }
        let restricted = try await readOnly.discover()
        precondition(!restricted.authenticationVerified && !restricted.authenticationRequired)
        precondition(restricted.ttsEngines.map(\.id) == ["installed-tts"])
        precondition(restricted.voices(for: "installed-tts").map(\.id) == ["profile-id"])
        precondition(restricted.activeSTT == nil)

        let denied = try VoiceStudioClient(endpoint: base, key: "invalid-key") { req, _ in
            (Data(), response(req, status: 401))
        }
        do { _ = try await denied.discover(); preconditionFailure("invalid key accepted") }
        catch VoiceStudioClient.Failure.unauthorized {}

        let foreign = try VoiceStudioClient(endpoint: base, key: key) { req, _ in
            (discovery, response(req, url: URL(string:"https://other.example/")!))
        }
        do { _ = try await foreign.discover(); preconditionFailure("cross-origin response accepted") }
        catch VoiceStudioClient.Failure.incompatible {}

        let redirect = try VoiceStudioClient(endpoint: base) { req, _ in
            (Data(), response(req, status: 302))
        }
        do { _ = try await redirect.discover(); preconditionFailure("redirect accepted") }
        catch VoiceStudioClient.Failure.httpStatus(302) {}

        let badAudio = try VoiceStudioClient(endpoint: base) { req, _ in
            (json("{\"error\":true}"), response(req))
        }
        do { _ = try await badAudio.synthesize(text:"Hi", model:"installed-tts",voice:"profile-id"); preconditionFailure("JSON treated as audio") }
        catch VoiceStudioClient.Failure.invalidAudio {}
        let empty = try VoiceStudioClient(endpoint: base) { req, _ in
            if req.url!.path.hasSuffix("/engines/asr") { return (asr, response(req)) }
            return (json("{\"text\":\" \"}"), response(req))
        }
        do { _ = try await empty.transcribe(wav:wav, model:"installed-asr"); preconditionFailure("empty transcript accepted") }
        catch VoiceStudioClient.Failure.emptyTranscript {}
        let revokedScope = try VoiceStudioClient(endpoint: base) { req, _ in
            precondition(req.httpMethod == "GET", "audio sent after scope revoked")
            return (asr, response(req))
        }
        do {
            _ = try await revokedScope.transcribe(wav:wav, model:"installed-asr", beforeUpload: { throw CancellationError() })
            preconditionFailure("revoked scope accepted")
        } catch is CancellationError {}
        let changedASR = try VoiceStudioClient(endpoint: base) { req, _ in
            precondition(req.httpMethod == "GET")
            return (json("{\"active\":\"openai-compat-asr\",\"backends\":[{\"id\":\"openai-compat-asr\",\"display_name\":\"Remote ASR\",\"available\":true}]}"), response(req))
        }
        do { _ = try await changedASR.transcribe(wav:wav, model:"installed-asr"); preconditionFailure("changed remote model received audio") }
        catch VoiceStudioClient.Failure.incompatible {}
        do { _ = try await changedASR.transcribe(wav:wav, model:"openai-compat-asr"); preconditionFailure("remote model accepted") }
        catch VoiceStudioClient.Failure.invalidInput {}
        let oversized = try VoiceStudioClient(endpoint: base) { req, limit in
            (Data(repeating:0, count:limit+1),response(req))
        }
        do { _ = try await oversized.discover(); preconditionFailure("oversized body accepted") }
        catch VoiceStudioClient.Failure.oversized {}

        let wrongProtocol = try VoiceStudioClient(endpoint: base) { req, _ in
            (json("{\"protocol\":\"other\",\"service\":\"VoiceStudio\",\"endpoints\":{}}"), response(req))
        }
        do { _ = try await wrongProtocol.discover(); preconditionFailure("wrong protocol accepted") }
        catch VoiceStudioClient.Failure.incompatible {}
        print("VoiceStudio: authenticated desktop discovery, consumer-only metadata fallback, exact model/voice IDs, WAV synthesis/transcription request, endpoint, auth, redirect and size fences passed")
    }
}
