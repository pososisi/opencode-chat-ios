import Foundation
import CryptoKit

/// One device-wide (not engine/project-specific) Keychain record owns the
/// endpoint, secret, verified catalogue and selections. A new endpoint never
/// inherits the previous endpoint's key or consent. No server/MEGA sync path.
enum VoiceStudioPreferences {
    private static let slot = "opened.voicestudio.credentials.configuration"
    private static let lock = NSLock()

    struct Choice: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        // Optional declared languages; older records decode without this field.
        var languages: [String]? = nil
        var supportsCloning: Bool? = nil
    }

    struct Snapshot: Equatable {
        let configuration: VoiceStudioConfiguration
        let credentialFingerprint: String
        let revision: UUID
        let verifiedAt: Date
        let ttsModels: [Choice]
        let voicesByModel: [String: [Choice]]
        let activeSTT: Choice?
        let authenticationRequired: Bool
        let hasKey: Bool
        let ttsAuthorized: Bool
        let sttAuthorized: Bool

        var voices: [Choice] {
            configuration.ttsModel.map { voicesByModel[$0] ?? [] } ?? []
        }
        func voices(for model: String) -> [Choice] { voicesByModel[model] ?? [] }

        var ttsReady: Bool {
            guard let model = configuration.ttsModel, let voice = configuration.voiceID else { return false }
            return ttsModels.contains { $0.id == model } && voices.contains { $0.id == voice }
        }
        var sttReady: Bool {
            guard let model = configuration.sttModel else { return false }
            return activeSTT?.id == model
        }
    }

    private struct Record: Codable {
        let version: Int
        let configuration: VoiceStudioConfiguration
        let key: String
        let revision: UUID
        let verifiedAt: Date
        let ttsModels: [Choice]
        let voicesByModel: [String: [Choice]]
        let activeSTT: Choice?
        let authenticationRequired: Bool
        let ttsAuthorized: Bool
        let sttAuthorized: Bool

        var snapshot: Snapshot {
            let material = Data((configuration.endpoint + "\u{1f}" + key).utf8)
            let fingerprint = SHA256.hash(data: material).map { String(format: "%02x", $0) }.joined()
            return Snapshot(configuration: configuration, credentialFingerprint: fingerprint, revision: revision,
                            verifiedAt: verifiedAt, ttsModels: ttsModels, voicesByModel: voicesByModel, activeSTT: activeSTT,
                            authenticationRequired: authenticationRequired, hasKey: !key.isEmpty,
                            ttsAuthorized: ttsAuthorized, sttAuthorized: sttAuthorized)
        }

        func with(configuration: VoiceStudioConfiguration, ttsAuthorized: Bool? = nil, sttAuthorized: Bool? = nil) -> Record {
            .init(version: version, configuration: configuration, key: key, revision: UUID(),
                  verifiedAt: verifiedAt, ttsModels: ttsModels, voicesByModel: voicesByModel, activeSTT: activeSTT,
                  authenticationRequired: authenticationRequired,
                  ttsAuthorized: ttsAuthorized ?? self.ttsAuthorized,
                  sttAuthorized: sttAuthorized ?? self.sttAuthorized)
        }
    }

    enum Failure: Error {
        case invalidEndpoint, missingKey, invalidKey, stale, storage, invalidChoice
    }

    private static func locked<T>(_ operation: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try operation()
    }

    private static func read() -> Record? {
        guard let raw = KeychainStore.read(slot), raw.utf8.count <= 1_048_576,
              let record = try? JSONDecoder().decode(Record.self, from: Data(raw.utf8)),
              record.version == 1,
              VoiceStudioClient.normalizedEndpoint(record.configuration.endpoint) == record.configuration.endpoint,
              validKey(record.key), !record.authenticationRequired || !record.key.isEmpty else { return nil }
        return record
    }

    private static func persist(_ record: Record) throws {
        let data = try JSONEncoder().encode(record)
        guard data.count <= 1_048_576,
              KeychainStore.save(String(decoding: data, as: UTF8.self), for: slot),
              read()?.snapshot == record.snapshot else { throw Failure.storage }
    }

    static var snapshot: Snapshot? { locked { read()?.snapshot } }

    static func isCurrent(_ snapshot: Snapshot) -> Bool {
        locked { read()?.snapshot == snapshot }
    }

    /// No key is returned to the UI. A runtime client can only be constructed
    /// for a snapshot that still matches the exact record, including choices.
    static func client(for snapshot: Snapshot) throws -> VoiceStudioClient {
        try locked {
            guard let saved = read(), saved.snapshot == snapshot else { throw Failure.stale }
            return try VoiceStudioClient(endpoint: saved.configuration.endpoint, key: saved.key)
        }
    }

    static func validKey(_ value: String) -> Bool {
        value.utf8.count <= 4096 && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    private static func safe(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 256 &&
            !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    private static func choices(_ values: [Choice], secret: String) -> [Choice] {
        var seen = Set<String>()
        return values.prefix(512).filter { safe($0.id) && safe($0.name) &&
            (secret.isEmpty || (!$0.id.contains(secret) && !$0.name.contains(secret))) &&
            seen.insert($0.id).inserted }
    }

    /// Explicit metadata probe only. A replacement key is used only here for
    /// the user-entered address. Nil retains the key solely at the identical
    /// canonical endpoint; no-key mode must be explicitly selected.
    /// Failed verification never mutates the last verified configuration.
    @MainActor
    static func verify(endpoint input: String, replacementKey: String?, useNoKey: Bool,
                       expected: Snapshot?, transport: VoiceStudioClient.Transport? = nil,
                       onTrustBoundaryChanged: @MainActor () -> Void = {}) async throws -> Snapshot {
        guard let endpoint = VoiceStudioClient.normalizedEndpoint(input) else { throw Failure.invalidEndpoint }
        guard !useNoKey || replacementKey == nil else { throw Failure.invalidKey }
        let original = try locked { () throws -> Record? in
            let current = read()
            guard current?.snapshot == expected else { throw Failure.stale }
            return current
        }
        let key: String
        if useNoKey {
            key = ""
        } else if let replacementKey {
            guard !replacementKey.isEmpty, validKey(replacementKey) else { throw Failure.invalidKey }
            key = replacementKey
        } else if let original, original.configuration.endpoint == endpoint {
            key = original.key
        } else {
            throw Failure.missingKey
        }
        let client = try VoiceStudioClient(endpoint: endpoint, key: key, transport: transport)
        let catalogue = try await client.discover()
        try Task.checkCancellation()
        guard !catalogue.authenticationRequired || !key.isEmpty else { throw Failure.missingKey }
        let models = choices(catalogue.ttsEngines.map { engine in
            .init(id: engine.id, name: engine.name, languages: engine.languages.map { Array($0.prefix(128)) }, supportsCloning: engine.supportsCloning)
        }, secret: key)
        let voicesByModel = Dictionary(uniqueKeysWithValues: models.map { model in
            (model.id, choices(catalogue.voices(for: model.id).map { .init(id: $0.id, name: $0.name) }, secret: key))
        })
        let sttChoice = catalogue.activeSTT.flatMap {
            choices([.init(id: $0.id, name: $0.name)], secret: key).first
        }
        let sameCredentials = original?.configuration.endpoint == endpoint && original?.key == key
        // New trust boundary: all choices reset; no recording/text can route
        // there until the owner explicitly chooses a model and a provider.
        let old = sameCredentials ? original?.configuration : nil
        let model = old?.ttsModel.flatMap { id in models.contains { $0.id == id } ? id : nil }
        let voice = old?.voiceID.flatMap { id in model.flatMap { voicesByModel[$0] }?.contains { $0.id == id } == true ? id : nil }
        let stt = old?.sttModel.flatMap { id in sttChoice?.id == id ? id : nil }
        let configuration = VoiceStudioConfiguration(endpoint: endpoint, ttsModel: model, voiceID: voice, sttModel: stt)
        let record = Record(version: 1, configuration: configuration, key: key, revision: UUID(),
                            verifiedAt: Date(), ttsModels: models, voicesByModel: voicesByModel, activeSTT: sttChoice,
                            authenticationRequired: catalogue.authenticationRequired,
                            ttsAuthorized: sameCredentials && original?.ttsAuthorized == true,
                            sttAuthorized: sameCredentials && original?.sttAuthorized == true)
        let next = try locked {
            try Task.checkCancellation()
            guard read()?.snapshot == expected else { throw Failure.stale }
            try persist(record)
            return record.snapshot
        }
        // Same main-actor synchronous step as the successful commit. No
        // cancellable suspension between replacing credentials and clearing
        // a previous opt-in to sending text/audio to a different destination.
        if original?.snapshot.credentialFingerprint != next.credentialFingerprint { onTrustBoundaryChanged() }
        return next
    }

    static func select(ttsModel: String?, voiceID: String?, sttModel: String?,
                       expected: Snapshot) throws -> Snapshot {
        try locked {
            guard let record = read(), record.snapshot == expected else { throw Failure.stale }
            guard ttsModel.map({ id in record.ttsModels.contains { $0.id == id } }) ?? true,
                  voiceID.map({ id in ttsModel.flatMap { record.voicesByModel[$0] }?.contains { $0.id == id } == true }) ?? true,
                  sttModel.map({ record.activeSTT?.id == $0 }) ?? true else { throw Failure.invalidChoice }
            let configuration = VoiceStudioConfiguration(endpoint: record.configuration.endpoint,
                                                         ttsModel: ttsModel, voiceID: voiceID, sttModel: sttModel)
            let next = record.with(configuration: configuration)
            try persist(next)
            return next.snapshot
        }
    }

    /// The owner separately approves sending reply text or recorded audio to
    /// the exact verified endpoint/key. Consent is persisted atomically with
    /// the record before the caller selects a provider. Reconfiguration clears
    /// both flags even if the app exits immediately after saving the new record.
    static func authorize(tts: Bool, expected: Snapshot) throws -> Snapshot {
        try locked {
            guard let record = read(), record.snapshot == expected else { throw Failure.stale }
            guard tts ? expected.ttsReady : expected.sttReady else { throw Failure.invalidChoice }
            let next = record.with(configuration: record.configuration,
                                   ttsAuthorized: tts ? true : nil,
                                   sttAuthorized: tts ? nil : true)
            try persist(next)
            return next.snapshot
        }
    }

    /// Destructive only after explicit owner confirmation. KeychainStore's
    /// delete API does not return a status, so verify removal by readback.
    static func disconnect(expected: Snapshot) throws {
        try locked {
            guard read()?.snapshot == expected else { throw Failure.stale }
            KeychainStore.delete(slot)
            guard KeychainStore.read(slot) == nil else { throw Failure.storage }
        }
    }
}
