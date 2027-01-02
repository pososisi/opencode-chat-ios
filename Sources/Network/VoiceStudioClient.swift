import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// No credentials in this Codable record. Store the optional bearer key separately.
struct VoiceStudioConfiguration: Codable, Equatable, Sendable {
    var endpoint: String
    var ttsModel: String?
    var voiceID: String?
    var sttModel: String?
}

struct VoiceStudioEngine: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let supportsCloning: Bool
    let active: Bool
    let languages: [String]?
}

struct VoiceStudioVoice: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    /// nil means an owner-saved profile, not a preset of a specific engine.
    let engineID: String?
    let kind: String
}

struct VoiceStudioCatalog: Equatable, Sendable {
    let ttsEngines: [VoiceStudioEngine]
    let voices: [VoiceStudioVoice]
    let activeSTT: VoiceStudioEngine?
    let authenticationRequired: Bool
    /// Only metadata authorization was verified; no inference is performed.
    var authenticationVerified: Bool { authenticationRequired }

    func voices(for model: String) -> [VoiceStudioVoice] {
        guard let engine = ttsEngines.first(where: { $0.id == model }) else { return [] }
        return voices.filter { $0.engineID == model || ($0.engineID == nil && engine.supportsCloning) }
    }
}

/// Native, HTTPS-only client for the owner's exact service root. No scripts,
/// account sign-in, server-side changes, model installation, or third-party relay.
/// Discovery is read-only; installed/available means the backend reports its
/// runtime usable, not that a synthesis or deep model-load probe was run.
struct VoiceStudioClient {
    enum Failure: Error, LocalizedError {
        case invalidEndpoint, invalidKey, unavailable, unauthorized, incompatible, invalidInput, invalidAudio, emptyTranscript, oversized
        case referenceConsent, referenceUnconfirmed
        case httpStatus(Int)
        var errorDescription: String? {
            switch self {
            case .invalidEndpoint: return "VoiceStudio requires a valid HTTPS service address."
            case .invalidKey: return "Invalid VoiceStudio API key."
            case .unavailable: return "VoiceStudio could not be reached."
            case .unauthorized: return "VoiceStudio rejected access. Check the API key and server permissions."
            case .incompatible: return "The server did not confirm the VoiceStudio speech API or selected engine."
            case .invalidInput: return "Invalid VoiceStudio request."
            case .invalidAudio: return "VoiceStudio returned or received invalid WAV audio."
            case .emptyTranscript: return "VoiceStudio returned no transcription."
            case .oversized: return "VoiceStudio request or response exceeds the size limit."
            case .referenceConsent: return "VoiceStudio reference storage needs explicit speaker permission and an active owner-authorized request."
            case .referenceUnconfirmed: return "The VoiceStudio reference was not confirmed. Check the reference profile on your server before retrying."
            case .httpStatus(let status): return "VoiceStudio returned HTTP \(status)."
            }
        }
    }

    typealias Transport = (URLRequest, Int) async throws -> (Data, URLResponse)
    let endpoint: String
    private let key: String
    private let transport: Transport?
    private static let jsonLimit = 2 * 1024 * 1024
    private static let audioLimit = 32 * 1024 * 1024
    private static let discoveryPath = "/.well-known/voicestudio-speech"

    init(endpoint: String, key: String = "", transport: Transport? = nil) throws {
        guard let endpoint = Self.normalizedEndpoint(endpoint) else { throw Failure.invalidEndpoint }
        guard key.utf8.count <= 8192, key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Failure.invalidKey }
        self.endpoint = endpoint
        self.key = key
        self.transport = transport
    }

    /// Accept exact HTTPS host, optional port and reverse-proxy prefix. Also
    /// accept the documented OpenAI base ending /v1, resolving discovery at
    /// the service root. Reject credentials, query, fragment and ambiguous
    /// traversal, encoded separators, or nonstandard path syntax.
    static func normalizedEndpoint(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 2048,
              !value.contains("\\"), let parts = URLComponents(string: value),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        var normalized = parts
        normalized.scheme = "https"
        let encoded = parts.percentEncodedPath
        guard encoded.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 47, 95, 126].contains($0) }),
              !encoded.contains("//"),
              !encoded.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        var path = encoded
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/v1") { path.removeLast(3) }
        normalized.percentEncodedPath = path
        guard let url = normalized.url, url.host != nil else { return nil }
        return url.absoluteString
    }

    private func url(_ path: String) throws -> URL {
        // Only compile-time VoiceStudio routes; advertised URLs are verified
        // against canonical API paths, never used as arbitrary destinations.
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        let profileRoute = (components.count == 3 || components.count == 4) &&
            components[0].isEmpty && components[1] == "profiles" &&
            VoiceStudioReferenceHandle.validProfileID(String(components[2])) &&
            (components.count == 3 || components[3] == "attestation")
        guard ([Self.discoveryPath, "/engines/tts", "/engines/asr", "/v1/models", "/v1/audio/voices", "/v1/audio/speech", "/v1/audio/transcriptions", "/api/auth/whoami", "/profiles"].contains(path) || profileRoute),
              let result = URL(string: endpoint + path) else { throw Failure.incompatible }
        return result
    }

    private func request(_ path: String, method: String = "GET", body: Data? = nil,
                         contentType: String? = nil, limit: Int = jsonLimit,
                         timeout: TimeInterval = 25, authorize: Bool = true, accept: String = "application/json") async throws -> Data {
        var req = URLRequest(url: try url(path))
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.httpBody = body
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(accept, forHTTPHeaderField: "Accept")
        if let contentType { req.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if authorize && !key.isEmpty { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        try Task.checkCancellation()
        let bytes: Data
        let response: URLResponse
        do {
            if let transport {
                (bytes, response) = try await transport(req, limit)
            } else {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.httpShouldSetCookies = false
                configuration.httpCookieStorage = nil
                configuration.urlCredentialStorage = nil
                configuration.urlCache = nil
                configuration.timeoutIntervalForRequest = timeout
                configuration.timeoutIntervalForResource = timeout
                let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
                defer { session.invalidateAndCancel() }
                #if canImport(FoundationNetworking)
                (bytes, response) = try await session.data(for: req)
                #else
                let (stream, head) = try await session.bytes(for: req)
                try Self.validateHeader(head, request: req, limit: limit)
                var result = Data()
                if head.expectedContentLength > 0 { result.reserveCapacity(Int(head.expectedContentLength)) }
                for try await byte in stream {
                    guard result.count < limit else { throw Failure.oversized }
                    result.append(byte)
                }
                (bytes, response) = (result, head)
                #endif
            }
        } catch let error as Failure { throw error }
        catch {
            try Task.checkCancellation()
            throw Failure.unavailable
        }
        try Task.checkCancellation()
        try Self.validateHeader(response, request: req, limit: limit)
        guard bytes.count <= limit else { throw Failure.oversized }
        return bytes
    }

    private static func validateHeader(_ response: URLResponse, request: URLRequest, limit: Int) throws {
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.incompatible }
        if http.statusCode == 401 || http.statusCode == 403 { throw Failure.unauthorized }
        guard (200...299).contains(http.statusCode) else { throw Failure.httpStatus(http.statusCode) }
        guard response.expectedContentLength <= Int64(limit) else { throw Failure.oversized }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private struct Discovery: Decodable {
        struct Endpoint: Decodable { let path: String; let transport: String; let method: String? }
        struct Metadata: Decodable {
            let languages: [String]?
            let display_name: String
            let modes: [String]?
        }
        let protocolID: String
        let service: String
        let endpoints: [String: Endpoint]
        let tts_engines: [String: Metadata]?
        enum CodingKeys: String, CodingKey { case protocolID = "protocol", service, endpoints, tts_engines }
    }
    private struct Inventory: Decodable {
        let active: String
        let enabled: Bool?
        let backends: [Backend]
    }
    private struct Backend: Decodable {
        let id: String
        let display_name: String
        let available: Bool
        let routing_status: String?
        let supports_cloning: Bool?
        let preset_voices: [String]?
        let preset_voice_names: [String: String]?
        let default_voice: String?
        let license_required: Bool?
        let license_accepted: Bool?
        var usable: Bool { available && routing_status != "unavailable" && (license_required != true || license_accepted == true) }
    }
    private struct VoiceInventory: Decodable {
        struct Row: Decodable {
            let id: String?
            let voice_id: String
            let name: String
            let type: String
        }
        let voices: [Row]
        let engines: [Backend]?
    }
    private struct Models: Decodable {
        struct Row: Decodable {
            struct Metadata: Decodable { let kind: String; let alias_for_active_engine: Bool }
            let id: String
            let owned_by: String?
            let voicestudio: Metadata?
        }
        let data: [Row]
    }

    /// All discovery GETs first try without a bearer; if a server explicitly
    /// requires auth, retry only to that same route with the owner's key.
    func discover() async throws -> VoiceStudioCatalog {
        var authenticationRequired = false
        func read<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
            let data: Data
            do { data = try await request(path, authorize: false) }
            catch Failure.unauthorized {
                guard !key.isEmpty else { throw Failure.unauthorized }
                data = try await request(path)
                authenticationRequired = true
            }
            guard let parsed = try? JSONDecoder().decode(T.self, from: data) else { throw Failure.incompatible }
            return parsed
        }
        let doc = try await read(Self.discoveryPath, as: Discovery.self)
        guard doc.protocolID == "voicestudio.speech.v1", doc.service.lowercased() == "voicestudio",
              let ttsRoute = doc.endpoints["tts_engines"] ?? doc.endpoints["tts_engine_capabilities"],
              ttsRoute.path == "/engines/tts", ttsRoute.transport == "http", ttsRoute.method == "GET",
              let sttRoute = doc.endpoints["batch_transcription"],
              sttRoute.path == "/v1/audio/transcriptions", sttRoute.transport == "http", sttRoute.method == "POST" else { throw Failure.incompatible }
        // The regular API model list is the authoritative list of exact
        // IDs accepted for speech, excluding OpenAI compatibility aliases.
        let models = try await read("/v1/models", as: Models.self)
        let voiceInventory = try await read("/v1/audio/voices", as: VoiceInventory.self)
        func optionalInventory(_ path: String) async throws -> Inventory? {
            do { return try await read(path, as: Inventory.self) }
            catch Failure.unauthorized { return nil }
            catch Failure.httpStatus(404) { return nil }
        }
        let tts = try await optionalInventory("/engines/tts")
        let asr = try await optionalInventory("/engines/asr")
        guard models.data.count <= 2000, (tts?.backends.count ?? 0) <= 1000,
              (asr?.backends.count ?? 0) <= 1000, (voiceInventory.engines?.count ?? 0) <= 1000,
              voiceInventory.voices.count <= 10000 else { throw Failure.oversized }
        let exactTTS = Set(models.data.filter {
            $0.owned_by == "voicestudio" && $0.voicestudio?.kind == "tts" && $0.voicestudio?.alias_for_active_engine == false
        }.map(\.id))
        let exactSTT = Set(models.data.filter {
            $0.owned_by == "voicestudio" && $0.voicestudio?.kind == "stt" && $0.voicestudio?.alias_for_active_engine == false
        }.map(\.id))
        var ids = Set<String>()
        // Older/restricted deployments can expose only consumer endpoints.
        // /v1/audio/voices also carries live backend rows. If neither live
        // inventory is accessible, correlate exact model IDs with the
        // well-known declared metadata without inventing runtime details.
        let backends = (tts?.backends ?? voiceInventory.engines ?? []).filter { row in
            row.usable && exactTTS.contains(row.id) && safeID(row.id) && safeLabel(row.display_name) && ids.insert(row.id).inserted
        }
        var engines = backends.map { row in
            VoiceStudioEngine(id: row.id, name: row.display_name, supportsCloning: row.supports_cloning == true,
                              active: row.id == tts?.active,
                              languages: doc.tts_engines?[row.id]?.languages?.filter { $0 == "multi" || Self.validLanguage($0) })
        }
        if tts == nil && voiceInventory.engines == nil {
            for id in exactTTS.sorted() {
                guard safeID(id), let meta = doc.tts_engines?[id], safeLabel(meta.display_name) else { continue }
                engines.append(.init(id: id, name: meta.display_name, supportsCloning: meta.modes?.contains("clone") == true,
                                     active: false, languages: meta.languages?.filter { $0 == "multi" || Self.validLanguage($0) }))
            }
        }
        let activeSTT: VoiceStudioEngine?
        let activeRows = asr?.backends.filter { $0.id == asr?.active } ?? []
        if asr?.enabled != false, activeRows.count == 1, let row = activeRows.first, row.usable, exactSTT.contains(row.id),
           safeID(row.id), safeLabel(row.display_name), !Self.remoteASR(row.id) {
            activeSTT = VoiceStudioEngine(id: row.id, name: row.display_name, supportsCloning: false, active: true, languages: nil)
        } else { activeSTT = nil }

        // OpenAI named aliases all map to the same engine default and must
        // never be presented as distinct voices. Owner profiles use exact IDs.
        var profileIDs = Set<String>()
        var voices = voiceInventory.voices.compactMap { row -> VoiceStudioVoice? in
            guard row.type == "profile", row.id == nil || row.id == row.voice_id,
                  safeID(row.voice_id), safeLabel(row.name),
                  !row.name.hasPrefix(VoiceStudioReferenceConsent.profilePrefix),
                  profileIDs.insert(row.voice_id).inserted else { return nil }
            return .init(id: row.voice_id, name: row.name, engineID: nil, kind: "profile")
        }
        for row in backends {
            var seen = Set<String>()
            for preset in row.preset_voices ?? [] where safeID(preset) && !profileIDs.contains(preset) && seen.insert(preset).inserted {
                let name = row.preset_voice_names?[preset] ?? preset
                if safeLabel(name) { voices.append(.init(id: preset, name: name, engineID: row.id, kind: "preset")) }
            }
            // 'default' is the real documented default route, not an invented
            // distinct voice. No default without a declared engine preset.
            if let preset = row.default_voice, safeID(preset), !seen.contains(preset), !profileIDs.contains(preset), safeLabel(preset) {
                voices.append(.init(id: preset, name: preset, engineID: row.id, kind: "preset"))
            }
        }
        return .init(ttsEngines: engines, voices: voices, activeSTT: activeSTT, authenticationRequired: authenticationRequired)
    }

    private func safeID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 256 &&
        (key.isEmpty || !value.contains(key)) &&
        value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && $0 != "\r" && $0 != "\n" }
    }
    private func safeLabel(_ value: String) -> Bool { safeID(value) }

    /// VoiceStudio documents ISO 639-1 language hints. Leave nil for automatic
    /// selection; callers should only pass a language supported by that engine.
    private static func validLanguage(_ value: String) -> Bool {
        value.utf8.count == 2 && value.utf8.allSatisfy { (97...122).contains($0) }
    }

    func synthesize(text: String, model: String, voice: String, speed: Double = 1.0, language: String? = nil) async throws -> Data {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.unicodeScalars.count <= 4096,
              safeID(model), safeID(voice), speed.isFinite, (0.25...4).contains(speed),
              language.map(Self.validLanguage) ?? true else { throw Failure.invalidInput }
        var fields: [String: Any] = ["input": text, "model": model, "voice": voice, "speed": speed, "response_format": "wav"]
        if let language { fields["language"] = language }
        let body = try JSONSerialization.data(withJSONObject: fields)
        let data = try await request("/v1/audio/speech", method: "POST", body: body, contentType: "application/json",
                                     limit: Self.audioLimit, timeout: 180, accept: "audio/wav")
        guard Self.validWAV(data) else { throw Failure.invalidAudio }
        return data
    }

    private struct ReferencePrincipal: Decodable {
        let kind: String
        let transport: String
        let capabilities: [String]
    }
    private struct ReferenceProfile: Decodable {
        let id: String
        let name: String
        let kind: String
        let ref_audio_path: String?
        let locked_audio_path: String?
        let ref_text: String?
        let consent_basis: String?
        func matches(id: String, name: String) -> Bool {
            self.id == id && self.name == name && kind == "clone" &&
            ref_audio_path == id + ".wav" && (locked_audio_path ?? "").isEmpty
        }
    }

    /// Clone creation is consumer-capable upstream, but deleting stored data
    /// and recording consent require administrator authority. Fail before audio
    /// upload if the exact selected server cannot confirm header admin rights.
    private func verifyReferencePrincipal() async throws {
        guard !key.isEmpty else { throw Failure.unauthorized }
        let data = try await request("/api/auth/whoami")
        guard let principal = try? JSONDecoder().decode(ReferencePrincipal.self, from: data),
              ["api_key", "admin_session"].contains(principal.kind),
              principal.transport == "header", principal.capabilities.contains("admin"),
              principal.capabilities.contains("consume") else { throw Failure.unauthorized }
    }

    private func verifyReferenceModel(_ model: String) async throws {
        // GPT-SoVITS forwards text/reference paths to its own configurable
        // HTTP backend. The owner-selected VoiceStudio host must be the sole
        // destination for this consent-scoped feature.
        guard safeID(model), model != "gpt-sovits" else { throw Failure.invalidInput }
        let catalog = try await discover()
        guard catalog.ttsEngines.contains(where: { $0.id == model && $0.supportsCloning }) else { throw Failure.incompatible }
        // Restricted metadata fallback is not enough to justify storing a
        // reference: demand live installed backend capability here.
        let data = try await request("/engines/tts")
        guard let inventory = try? JSONDecoder().decode(Inventory.self, from: data),
              inventory.backends.filter({ $0.id == model }).count == 1,
              inventory.backends.contains(where: { $0.id == model && $0.usable && $0.supports_cloning == true }) else { throw Failure.incompatible }
    }

    private func referenceProfile(id: String) async throws -> ReferenceProfile {
        guard VoiceStudioReferenceHandle.validProfileID(id) else { throw Failure.invalidInput }
        let data = try await request("/profiles/" + id)
        guard let profile = try? JSONDecoder().decode(ReferenceProfile.self, from: data) else { throw Failure.referenceUnconfirmed }
        return profile
    }

    /// Upload only after the caller's explicit storage/cloning permission. A
    /// short local transcript is required so the server does not auto-run ASR.
    /// No text synthesis is triggered here; the stored profile stays on VoiceStudio.
    func uploadReference(wav: Data, transcript: String, model: String, consent: VoiceStudioReferenceConsent,
                         beforeUpload: (@MainActor () throws -> Void)? = nil) async throws -> VoiceStudioReferenceHandle {
        guard consent.valid() else { throw Failure.referenceConsent }
        guard VoiceStudioReferenceAudio.duration(wav) != nil else { throw Failure.invalidAudio }
        let refText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refText.isEmpty, refText.unicodeScalars.count <= 4096,
              (key.isEmpty || !refText.contains(key)), !refText.contains("\u{0}") else { throw Failure.invalidInput }
        try await verifyReferencePrincipal()
        try await verifyReferenceModel(model)
        let existingData = try await request("/v1/audio/voices")
        guard let existing = try? JSONDecoder().decode(VoiceInventory.self, from: existingData),
              !existing.voices.contains(where: { $0.name == consent.profileName }) else { throw Failure.referenceUnconfirmed }
        let boundary = "OpenedVoiceStudioReference-" + UUID().uuidString
        var body = Data()
        for (name, value) in [("name", consent.profileName), ("kind", "clone"), ("ref_text", refText), ("language", "Auto")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"ref_audio\"; filename=\"reference.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        guard await VoiceStudioReferenceAttemptGate.shared.claim(consent) else { throw Failure.referenceConsent }
        do {
            if let beforeUpload { try await beforeUpload() }
            try Task.checkCancellation()
            guard consent.valid() else { throw Failure.referenceConsent }
        } catch {
            // No POST began, so a later explicit owner approval may retry.
            await VoiceStudioReferenceAttemptGate.shared.releaseBeforeUpload(consent)
            throw error
        }
        var created: VoiceStudioReferenceHandle?
        do {
            let data = try await request("/profiles", method: "POST", body: body,
                                         contentType: "multipart/form-data; boundary=\(boundary)", timeout: 120)
            guard let profile = try? JSONDecoder().decode(ReferenceProfile.self, from: data),
                  VoiceStudioReferenceHandle.validProfileID(profile.id),
                  profile.matches(id: profile.id, name: consent.profileName) else { throw Failure.referenceUnconfirmed }
            let now = Date()
            let handle = VoiceStudioReferenceHandle(publicID: consent.publicID, scope: consent.scope, endpoint: endpoint,
                profileID: profile.id, profileName: consent.profileName, model: model, createdAt: now,
                expiresAt: now.addingTimeInterval(VoiceStudioReferenceHandle.lifetime), basis: consent.basis)
            created = handle
            guard profile.ref_text == refText else { throw Failure.referenceUnconfirmed }
            if let beforeUpload { try await beforeUpload() }
            try Task.checkCancellation()
            // Record exactly the user's selected basis, not a fabricated
            // verified-voice flag or a fake spoken consent recording.
            let attestation = try JSONSerialization.data(withJSONObject: ["basis": consent.basis.rawValue])
            let attestedData = try await request("/profiles/" + profile.id + "/attestation", method: "POST",
                                                body: attestation, contentType: "application/json")
            struct Attestation: Decodable { let id: String; let consent_basis: String; let consent_attested_at: String }
            guard let attested = try? JSONDecoder().decode(Attestation.self, from: attestedData),
                  attested.id == profile.id, attested.consent_basis == consent.basis.rawValue,
                  !attested.consent_attested_at.isEmpty else { throw Failure.referenceUnconfirmed }
            if let beforeUpload { try await beforeUpload() }
            try Task.checkCancellation()
            return handle
        } catch {
            // Best-effort cleanup of this exact newly created profile only;
            // never delete another profile by a matching transcript or label.
            if let created {
                let cleanup = Task { try? await deleteReference(created, scope: consent.scope) }
                _ = await cleanup.value
            }
            try Task.checkCancellation()
            throw Failure.referenceUnconfirmed
        }
    }

    /// Agent-selected text/style may reference only an already owner-authorized
    /// local handle. No agent server receives the raw audio or remote profile ID.
    func synthesize(text: String, model: String, reference: VoiceStudioReferenceHandle, scope: String,
                    instructions: String? = nil, speed: Double = 1.0, language: String? = nil,
                    beforeGeneration: (@MainActor () throws -> Void)? = nil) async throws -> Data {
        guard reference.matches(endpoint: endpoint, scope: scope), reference.model == model,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.unicodeScalars.count <= 4096,
              instructions.map({ $0.unicodeScalars.count <= 4096 && !$0.contains("\u{0}") && (key.isEmpty || !$0.contains(key)) }) ?? true,
              !text.contains("\u{0}"), key.isEmpty || !text.contains(key),
              speed.isFinite, (0.25...4).contains(speed), language.map(Self.validLanguage) ?? true else { throw Failure.referenceConsent }
        try await verifyReferencePrincipal()
        try await verifyReferenceModel(model)
        let profile = try await referenceProfile(id: reference.profileID)
        guard profile.matches(id: reference.profileID, name: reference.profileName),
              profile.consent_basis == reference.basis.rawValue, !(profile.ref_text ?? "").isEmpty else { throw Failure.referenceUnconfirmed }
        var fields: [String: Any] = ["input": text, "model": model, "voice": reference.profileID,
                                     "speed": speed, "response_format": "wav"]
        if let instructions, !instructions.isEmpty { fields["instructions"] = instructions }
        if let language { fields["language"] = language }
        let body = try JSONSerialization.data(withJSONObject: fields)
        if let beforeGeneration { try await beforeGeneration() }
        try Task.checkCancellation()
        guard reference.matches(endpoint: endpoint, scope: scope) else { throw Failure.referenceConsent }
        let data = try await request("/v1/audio/speech", method: "POST", body: body, contentType: "application/json",
                                     limit: Self.audioLimit, timeout: 180, accept: "audio/wav")
        guard Self.validWAV(data) else { throw Failure.invalidAudio }
        return data
    }

    /// Deletion is permitted even after local use expiry, but only for an
    /// exact integration-created profile whose immutable identity still matches.
    func deleteReference(_ reference: VoiceStudioReferenceHandle, scope: String,
                         beforeDelete: (@MainActor () throws -> Void)? = nil) async throws {
        guard reference.matches(endpoint: endpoint, scope: scope, allowExpired: true) else { throw Failure.referenceConsent }
        try await verifyReferencePrincipal()
        let profile: ReferenceProfile
        do { profile = try await referenceProfile(id: reference.profileID) }
        catch Failure.httpStatus(404) { return } // already absent
        guard profile.matches(id: reference.profileID, name: reference.profileName) else { throw Failure.referenceUnconfirmed }
        if let beforeDelete { try await beforeDelete() }
        try Task.checkCancellation()
        let data = try await request("/profiles/" + reference.profileID, method: "DELETE")
        struct Deleted: Decodable { let deleted: String }
        guard let result = try? JSONDecoder().decode(Deleted.self, from: data), result.deleted == reference.profileID else {
            throw Failure.referenceUnconfirmed
        }
    }

    /// Optional recovery after a lost create receipt. This does not create,
    /// attest or synthesize anything. It searches only for the deterministic
    /// random name from a locally journaled owner approval, and deletes only
    /// the matching native clone if its exact identity still matches.
    @discardableResult
    func deletePendingReference(_ consent: VoiceStudioReferenceConsent, scope: String, expectedEndpoint: String,
                                beforeDelete: (@MainActor () throws -> Void)? = nil) async throws -> Bool {
        guard consent.scope == scope, !scope.isEmpty, expectedEndpoint == endpoint,
              VoiceStudioReferenceConsent.validPublicID(consent.publicID) else { throw Failure.referenceConsent }
        try await verifyReferencePrincipal()
        let list = try await request("/v1/audio/voices")
        guard let inventory = try? JSONDecoder().decode(VoiceInventory.self, from: list) else { throw Failure.referenceUnconfirmed }
        let matches = inventory.voices.filter { $0.type == "profile" && $0.name == consent.profileName }
        // Absence is not proof an in-flight upload cannot still publish.
        guard !matches.isEmpty else { return false }
        guard matches.count == 1, let row = matches.first,
              row.id == nil || row.id == row.voice_id,
              VoiceStudioReferenceHandle.validProfileID(row.voice_id) else { throw Failure.referenceUnconfirmed }
        let profile = try await referenceProfile(id: row.voice_id)
        guard profile.matches(id: row.voice_id, name: consent.profileName) else { throw Failure.referenceUnconfirmed }
        if let beforeDelete { try await beforeDelete() }
        try Task.checkCancellation()
        let data = try await request("/profiles/" + row.voice_id, method: "DELETE")
        struct Deleted: Decodable { let deleted: String }
        guard let result = try? JSONDecoder().decode(Deleted.self, from: data), result.deleted == row.voice_id else {
            throw Failure.referenceUnconfirmed
        }
        return true
    }

    private static func remoteASR(_ id: String) -> Bool {
        // This upstream engine is a network relay which can target a paid
        // external ASR provider. Never send recordings along that route.
        ["openai-compat-asr", "openai-compatible-asr"].contains(id.lowercased())
    }

    func transcribe(wav: Data, model: String, language: String? = nil,
                    beforeUpload: (@MainActor () throws -> Void)? = nil) async throws -> String {
        guard wav.count <= Self.audioLimit else { throw Failure.oversized }
        guard Self.validWAV(wav), safeID(model), !Self.remoteASR(model),
              language.map(Self.validLanguage) ?? true else { throw Failure.invalidInput }
        // Re-check the exact currently active engine before sending audio.
        // An administrator may have changed it since catalog discovery.
        let inventoryData = try await request("/engines/asr")
        guard let inventory = try? JSONDecoder().decode(Inventory.self, from: inventoryData),
              inventory.enabled != false, inventory.active == model,
              inventory.backends.filter({ $0.id == model }).count == 1,
              inventory.backends.contains(where: { $0.id == model && $0.usable }) else { throw Failure.incompatible }
        try Task.checkCancellation()
        let boundary = "OpenedVoiceStudio-" + UUID().uuidString
        var body = Data()
        var fields = [("model", model), ("response_format", "json")]
        if let language { fields.append(("language", language)) }
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"recording.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        // Caller revalidates consent/profile on its owning actor after the
        // readiness request suspended. No recorded audio is sent before it.
        if let beforeUpload { try await beforeUpload() }
        try Task.checkCancellation()
        let data = try await request("/v1/audio/transcriptions", method: "POST", body: body,
                                     contentType: "multipart/form-data; boundary=\(boundary)", timeout: 180)
        struct Transcript: Decodable { let text: String }
        guard let value = try? JSONDecoder().decode(Transcript.self, from: data) else { throw Failure.incompatible }
        let text = value.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.emptyTranscript }
        guard key.isEmpty || !text.contains(key) else { throw Failure.incompatible }
        return text
    }

    /// RIFF/WAVE with bounded chunks and nonempty real sample data. Reject an
    /// error document wearing an audio MIME type, truncated or header-only WAV.
    static func validWAV(_ input: Data) -> Bool {
        // Foundation Data slices may have a nonzero startIndex. Normalize
        // before offset-indexing to avoid a trap on valid caller slices.
        let data = input.startIndex == 0 ? input : Data(input)
        guard data.startIndex == 0, data.count >= 44, data.prefix(4) == Data("RIFF".utf8), data[8..<12] == Data("WAVE".utf8) else { return false }
        func u32(_ i: Int) -> Int {
            Int(data[i]) | Int(data[i + 1]) << 8 | Int(data[i + 2]) << 16 | Int(data[i + 3]) << 24
        }
        let end = u32(4) + 8
        guard end == data.count else { return false }
        var index = 12, fmt = false, samples = false
        while index + 8 <= end {
            let length = u32(index + 4)
            let start = index + 8
            guard length <= end - start else { return false }
            let label = data[index..<(index + 4)]
            if label == Data("fmt ".utf8), length >= 16 {
                let format = Int(data[start]) | Int(data[start + 1]) << 8
                let channels = Int(data[start + 2]) | Int(data[start + 3]) << 8
                guard [1, 3, 65534].contains(format), (1...32).contains(channels),
                      (1000...384000).contains(u32(start + 4)) else { return false }
                fmt = true
            }
            if label == Data("data".utf8) && length > 0 { samples = true }
            let next = start + length + (length & 1)
            guard next <= end else { return false }
            index = next
        }
        return index == end && fmt && samples
    }
}
