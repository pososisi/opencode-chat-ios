import Foundation

/// Explicit permission for one reference-profile upload. A chat or message
/// cannot confer speaker permission on its own; the UI must create this only
/// after the owner has requested reference storage and attested authority.
struct VoiceStudioReferenceConsent: Codable, Equatable, Sendable {
    enum Basis: String, Codable, CaseIterable, Sendable {
        case ownVoice = "own_voice"
        case speakerPermission = "speaker_permission"
    }
    let scope: String
    let basis: Basis
    let requestID: UUID
    let authorizedAt: Date

    init(scope: String, basis: Basis, requestID: UUID = UUID(), authorizedAt: Date = Date()) {
        self.scope = scope
        self.basis = basis
        self.requestID = requestID
        self.authorizedAt = authorizedAt
    }

    var publicID: String { "vsref-" + requestID.uuidString.lowercased() }
    var profileName: String { Self.profileName(for: publicID) }
    static let profilePrefix = "Opened Chat reference "
    static func profileName(for publicID: String) -> String { profilePrefix + publicID }
    static func validPublicID(_ id: String) -> Bool {
        guard id.hasPrefix("vsref-"), let uuid = UUID(uuidString: String(id.dropFirst(6))) else { return false }
        return id == "vsref-" + uuid.uuidString.lowercased()
    }
    func valid(now: Date = Date()) -> Bool {
        !scope.isEmpty && scope.utf8.count <= 2048 &&
        !scope.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) &&
        now.timeIntervalSince(authorizedAt) >= -5 && now.timeIntervalSince(authorizedAt) <= 300
    }
}

/// This record belongs only in the owner's local credential-bound storage.
/// Never send this record to an agent; only `publicID` is agent-facing.
struct VoiceStudioReferenceHandle: Codable, Equatable, Sendable {
    let publicID: String
    let scope: String
    let endpoint: String
    let profileID: String
    let profileName: String
    let model: String
    let createdAt: Date
    let expiresAt: Date
    let basis: VoiceStudioReferenceConsent.Basis

    static let lifetime: TimeInterval = 24 * 3600 // local use, not server retention

    static func validProfileID(_ value: String) -> Bool {
        // Current native /profiles creates eight lowercase hex digits.
        value.utf8.count == 8 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    func matches(endpoint: String, scope: String, now: Date = Date(), allowExpired: Bool = false) -> Bool {
        self.endpoint == endpoint && self.scope == scope && !scope.isEmpty &&
        Self.validProfileID(profileID) && VoiceStudioReferenceConsent.validPublicID(publicID) &&
        profileName == VoiceStudioReferenceConsent.profileName(for: publicID) &&
        !model.isEmpty && createdAt.timeIntervalSince(now) <= 5 &&
        expiresAt > createdAt && expiresAt.timeIntervalSince(createdAt) <= Self.lifetime &&
        (allowExpired || now < expiresAt)
    }
}

/// A local bounded PCM16 WAV reference. Strict chunk framing and duration
/// guard the upload independently of any claimed recorder metadata.
enum VoiceStudioReferenceAudio {
    static let maximumBytes = 8 * 1024 * 1024
    static let maximumSeconds: Double = 30
    static func duration(_ input: Data) -> Double? {
        guard input.count >= 44, input.count <= maximumBytes else { return nil }
        let d = input.startIndex == 0 ? input : Data(input)
        guard d.startIndex == 0, d.prefix(4) == Data("RIFF".utf8), d[8..<12] == Data("WAVE".utf8) else { return nil }
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i+1]) << 8 }
        func u32(_ i: Int) -> Int {
            Int(d[i]) | Int(d[i+1]) << 8 | Int(d[i+2]) << 16 | Int(d[i+3]) << 24
        }
        guard u32(4) + 8 == d.count else { return nil }
        var index = 12
        var byteRate: Int?, alignment: Int?, sampleBytes: Int?
        while index + 8 <= d.count {
            let len = u32(index+4), start = index+8
            guard len <= d.count-start else { return nil }
            let label = d[index..<(index+4)]
            if label == Data("fmt ".utf8) {
                guard byteRate == nil, len >= 16,
                      u16(start) == 1, (1...2).contains(u16(start+2)),
                      (8_000...96_000).contains(u32(start+4)), u16(start+14) == 16 else { return nil }
                let block = u16(start+2) * 2, rate = u32(start+4) * block
                guard u16(start+12) == block, u32(start+8) == rate else { return nil }
                alignment = block; byteRate = rate
            } else if label == Data("data".utf8) {
                guard sampleBytes == nil, len > 0 else { return nil }
                sampleBytes = len
            }
            index = start + len + (len & 1)
            guard index <= d.count else { return nil }
        }
        guard index == d.count, let bytes = sampleBytes, let rate = byteRate, let block = alignment,
              bytes % block == 0 else { return nil }
        let seconds = Double(bytes) / Double(rate)
        return (1...maximumSeconds).contains(seconds) ? seconds : nil
    }
}

/// A network failure after POST can leave a saved reference. Never retry
/// automatically under the same owner approval, even if a response was lost.
actor VoiceStudioReferenceAttemptGate {
    static let shared = VoiceStudioReferenceAttemptGate()
    private var recent: [UUID: Date] = [:]
    func claim(_ consent: VoiceStudioReferenceConsent, now: Date = Date()) -> Bool {
        recent = recent.filter { now.timeIntervalSince($0.value) <= 600 }
        guard consent.valid(now: now), recent[consent.requestID] == nil, recent.count < 512 else { return false }
        recent[consent.requestID] = now
        return true
    }
    /// Only release a reservation when the caller knows no POST started.
    func releaseBeforeUpload(_ consent: VoiceStudioReferenceConsent) {
        recent.removeValue(forKey: consent.requestID)
    }
}
