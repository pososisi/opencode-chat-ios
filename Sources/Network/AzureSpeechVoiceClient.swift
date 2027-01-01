import Foundation
import NaturalLanguage

/// Regional Speech resource endpoints only. Region is a closed enum rather
/// than a URL field, so no user-provided hostname can receive the credentials.
enum AzureSpeechRegion: String, CaseIterable, Identifiable, Codable {
    case australiaEast = "australiaeast", brazilSouth = "brazilsouth"
    case canadaCentral = "canadacentral", canadaEast = "canadaeast"
    case centralUS = "centralus", eastAsia = "eastasia", eastUS = "eastus", eastUS2 = "eastus2"
    case franceCentral = "francecentral", germanyWestCentral = "germanywestcentral"
    case centralIndia = "centralindia", italyNorth = "italynorth"
    case japanEast = "japaneast", japanWest = "japanwest", koreaCentral = "koreacentral"
    case northCentralUS = "northcentralus", northEurope = "northeurope", norwayEast = "norwayeast"
    case qatarCentral = "qatarcentral", southAfricaNorth = "southafricanorth"
    case southCentralUS = "southcentralus", southeastAsia = "southeastasia"
    case swedenCentral = "swedencentral", switzerlandNorth = "switzerlandnorth", switzerlandWest = "switzerlandwest"
    case uaenorth = "uaenorth", ukSouth = "uksouth", ukWest = "ukwest"
    case westCentralUS = "westcentralus", westEurope = "westeurope", westUS = "westus", westUS2 = "westus2", westUS3 = "westus3"

    var id: String { rawValue }
    var host: String { rawValue + ".tts.speech.microsoft.com" }
    var baseURL: URL { URL(string: "https://" + host)! }
}

/// A local heuristic for choosing a language-specific agent voice. It never
/// sends text to a language detection API, and does not pretend unsupported
/// languages can use a Russian or English neural voice.
enum AgentSynthesisLanguage {
    static func detect(_ text: String) -> String {
        let sample = String(text.prefix(4_096))
        let lower = sample.lowercased()
        let cyrillic = lower.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        if cyrillic && lower.contains(where: { "іїєґ".contains($0) }) { return "uk" }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        if let language = recognizer.dominantLanguage?.rawValue { return language }
        if cyrillic { return AppLanguage.current.code == "uk" ? "uk" : "ru" }
        return AppLanguage.current.code
    }
}

struct AzureSpeechVoice: Codable, Identifiable, Hashable {
    let shortName: String
    let name: String
    let locale: String
    let voiceType: String?
    let status: String?
    var id: String { shortName }
    var language: String { String(locale.prefix(2)) }

    private enum CodingKeys: String, CodingKey {
        case shortName = "ShortName", name = "DisplayName", locale = "Locale"
        case voiceType = "VoiceType", status = "Status"
    }
}

enum AzureSpeechVoiceClient {
    /// Atomic Keychain credential containing the resource key and its matching
    /// region. Existing backup redaction scans .credentials.* JSON key fields.
    static let credentialsName = "opened.voice.azure.credentials.speech"
    static let supportedLanguages = ["ru", "uk", "en"]
    private static let supportedLocales = ["ru-RU", "uk-UA", "en-US", "en-GB"]

    struct Credentials: Codable {
        let key: String
        let region: AzureSpeechRegion
    }

    static var credentials: Credentials? {
        guard let value = KeychainStore.read(credentialsName),
              let data = value.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(Credentials.self, from: data),
              validKey(decoded.key) else { return nil }
        return decoded
    }

    static var hasKey: Bool { credentials != nil }

    static func save(key: String, region: AzureSpeechRegion) throws {
        guard validKey(key) else { throw Failure.invalidKey }
        let bytes = try JSONEncoder().encode(Credentials(key: key, region: region))
        guard let encoded = String(data: bytes, encoding: .utf8),
              KeychainStore.save(encoded, for: credentialsName) else { throw Failure.keychain }
    }

    static func removeKey() { KeychainStore.delete(credentialsName) }

    static func validKey(_ key: String) -> Bool {
        !key.isEmpty && key.utf8.count <= 4096 && key.utf8.allSatisfy { (33...126).contains($0) }
    }

    /// Standard GA neural voice names only: no custom, preview, HD or personal
    /// voice identifiers, and no markup/path characters.
    static func locale(for voiceID: String) -> String? {
        guard voiceID.utf8.count <= 128,
              let locale = supportedLocales.first(where: { voiceID.hasPrefix($0 + "-") }),
              voiceID.hasSuffix("Neural"), !voiceID.localizedCaseInsensitiveContains("HD"),
              !voiceID.localizedCaseInsensitiveContains("Multilingual"),
              !voiceID.localizedCaseInsensitiveContains("PersonalVoice"),
              voiceID.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 })
        else { return nil }
        return locale
    }

    static func voiceID(_ id: String, matches language: String) -> Bool {
        locale(for: id).map { $0.hasPrefix(language + "-") } ?? false
    }

    /// Read-only verification; no generated voice or speech charges.
    static func voices(key: String, region: AzureSpeechRegion) async throws -> [AzureSpeechVoice] {
        guard validKey(key) else { throw Failure.invalidKey }
        let url = region.baseURL.appendingPathComponent("cognitiveservices").appendingPathComponent("voices").appendingPathComponent("list")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body = try await load(request, region: region, limit: 4 * 1024 * 1024, audio: false)
        guard let voices = try? JSONDecoder().decode([AzureSpeechVoice].self, from: body) else { throw Failure.invalidResponse }
        var seen = Set<String>()
        return voices.filter { voice in
            voice.status == "GA" && voice.voiceType == "Neural" && locale(for: voice.shortName) == voice.locale
                && !voice.name.isEmpty && !voice.name.contains(key) && !voice.shortName.contains(key)
                && seen.insert(voice.shortName).inserted
        }.sorted { $0.shortName < $1.shortName }
    }

    /// Escape all text in XML, including control-code rejection. The generated
    /// SSML contains only plain spoken text and a previously validated voice.
    static func escapedXML(_ raw: String) -> String {
        let safe = raw.unicodeScalars.filter { scalar in
            let value = scalar.value
            return value == 9 || value == 10 || value == 13 ||
                (0x20...0xD7FF).contains(value) || (0xE000...0xFFFD).contains(value) ||
                (0x10000...0x10FFFF).contains(value)
        }
        var result = String()
        for scalar in safe { result.unicodeScalars.append(scalar) }
        return result
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    static func speak(text: String, voiceID: String, speed: Double = 1) async throws -> Data {
        guard let credentials else { throw Failure.invalidKey }
        guard let locale = locale(for: voiceID) else { throw Failure.invalidVoice }
        guard speed.isFinite else { throw Failure.invalidResponse }
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.utf8.count <= 16_000 else { throw Failure.invalidResponse }
        let escaped = escapedXML(input)
        guard !escaped.isEmpty else { throw Failure.invalidResponse }
        let rate = Int(((min(1.2, max(0.7, speed)) - 1) * 100).rounded())
        let ssmlRate = rate >= 0 ? "+\(rate)%" : "\(rate)%"
        let ssml = """
        <speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" xml:lang="\(locale)"><voice name="\(voiceID)"><prosody rate="\(ssmlRate)">\(escaped)</prosody></voice></speak>
        """
        var request = URLRequest(url: credentials.region.baseURL.appendingPathComponent("cognitiveservices").appendingPathComponent("v1"))
        request.httpMethod = "POST"
        request.setValue(credentials.key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        request.setValue("application/ssml+xml", forHTTPHeaderField: "Content-Type")
        request.setValue("riff-24khz-16bit-mono-pcm", forHTTPHeaderField: "X-Microsoft-OutputFormat")
        request.setValue("OpenedChat", forHTTPHeaderField: "User-Agent")
        request.httpBody = Data(ssml.utf8)
        let audio = try await load(request, region: credentials.region, limit: 24_000 * 2 * 90 + 4096, audio: true)
        guard audio.count >= 44, audio.prefix(4) == Data("RIFF".utf8), audio.dropFirst(8).prefix(4) == Data("WAVE".utf8)
        else { throw Failure.invalidResponse }
        return audio
    }

    private static func load(_ request: URLRequest, region: AzureSpeechRegion, limit: Int, audio: Bool) async throws -> Data {
        guard request.url?.scheme == "https", request.url?.host == region.host else { throw Failure.invalidResponse }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = audio ? 60 : 20
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration, delegate: NoRedirect(pin: nil), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https",
              http.url?.host == region.host else { throw Failure.invalidResponse }
        guard http.statusCode == 200 else { throw Failure.http(http.statusCode) }
        guard http.expectedContentLength <= Int64(limit) else { throw Failure.tooLarge }
        let mime = http.mimeType?.lowercased() ?? ""
        if audio {
            guard ["audio/wav", "audio/x-wav", "audio/vnd.wave", "audio/wave", "application/octet-stream"].contains(mime)
            else { throw Failure.invalidResponse }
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
        case invalidKey, invalidVoice, invalidResponse, tooLarge, keychain, http(Int)
        var errorDescription: String? {
            switch self {
            case .invalidKey:
                return CatalogLanguage.text("Azure Speech: проверьте ключ и регион ресурса.", "Azure Speech: check the resource key and region.", "Azure Speech: перевірте ключ і регіон ресурсу.")
            case .invalidVoice:
                return CatalogLanguage.text("Azure Speech: выберите доступный стандартный голос.", "Azure Speech: choose an available standard voice.", "Azure Speech: виберіть доступний стандартний голос.")
            case .invalidResponse:
                return CatalogLanguage.text("Azure Speech: некорректный ответ сервиса.", "Azure Speech: invalid service response.", "Azure Speech: некоректна відповідь сервісу.")
            case .tooLarge:
                return CatalogLanguage.text("Azure Speech: ответ превышает лимит размера.", "Azure Speech: response exceeds the size limit.", "Azure Speech: відповідь перевищує ліміт розміру.")
            case .keychain:
                return CatalogLanguage.text("Не удалось сохранить ключ в Keychain.", "Could not save the key to Keychain.", "Не вдалося зберегти ключ у Keychain.")
            case .http(let status):
                return "Azure Speech · HTTP \(status)"
            }
        }
    }
}
