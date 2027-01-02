import Foundation
struct VoiceMessageDraft { let data: Data; let filename: String; let duration: TimeInterval; let transcript: String }
@main struct Tests {
    static func mustFail(_ operation: () throws -> Void) {
        do { try operation(); fatalError("Expected operation to reject") } catch {}
    }
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-file-store-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let store = VoiceNoteFileStore(rootURL: root)
        let scope = "server-A/auth-generation-A", otherScope = "server-B/auth-generation-B"
        let placeholder = "local:first-pending", conversation = "chat:server-confirmed"
        let a = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let b = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        let transcript = "Одинаковая фраза"
        let first = try store.save(data:a, filename:"voice-first.m4a", duration:0.25, scope:scope, conversationID:placeholder, messageID:"local-1", transcript:transcript, pending:true)
        let second = try store.save(data:b, filename:"voice-second.m4a", duration:0.35, scope:scope, conversationID:placeholder, messageID:"local-2", transcript:transcript, pending:true)
        precondition(first.id != second.id)
        precondition(first.sha256 != second.sha256)
        precondition(first.openCodeMessageID != second.openCodeMessageID)
        precondition(first.openCodeMessageID.range(of: #"^msg_[a-f0-9]{12}[0-9A-Za-z]{14}$"#, options: .regularExpression) != nil)
        let payload = try VoiceNoteWire.managedTextInput(for: first)
        precondition(payload.count == 1 && payload[0]["type"] as? String == "text" && payload[0]["text"] as? String == transcript)
        precondition(payload[0].count == 3)
        let submitted = try store.markSubmitting(first)
        precondition(submitted.deliveryUncertain)
        mustFail { _ = try store.markSubmitting(first) }
        let accepted = try store.markAccepted(submitted, messageID: "server-1")
        precondition(accepted.accepted && !accepted.deliveryUncertain && accepted.hasAcceptedIdentity)
        let reloadedPending = VoiceNoteFileStore(rootURL: root).record(scope: scope, conversationID: placeholder, messageID: "server-1")
        precondition(reloadedPending?.id == first.id)
        precondition(store.pendingRecords(scope:scope, conversationID:placeholder).count == 2)
        precondition(store.record(scope:scope,conversationID:placeholder,messageID:"local-1") == nil)
        mustFail { _ = try store.relocate(first,scope:otherScope,conversationID:conversation,messageID:"server-1") }
        let migrated = try store.relocate(first,scope:scope,conversationID:conversation)
        precondition(migrated.id == first.id && migrated.isPending)
        precondition(store.pendingRecords(scope:scope,conversationID:placeholder).map(\.id) == [second.id])
        let committed = try store.relocate(migrated,scope:scope,conversationID:conversation,messageID:"server-1")
        precondition(committed.id == first.id && committed.transcript == nil && !committed.isPending)
        let same = try store.relocate(migrated,scope:scope,conversationID:conversation,messageID:"server-1")
        precondition(same == committed)
        mustFail { _ = try store.relocate(second,scope:scope,conversationID:conversation,messageID:"server-1") }
        let committed2 = try store.relocate(second,scope:scope,conversationID:conversation,messageID:"server-2")
        precondition(committed2.id != committed.id)
        let reopened = VoiceNoteFileStore(rootURL:root)
        let c1 = reopened.record(scope:scope,conversationID:conversation,messageID:"server-1")!
        let c2 = reopened.record(scope:scope,conversationID:conversation,messageID:"server-2")!
        let bytes1 = try reopened.audioData(for:c1), bytes2 = try reopened.audioData(for:c2)
        precondition(bytes1 == a && bytes2 == b)
        precondition(reopened.record(scope:otherScope,conversationID:conversation,messageID:"server-1") == nil)
        precondition(reopened.record(scope:scope,conversationID:"other-chat",messageID:"server-1") == nil)
        precondition(reopened.record(scope:scope,conversationID:conversation,messageID:"unrelated-message") == nil)
        precondition(reopened.pendingRecords(scope:scope,conversationID:placeholder).isEmpty)
        // Real OpenCode retry is idempotent by caller ID. A queued receipt
        // stays playable and pending across relaunch until its user row exists.
        let queued = try reopened.save(data:a,filename:"voice-queued.m4a",duration:0.25,scope:scope,
            conversationID:conversation,messageID:"local-queued",transcript:"Other phrase",pending:true)
        precondition(queued.belongsTo(scope:scope, conversationID:conversation))
        precondition(!queued.belongsTo(scope:otherScope, conversationID:conversation))
        precondition(queued.matchesTranscript("  Other phrase  ") && !queued.matchesTranscript("different phrase"))
        mustFail { _ = try reopened.markOpenCodeSubmitting(queued,scope:otherScope,conversationID:conversation,transcript:"Other phrase") }
        mustFail { _ = try reopened.markOpenCodeSubmitting(queued,scope:scope,conversationID:conversation,transcript:"wrong") }
        let started = try reopened.markOpenCodeSubmitting(queued,scope:scope,conversationID:conversation,transcript:"Other phrase")
        let retry = try reopened.markOpenCodeSubmitting(queued,scope:scope,conversationID:conversation,transcript:"Other phrase")
        precondition(started.deliveryUncertain && retry.openCodeMessageID == started.openCodeMessageID)
        let admitted = try reopened.markAccepted(started,messageID:started.openCodeMessageID)
        mustFail { _ = try reopened.markOpenCodeSubmitting(queued,scope:scope,conversationID:conversation,transcript:"Other phrase") }
        mustFail { _ = try reopened.markAccepted(admitted,messageID:"unrelated") }
        let afterRelaunch = VoiceNoteFileStore(rootURL:root)
        precondition(afterRelaunch.pendingRecords(scope:scope, conversationID:conversation).contains { $0.id == queued.id && $0.accepted })
        precondition(afterRelaunch.recordForOpenCodeUser(scope:scope,conversationID:conversation,messageID:"same-phrase-other-id",text:"Other phrase") == nil)
        precondition(afterRelaunch.recordForOpenCodeUser(scope:scope,conversationID:conversation,messageID:queued.openCodeMessageID,text:"other") == nil)
        let queuedAudio = try afterRelaunch.audioData(for:admitted)
        precondition(queuedAudio == a)
        let resolved = try afterRelaunch.reconcileOpenCodeUser(scope:scope,conversationID:conversation,messageID:queued.openCodeMessageID,text:"Other phrase")
        precondition(resolved)
        let bound = afterRelaunch.recordForOpenCodeUser(scope:scope,conversationID:conversation,messageID:queued.openCodeMessageID,text:"Other phrase")!
        precondition(!bound.isPending && bound.transcript == nil && bound.matchesTranscript("Other phrase"))
        let movedAudio = try afterRelaunch.audioData(for:queued)
        precondition(movedAudio == a && afterRelaunch.pendingRecords(scope:scope,conversationID:conversation).isEmpty)
        let duplicate = try afterRelaunch.reconcileOpenCodeUser(scope:scope,conversationID:conversation,messageID:queued.openCodeMessageID,text:"Other phrase")
        precondition(!duplicate)
        let legacy = try reopened.save(data:b,filename:"voice-legacy.m4a",duration:0.35,scope:scope,
            conversationID:conversation,messageID:"local-legacy",transcript:"Legacy phrase",pending:true)
        let legacyAccepted = try reopened.markAccepted(legacy,messageID:"legacy-authoritative")
        precondition(reopened.recordForOpenCodeUser(scope:scope,conversationID:conversation,messageID:legacy.openCodeMessageID,text:"Legacy phrase")==nil)
        mustFail { _ = try reopened.relocate(legacyAccepted,scope:scope,conversationID:conversation,messageID:"wrong-id") }
        let legacyResolved = try reopened.reconcileOpenCodeUser(scope:scope,conversationID:conversation,messageID:"legacy-authoritative",text:"Legacy phrase")
        precondition(legacyResolved)
        let pathNames = fm.enumerator(atPath:root.path)!.allObjects.compactMap { $0 as? String }
        precondition(pathNames.allSatisfy { !$0.contains("server-A") && !$0.contains("server-1") && !$0.contains("chat:server-confirmed") })
        mustFail { _ = try store.save(data:a,filename:"../voice-first.m4a",duration:1,scope:scope,conversationID:conversation,messageID:"traversal") }
        mustFail { _ = try store.save(data:Data(),filename:"voice-empty.m4a",duration:1,scope:scope,conversationID:conversation,messageID:"empty") }
        mustFail { _ = try store.save(data:b,filename:"voice-second.m4a",duration:1,scope:scope,conversationID:conversation,messageID:"server-1") }
        let audioFiles = pathNames.filter { $0.hasSuffix("/audio") }.map { root.appendingPathComponent($0) }
        let firstFile = try audioFiles.first(where:{ file in
            let meta = try JSONSerialization.jsonObject(with: Data(contentsOf:file.deletingLastPathComponent().appendingPathComponent("metadata.json"))) as? [String:Any]
            return (meta?["id"] as? String)?.lowercased() == c1.id.uuidString.lowercased()
        })!
        try Data(repeating:0,count:a.count).write(to:firstFile)
        mustFail { _ = try reopened.audioData(for:c1) }
        let later = try reopened.audioData(for:c2)
        precondition(later == b)
        print("VoiceNoteFileStore behavioral fixture: real AAC, identical transcript separate IDs/bytes, first pending migration, idempotent exact receipt, foreign scope/chat exclusion, relaunch, traversal/empty rejection, tamper denial, queued receipt relaunch, exact digest/identity, same-ID retry and stale playback passed.")
    }
}
