import Foundation

/// A browser is a Steel session, not a turn, command, or tab. Pending calls
/// without a UUID may briefly have a provisional card, but never consume a
/// different session's identity when they resolve.
struct SteelBrowserGrouping {
    static func canonicalSession(_ session: String?) -> String? {
        session.flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
    }

    func group(for turn: String, session: String?, pendingOperation: String? = nil) -> String {
        if let session = Self.canonicalSession(session) { return "steel:" + session }
        return "steel-pending:" + turn + (pendingOperation.map { ":" + $0 } ?? "")
    }

    /// Once ended or expired, a session cannot return to live state from a
    /// delayed navigation response or a replayed tool result. A terminal
    /// update remains authoritative even if the previous record said live.
    static func mayReplace(previousStatus: String?, previousExpiry: Double?,
                           incomingStatus: String, now: Double = Date().timeIntervalSince1970 * 1000) -> Bool {
        if incomingStatus != "live" { return true }
        guard let previousStatus else { return true }
        return previousStatus == "live" && (previousExpiry ?? 0) > now
    }
}
