import Foundation
import CryptoKit

extension Notification.Name {
    static let openedVoiceNoteChanged = Notification.Name("openedchat.voice-note.changed")
}

/// An immutable local audio receipt. The scope and path components are hashes,
/// not server credentials, message text, or an agent-provided file path.
struct VoiceNoteRecord: Equatable, Sendable {
    let id: UUID
    let filename: String
    let duration: TimeInterval
    let byteCount: Int
    let sha256: String
    let createdAt: Date
    let transcript: String? // Private pending retry text; never a visible caption.
    let transcriptSHA256: String?
    func matchesTranscript(_ text: String) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, let transcriptSHA256 else { return false }
        return Self.transcriptDigest(normalized) == transcriptSHA256
    }
    fileprivate static func transcriptDigest(_ text: String) -> String {
        SHA256.hash(data: Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
    fileprivate let scopeKey: String
    fileprivate let conversationKey: String
    fileprivate let entryKey: String
    fileprivate let pending: Bool
    let accepted: Bool
    let deliveryUncertain: Bool
    fileprivate let acceptedMessageKey: String?
    var hasAcceptedIdentity: Bool { acceptedMessageKey != nil }
    var isPending: Bool { pending }
    func belongsTo(scope: String, conversationID: String) -> Bool {
        guard !scope.isEmpty, !conversationID.isEmpty, scope.utf8.count <= 4096, conversationID.utf8.count <= 4096 else { return false }
        func digest(_ value: String) -> String {
            SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        return digest(scope) == scopeKey && digest(conversationID) == conversationKey
    }
    func matchesOpenCodeIdentity(_ messageID: String) -> Bool {
        if let acceptedMessageKey {
            return SHA256.hash(data: Data(messageID.utf8)).map { String(format: "%02x", $0) }.joined() == acceptedMessageKey
        }
        return openCodeMessageID == messageID
    }
    /// OpenCode v2 API accepts caller-generated msg_ IDs and treats admission
    /// of the same ID in the same conversation idempotently.
    var openCodeMessageID: String {
        let milliseconds = UInt64(max(0, createdAt.timeIntervalSince1970 * 1000))
        let sortable = (milliseconds &* 4096) & 0xffffffffffff
        let suffix = id.uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(14)
        return "msg_" + String(format: "%012llx", sortable) + suffix
    }
}

/// Managed turns use the same ordinary text input envelope as typed prompts.
enum VoiceNoteWire {
    static func managedTextInput(for note: VoiceNoteRecord) throws -> [[String: Any]] {
        guard note.isPending, let text = note.transcript, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw VoiceNoteStorageError.invalid }
        return [["type": "text", "text": text, "text_elements": [String]()]]
    }
}

enum VoiceNoteStorageError: LocalizedError {
    case invalid, conflict, missing
    var errorDescription: String? {
        switch self {
        case .invalid: return "Invalid voice recording."
        case .conflict: return "Voice recording identity changed."
        case .missing: return "The local voice recording is unavailable."
        }
    }
}

/// File operations are serialized; audio is never sent by this layer. Each committed
/// entry is a directory atomically moved from a private staging location. No
/// separate append-only index, so there is no index/audio publication race.
final class VoiceNoteFileStore: @unchecked Sendable {
    private struct Metadata: Codable {
        let id: UUID
        let filename: String
        let duration: TimeInterval
        let byteCount: Int
        let sha256: String
        let createdAt: Date
        let transcript: String?
        var transcriptSHA256: String? = nil
        var accepted: Bool? = nil
        var deliveryUncertain: Bool? = nil
        var acceptedMessageKey: String? = nil
    }
    private let root: URL
    private let lock = NSRecursiveLock()
    private let fm = FileManager.default
    private static let maximum = 20 * 1024 * 1024

    init(rootURL: URL) { root = rootURL }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private static func key(_ text: String) throws -> String {
        guard !text.isEmpty, text.utf8.count <= 4096 else { throw VoiceNoteStorageError.invalid }
        return digest(Data(text.utf8))
    }
    private static func validFilename(_ name: String) -> Bool {
        name.utf8.count <= 128 && name.range(of: #"^[A-Za-z0-9_-]+\.(m4a|wav|aac|mp3|caf)$"#,
                                             options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func location(scope: String, conversation: String, entry: String, pending: Bool) -> URL {
        root.appendingPathComponent(scope, isDirectory: true)
            .appendingPathComponent(conversation, isDirectory: true)
            .appendingPathComponent(pending ? "pending" : "messages", isDirectory: true)
            .appendingPathComponent(entry, isDirectory: true)
    }
    private func location(_ record: VoiceNoteRecord) -> URL {
        location(scope: record.scopeKey, conversation: record.conversationKey, entry: record.entryKey, pending: record.pending)
    }
    private func ensureDirectory(_ url: URL) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        #if os(iOS)
        try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        var rootURL = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? rootURL.setResourceValues(values)
        #endif
    }
    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
    private func read(_ url: URL, maximum: Int) throws -> Data {
        let attributes = try fm.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue, size > 0, size <= maximum else {
            throw VoiceNoteStorageError.invalid
        }
        let bytes = try Data(contentsOf: url)
        guard bytes.count == size else { throw VoiceNoteStorageError.invalid }
        return bytes
    }
    private func observation(scope: String, conversation: String, entry: String, pending: Bool) throws -> VoiceNoteRecord {
        let directory = location(scope: scope, conversation: conversation, entry: entry, pending: pending)
        let metadata = try JSONDecoder().decode(Metadata.self, from: read(directory.appendingPathComponent("metadata.json"), maximum: 512 * 1024))
        let audioAttributes = try fm.attributesOfItem(atPath: directory.appendingPathComponent("audio").path)
        guard audioAttributes[.type] as? FileAttributeType == .typeRegular, Self.validFilename(metadata.filename), metadata.duration.isFinite, metadata.duration >= 0,
              (1...Self.maximum).contains(metadata.byteCount),
              metadata.sha256.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil,
              let size = (audioAttributes[.size] as? NSNumber)?.intValue,
              size == metadata.byteCount else { throw VoiceNoteStorageError.invalid }
        return VoiceNoteRecord(id: metadata.id, filename: metadata.filename, duration: metadata.duration,
                               byteCount: metadata.byteCount, sha256: metadata.sha256, createdAt: metadata.createdAt,
                               transcript: pending ? metadata.transcript : nil,
                               transcriptSHA256: metadata.transcriptSHA256 ?? metadata.transcript.map(VoiceNoteRecord.transcriptDigest),
                               scopeKey: scope,
                               conversationKey: conversation, entryKey: entry, pending: pending, accepted: metadata.accepted == true || !pending, deliveryUncertain: metadata.deliveryUncertain == true && pending, acceptedMessageKey: metadata.acceptedMessageKey)
    }

    // All directory identities are hash-derived, never filenames or paths from a server.
    func save(data: Data, filename: String, duration: TimeInterval, scope: String, conversationID: String,
              messageID: String, transcript: String? = nil, pending: Bool = false) throws -> VoiceNoteRecord {
        lock.lock(); defer { lock.unlock() }
        guard Self.validFilename(filename), duration.isFinite, duration >= 0, duration <= 86400,
              !data.isEmpty, data.count <= Self.maximum,
              !pending || (transcript?.utf8.count ?? 0) > 0,
              (transcript?.utf8.count ?? 0) <= 200_000 else { throw VoiceNoteStorageError.invalid }
        let s = try Self.key(scope), c = try Self.key(conversationID), e = try Self.key(messageID)
        let destination = location(scope: s, conversation: c, entry: e, pending: pending)
        if fm.fileExists(atPath: destination.path) {
            let old = try observation(scope: s, conversation: c, entry: e, pending: pending)
            guard old.sha256 == Self.digest(data) else { throw VoiceNoteStorageError.conflict }
            return old
        }
        let parent = destination.deletingLastPathComponent()
        try ensureDirectory(parent)
        let staging = parent.appendingPathComponent(".stage-" + UUID().uuidString, isDirectory: true)
        try ensureDirectory(staging)
        defer { try? fm.removeItem(at: staging) }
        let metadata = Metadata(id: UUID(), filename: filename, duration: duration, byteCount: data.count,
                                sha256: Self.digest(data), createdAt: Date(), transcript: transcript,
                                transcriptSHA256: transcript.map(VoiceNoteRecord.transcriptDigest))
        try write(data, to: staging.appendingPathComponent("audio"))
        try write(JSONEncoder().encode(metadata), to: staging.appendingPathComponent("metadata.json"))
        try fm.moveItem(at: staging, to: destination)
        return try observation(scope: s, conversation: c, entry: e, pending: pending)
    }

    func record(scope: String, conversationID: String, messageID: String) -> VoiceNoteRecord? {
        lock.lock(); defer { lock.unlock() }
        guard let s = try? Self.key(scope), let c = try? Self.key(conversationID), let e = try? Self.key(messageID) else { return nil }
        if let bound = try? observation(scope: s, conversation: c, entry: e, pending: false) { return bound }
        // Receipt identity survives a rare failed directory move. This still
        // uses the exact known server ID, not a transcript similarity match.
        let pending = pendingRecords(scope: scope, conversationID: conversationID)
            .filter { $0.acceptedMessageKey == e }
        return pending.count == 1 ? pending[0] : nil
    }

    func isBound(_ record: VoiceNoteRecord, messageID: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let entry = try? Self.key(messageID) else { return false }
        if let observed = try? observation(scope: record.scopeKey, conversation: record.conversationKey, entry: entry, pending: false) {
            return record.id == observed.id
        }
        guard let observed = try? observation(scope: record.scopeKey, conversation: record.conversationKey,
                                               entry: record.entryKey, pending: true), observed.id == record.id else { return false }
        return observed.acceptedMessageKey == entry || observed.openCodeMessageID == messageID
    }

    func pendingRecords(scope: String, conversationID: String) -> [VoiceNoteRecord] {
        lock.lock(); defer { lock.unlock() }
        guard let s = try? Self.key(scope), let c = try? Self.key(conversationID) else { return [] }
        let directory = location(scope: s, conversation: c, entry: "unused", pending: true).deletingLastPathComponent()
        let entries = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return entries.compactMap { url in
            let name = url.lastPathComponent
            guard name.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil else { return nil }
            return try? observation(scope: s, conversation: c, entry: name, pending: true)
        }.sorted { $0.createdAt < $1.createdAt }
    }

    func relocate(_ record: VoiceNoteRecord, scope: String, conversationID: String,
                  messageID: String? = nil) throws -> VoiceNoteRecord {
        lock.lock(); defer { lock.unlock() }
        let s = try Self.key(scope), c = try Self.key(conversationID)
        guard record.pending, record.scopeKey == s else { throw VoiceNoteStorageError.conflict }
        let e = try messageID.map(Self.key) ?? record.entryKey
        let pending = messageID == nil
        let target = location(scope: s, conversation: c, entry: e, pending: pending)
        let original = location(record)
        if fm.fileExists(atPath: target.path) {
            let existing = try observation(scope: s, conversation: c, entry: e, pending: pending)
            guard existing.id == record.id else { throw VoiceNoteStorageError.conflict }
            return existing
        }
        let proven = try observation(scope: record.scopeKey, conversation: record.conversationKey,
                                     entry: record.entryKey, pending: record.pending)
        guard proven.id == record.id, proven.sha256 == record.sha256,
              pending || proven.acceptedMessageKey == nil || proven.acceptedMessageKey == e else { throw VoiceNoteStorageError.conflict }
        try ensureDirectory(target.deletingLastPathComponent())
        try fm.moveItem(at: original, to: target)
        if !pending {
            let clean = Metadata(id: proven.id, filename: proven.filename, duration: proven.duration,
                                 byteCount: proven.byteCount, sha256: proven.sha256, createdAt: proven.createdAt, transcript: nil,
                                 transcriptSHA256: proven.transcriptSHA256, accepted: true)
            if let encoded = try? JSONEncoder().encode(clean) {
                try? write(encoded, to: target.appendingPathComponent("metadata.json"))
            }
        }
        return try observation(scope: s, conversation: c, entry: e, pending: pending)
    }

    /// Resolve the exact pending recording in the chosen chat; no old view
    /// object, matching phrase, or caller-provided path may redirect the send.
    func openCodePendingForSubmission(_ record: VoiceNoteRecord, scope: String, conversationID: String, transcript: String) throws -> VoiceNoteRecord {
        lock.lock(); defer { lock.unlock() }
        guard let current = pendingRecords(scope: scope, conversationID: conversationID).first(where: { $0.id == record.id }),
              current.sha256 == record.sha256, !current.accepted, current.matchesTranscript(transcript) else {
            throw VoiceNoteStorageError.conflict
        }
        return current
    }

    // OpenCode v2 supports same-ID retry even when the first response was
    // lost. Managed engines still use the strict one-shot markSubmitting.
    func markOpenCodeSubmitting(_ record: VoiceNoteRecord, scope: String, conversationID: String, transcript: String) throws -> VoiceNoteRecord {
        lock.lock(); defer { lock.unlock() }
        let current = try openCodePendingForSubmission(record, scope: scope, conversationID: conversationID, transcript: transcript)
        _ = try audioData(for: current)
        if current.deliveryUncertain { return current }
        return try markSubmitting(current)
    }

    func recordForOpenCodeUser(scope: String, conversationID: String, messageID: String, text: String) -> VoiceNoteRecord? {
        lock.lock(); defer { lock.unlock() }
        if let receipt = record(scope: scope, conversationID: conversationID, messageID: messageID) {
            // Legacy committed receipts predate the digest. Their exact
            // server identity is authoritative, while all new receipts must
            // also match the semantic text before suppressing a text bubble.
            if !receipt.pending && receipt.transcriptSHA256 == nil { return receipt }
            return receipt.matchesTranscript(text) ? receipt : nil
        }
        let matches = pendingRecords(scope: scope, conversationID: conversationID).filter {
            !$0.hasAcceptedIdentity && $0.openCodeMessageID == messageID && $0.matchesTranscript(text)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// The stable card stays pending after queue admission. Only observing
    /// the exact corresponding user row confirms it can move to history.
    func reconcileOpenCodeUser(scope: String, conversationID: String, messageID: String, text: String) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let note = recordForOpenCodeUser(scope: scope, conversationID: conversationID, messageID: messageID, text: text),
              note.pending else { return false }
        let accepted = try markAccepted(note, messageID: messageID)
        _ = try relocate(accepted, scope: scope, conversationID: conversationID, messageID: messageID)
        return true
    }

    func markSubmitting(_ record: VoiceNoteRecord) throws -> VoiceNoteRecord {
        lock.lock(); defer { lock.unlock() }
        guard record.pending else { throw VoiceNoteStorageError.conflict }
        let file = location(record).appendingPathComponent("metadata.json")
        var metadata = try JSONDecoder().decode(Metadata.self, from: read(file, maximum: 512 * 1024))
        guard metadata.id == record.id, metadata.accepted != true, metadata.deliveryUncertain != true else {
            throw VoiceNoteStorageError.conflict
        }
        metadata.deliveryUncertain = true
        try write(JSONEncoder().encode(metadata), to: file)
        return try observation(scope: record.scopeKey, conversation: record.conversationKey, entry: record.entryKey, pending: true)
    }

    func markAccepted(_ record: VoiceNoteRecord, messageID: String? = nil) throws -> VoiceNoteRecord {
        lock.lock(); defer { lock.unlock() }
        guard record.pending else { return record }
        let directory = location(record)
        let file = directory.appendingPathComponent("metadata.json")
        var metadata = try JSONDecoder().decode(Metadata.self, from: read(file, maximum: 512 * 1024))
        guard metadata.id == record.id else { throw VoiceNoteStorageError.conflict }
        metadata.accepted = true
        metadata.deliveryUncertain = false
        if let messageID {
            let key = try Self.key(messageID)
            guard metadata.acceptedMessageKey == nil || metadata.acceptedMessageKey == key else { throw VoiceNoteStorageError.conflict }
            metadata.acceptedMessageKey = key
        }
        try write(JSONEncoder().encode(metadata), to: file)
        return try observation(scope: record.scopeKey, conversation: record.conversationKey, entry: record.entryKey, pending: true)
    }

    func audioData(for record: VoiceNoteRecord) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        let observed: VoiceNoteRecord
        if let original = try? observation(scope: record.scopeKey, conversation: record.conversationKey,
                                          entry: record.entryKey, pending: record.pending) {
            observed = original
        } else if record.pending {
            // A row can outlive the pending-to-history atomic move by one
            // render frame. Never search by filename or transcript.
            let entry = try record.acceptedMessageKey ?? Self.key(record.openCodeMessageID)
            observed = try observation(scope: record.scopeKey, conversation: record.conversationKey, entry: entry, pending: false)
        } else { throw VoiceNoteStorageError.missing }
        guard observed.id == record.id, observed.sha256 == record.sha256 else { throw VoiceNoteStorageError.conflict }
        let data = try read(location(observed).appendingPathComponent("audio"), maximum: Self.maximum)
        guard data.count == record.byteCount, Self.digest(data) == record.sha256 else { throw VoiceNoteStorageError.invalid }
        return data
    }

    func removeConversation(scope: String, conversationID: String) throws {
        lock.lock(); defer { lock.unlock() }
        let s = try Self.key(scope), c = try Self.key(conversationID)
        let directory = root.appendingPathComponent(s, isDirectory: true).appendingPathComponent(c, isDirectory: true)
        if fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) }
    }

    func remove(_ record: VoiceNoteRecord) throws {
        lock.lock(); defer { lock.unlock() }
        let observed = try observation(scope: record.scopeKey, conversation: record.conversationKey,
                                       entry: record.entryKey, pending: record.pending)
        guard observed.id == record.id else { throw VoiceNoteStorageError.conflict }
        try fm.removeItem(at: location(record))
    }
}

enum VoiceNoteStore {
    private static let files = VoiceNoteFileStore(rootURL: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenedChatVoiceNotes", isDirectory: true))

    private static func changed() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: .openedVoiceNoteChanged, object: nil) }
    }

    static func save(data: Data, filename: String, duration: TimeInterval, scope: String, conversationID: String,
                     messageID: String) throws -> VoiceNoteRecord {
        let result = try files.save(data: data, filename: filename, duration: duration, scope: scope,
                                    conversationID: conversationID, messageID: messageID)
        changed()
        return result
    }

    static func saveDraft(_ recording: VoiceMessageDraft, scope: String, conversationID: String) throws -> VoiceNoteRecord {
        let text = recording.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw VoiceNoteStorageError.invalid }
        let result = try files.save(data: recording.data, filename: recording.filename, duration: recording.duration,
                                    scope: scope, conversationID: conversationID, messageID: UUID().uuidString,
                                    transcript: text, pending: true)
        changed()
        return result
    }

    static func record(scope: String, conversationID: String, messageID: String) -> VoiceNoteRecord? {
        files.record(scope: scope, conversationID: conversationID, messageID: messageID)
    }
    static func recordForOpenCodeUser(scope: String, conversationID: String, messageID: String, text: String) -> VoiceNoteRecord? {
        files.recordForOpenCodeUser(scope: scope, conversationID: conversationID, messageID: messageID, text: text)
    }
    static func reconcileOpenCodeUser(scope: String, conversationID: String, messageID: String, text: String) {
        do {
            if try files.reconcileOpenCodeUser(scope: scope, conversationID: conversationID, messageID: messageID, text: text) { changed() }
        } catch { return } // A still-pending exact receipt remains playable.
    }
    static func openCodePendingForSubmission(_ record: VoiceNoteRecord, scope: String, conversationID: String, transcript: String) throws -> VoiceNoteRecord {
        try files.openCodePendingForSubmission(record, scope: scope, conversationID: conversationID, transcript: transcript)
    }
    static func markOpenCodeSubmitting(_ record: VoiceNoteRecord, scope: String, conversationID: String, transcript: String) throws -> VoiceNoteRecord {
        let result = try files.markOpenCodeSubmitting(record, scope: scope, conversationID: conversationID, transcript: transcript)
        changed()
        return result
    }
    static func isBound(_ record: VoiceNoteRecord, messageID: String) -> Bool { files.isBound(record, messageID: messageID) }
    static func pendingRecords(scope: String, conversationID: String) -> [VoiceNoteRecord] {
        files.pendingRecords(scope: scope, conversationID: conversationID)
    }
    static func relocate(_ record: VoiceNoteRecord, scope: String, conversationID: String, messageID: String? = nil) throws -> VoiceNoteRecord {
        let result = try files.relocate(record, scope: scope, conversationID: conversationID, messageID: messageID)
        changed()
        return result
    }
    static func markSubmitting(_ record: VoiceNoteRecord) throws -> VoiceNoteRecord {
        let result = try files.markSubmitting(record)
        changed()
        return result
    }
    @discardableResult
    static func markAccepted(_ record: VoiceNoteRecord, messageID: String? = nil) -> VoiceNoteRecord {
        let result = (try? files.markAccepted(record, messageID: messageID)) ?? record
        changed()
        return result
    }
    static func audioData(for record: VoiceNoteRecord) throws -> Data { try files.audioData(for: record) }
    static func removeConversation(scope: String, conversationID: String) {
        try? files.removeConversation(scope: scope, conversationID: conversationID)
        changed()
    }
    static func remove(_ record: VoiceNoteRecord) {
        try? files.remove(record)
        changed()
    }
}
