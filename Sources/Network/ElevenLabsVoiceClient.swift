import Foundation

/// Only the authenticated device-side voice API. No server credentials or
/// arbitrary provider URLs enter the request.
struct ElevenLabsVoice: Decodable, Identifiable, Hashable {
    let voiceID: String
    let name: String
    var id: String { voiceID }

    private enum CodingKeys: String, CodingKey {
        case voiceID = "voice_id", name
    }
}

enum ElevenLabsVoiceClient {
    // The existing Keychain namespace synchronizes portable keys and redacts
    // values whose account ends in .key from backups.
    static let keyName = "opened.voice.elevenlabs.api.key"
    static var hasKey: Bool { !(KeychainStore.read(keyName) ?? "").isEmpty }
    static let modelID = "eleven_flash_v2_5"
    private static let host = "api.elevenlabs.io"
    private static let endpoint = URL(string: "https://api.elevenlabs.io")!
    private static let maxVoiceListBytes = 2 * 1024 * 1024
    private static let maxPCMBytes = 24_000 * 2 * 90

    static func validVoiceID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func validKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 4096 && key.utf8.allSatisfy { (33...126).contains($0) }
    }

    private struct Page: Decodable {
        let voices: [ElevenLabsVoice]
        let hasMore: Bool?
        let nextPageToken: String?

        private enum CodingKeys: String, CodingKey {
            case voices
            case hasMore = "has_more", nextPageToken = "next_page_token"
        }
    }

    /// GET metadata, never synthesize speech just to check credentials.
    static func voices(key: String) async throws -> [ElevenLabsVoice] {
        guard validKey(key) else { throw Failure.invalidKey }
        var found: [ElevenLabsVoice] = []
        var seen = Set<String>()
        var tokens = Set<String>()
        var token: String?

        // Up to three pages; the first page includes the default voices.
        // Keys need read access to voices in addition to text-to-speech.
        for _ in 0..<3 {
            var components = URLComponents(url: endpoint.appendingPathComponent("v2").appendingPathComponent("voices"),
                                          resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "page_size", value: "100")]
            if let token { components.queryItems?.append(URLQueryItem(name: "next_page_token", value: token)) }
            guard let url = components.url else { throw Failure.invalidResponse }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue(key, forHTTPHeaderField: "xi-api-key")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let data = try await load(request, limit: maxVoiceListBytes, audio: false)
            guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw Failure.invalidResponse }
            for voice in page.voices where validVoiceID(voice.voiceID) && !voice.name.isEmpty
                && !voice.name.contains(key) && !voice.voiceID.contains(key) && seen.insert(voice.voiceID).inserted {
                found.append(ElevenLabsVoice(voiceID: voice.voiceID, name: String(voice.name.prefix(120))))
            }
            guard page.hasMore == true, let next = page.nextPageToken, !next.isEmpty,
                  next.utf8.count <= 1024, !next.contains(key), tokens.insert(next).inserted else { break }
            token = next
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Flash v2.5 understands English, Russian and Ukrainian. The documented
    /// 24 kHz mono signed little-endian PCM is available on the free API tier.
    /// Wrap it in WAV so both playback and the existing audio-export merger
    /// consume the same verified format as the OpenAI voice path.
    static func speak(text: String, voiceID: String, speed: Double = 1) async throws -> Data {
        guard let key = KeychainStore.read(keyName), validKey(key) else { throw Failure.invalidKey }
        guard validVoiceID(voiceID) else { throw Failure.invalidVoice }
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.utf8.count <= 16_000, speed.isFinite else { throw Failure.invalidResponse }

        var components = URLComponents(url: endpoint.appendingPathComponent("v1").appendingPathComponent("text-to-speech").appendingPathComponent(voiceID),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "output_format", value: "pcm_24000")]
        guard let url = components.url else { throw Failure.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "text": input, "model_id": modelID,
            "voice_settings": ["speed": min(1.2, max(0.7, speed))]
        ])
        let pcm = try await load(request, limit: maxPCMBytes, audio: true)
        guard !pcm.isEmpty, pcm.count.isMultiple(of: 2) else { throw Failure.invalidResponse }
        return OpenAIVoiceClient.wave(pcm)
    }

    private static func load(_ request: URLRequest, limit: Int, audio: Bool) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = audio ? 60 : 20
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: NoRedirect(pin: nil), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme == "https", http.url?.host == host else { throw Failure.invalidResponse }
        guard http.statusCode == 200 else { throw Failure.http(http.statusCode) }
        guard http.expectedContentLength <= Int64(limit) else { throw Failure.tooLarge }
        let mime = http.mimeType?.lowercased() ?? ""
        if audio {
            // A raw PCM response has no file magic. Reject JSON, HTML, and
            // unsupported containers rather than treating errors as samples.
            guard mime == "application/octet-stream" || mime == "audio/pcm"
                    || mime == "audio/raw" || mime == "audio/l16"
                    || mime == "audio/x-pcm" || mime == "audio/x-raw" else { throw Failure.invalidResponse }
        } else {
            guard mime == "application/json" else { throw Failure.invalidResponse }
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw Failure.tooLarge }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }

    enum Failure: LocalizedError {
        case invalidKey, invalidVoice, invalidResponse, tooLarge, http(Int)

        var errorDescription: String? {
            switch self {
            case .invalidKey:
                return CatalogLanguage.text("ElevenLabs: проверьте API-ключ.", "ElevenLabs: check the API key.", "ElevenLabs: перевірте API-ключ.")
            case .invalidVoice:
                return CatalogLanguage.text("ElevenLabs: выберите голос из доступного списка.", "ElevenLabs: choose an available voice.", "ElevenLabs: виберіть доступний голос.")
            case .invalidResponse:
                return CatalogLanguage.text("ElevenLabs: некорректный ответ сервиса.", "ElevenLabs: invalid service response.", "ElevenLabs: некоректна відповідь сервісу.")
            case .tooLarge:
                return CatalogLanguage.text("ElevenLabs: ответ превышает допустимый размер.", "ElevenLabs: response exceeds the size limit.", "ElevenLabs: відповідь перевищує допустимий розмір.")
            case .http(let status):
                // Never expose the response body, which can include user data.
                return "ElevenLabs · HTTP \(status)"
            }
        }
    }
}
