import Foundation

@main
struct ManagedVoiceTurnPresentationTests {
    static func main() {
        typealias Row = ManagedVoiceTurnPresentation.UserRow
        func row(_ i: Int, _ id: String, _ match: Bool = false, plain: Bool = true) -> Row {
            .init(index: i, id: id, plainText: plain, matchesTranscript: match)
        }
        let none = ManagedVoiceTurnPresentation.plan(rows: [row(0,"a"),row(1,"a")], hasReceipt: false, hasTranscriptDigest: true)
        precondition(none.voiceIndex == nil && none.duplicateIndices == [1] && !none.syntheticVoice)
        let matched = ManagedVoiceTurnPresentation.plan(rows: [row(0,"typed"),row(1,"voice",true),row(2,"voice",true),row(3,"later")], hasReceipt: true, hasTranscriptDigest: true)
        precondition(matched.voiceIndex == 1 && matched.duplicateIndices == [2] && !matched.syntheticVoice)
        // Separate native message IDs remain independent even for same text.
        let repeated = ManagedVoiceTurnPresentation.plan(rows: [row(0,"voice",true),row(1,"typed",true)], hasReceipt: true, hasTranscriptDigest: true)
        precondition(repeated.voiceIndex == 0 && repeated.duplicateIndices.isEmpty)
        let sanitized = ManagedVoiceTurnPresentation.plan(rows: [row(0,"single")], hasReceipt: true, hasTranscriptDigest: true)
        precondition(sanitized.voiceIndex == nil && sanitized.syntheticVoice)
        let ambiguous = ManagedVoiceTurnPresentation.plan(rows: [row(0,"typed"),row(1,"another")], hasReceipt: true, hasTranscriptDigest: true)
        precondition(ambiguous.voiceIndex == nil && ambiguous.syntheticVoice)
        let missing = ManagedVoiceTurnPresentation.plan(rows: [], hasReceipt: true, hasTranscriptDigest: true)
        precondition(missing.voiceIndex == nil && missing.syntheticVoice)
        let old = ManagedVoiceTurnPresentation.plan(rows: [row(0,"original"),row(1,"typed")], hasReceipt: true, hasTranscriptDigest: false)
        precondition(old.voiceIndex == 0 && !old.syntheticVoice)
        let mixed = ManagedVoiceTurnPresentation.plan(rows: [row(0,"mixed",plain:false),row(1,"typed")], hasReceipt: true, hasTranscriptDigest: false)
        precondition(mixed.voiceIndex == nil && mixed.syntheticVoice)
        print("Managed voice receipt: exact bound turn, single playable card, duplicate ID suppression, distinct typed rows, absent/sanitized/legacy history")
    }
}
