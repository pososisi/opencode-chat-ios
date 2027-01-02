import Foundation

/// Maps one exact, persisted managed turn receipt to the corresponding user
/// row. Never bind by matching text outside the known turn. Native histories
/// can omit the user row, return duplicate item IDs, or contain later typed
/// rows in the same turn. In these cases preserve distinct typed rows and
/// render the local recording once, even after reopening the conversation.
enum ManagedVoiceTurnPresentation {
    struct UserRow: Equatable {
        let index: Int
        let id: String
        let plainText: Bool
        let matchesTranscript: Bool
    }
    struct Plan: Equatable {
        var voiceIndex: Int?
        var duplicateIndices: Set<Int>
        var syntheticVoice: Bool
    }

    static func plan(rows: [UserRow], hasReceipt: Bool, hasTranscriptDigest: Bool) -> Plan {
        var seen = Set<String>()
        var duplicateIndices = Set<Int>()
        let unique = rows.filter { row in
            guard !row.id.isEmpty else { return true }
            if seen.insert(row.id).inserted { return true }
            duplicateIndices.insert(row.index)
            return false
        }
        guard hasReceipt else { return .init(voiceIndex: nil, duplicateIndices: duplicateIndices, syntheticVoice: false) }
        let plain = unique.filter(\.plainText)
        // A raw transcript digest selects the exact original semantic row.
        // For old receipts without a digest select the first plain user row
        // of the exact bound turn. A new digest mismatch may be a transport
        // rewrite or separate typed text; do not hide an unproven user row.
        let voiceIndex: Int?
        if hasTranscriptDigest {
            voiceIndex = plain.first(where: \.matchesTranscript)?.index
        } else {
            voiceIndex = unique.first?.plainText == true ? unique.first?.index : nil
        }
        return .init(voiceIndex: voiceIndex, duplicateIndices: duplicateIndices, syntheticVoice: voiceIndex == nil)
    }
}
