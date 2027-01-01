import Foundation

@main struct Test {
    static func main() {
        let first = "12345678-1234-1234-1234-123456789abc"
        let second = "12345678-1234-1234-1234-123456789abd"
        let third = "12345678-1234-1234-1234-123456789abe"
        let grouping = SteelBrowserGrouping()
        let pending = grouping.group(for: "request1", session: nil)
        let old = grouping.group(for: "request1", session: first)
        precondition(old != pending)
        for _ in 0..<40 { precondition(grouping.group(for: "request1", session: first) == old) }
        precondition(grouping.group(for: "request2", session: first.uppercased()) == old)
        // A stopped browser followed by a new session in the same turn.
        let replacement = grouping.group(for: "request2", session: second)
        precondition(replacement != old)
        precondition(grouping.group(for: "request3", session: second) == replacement)
        precondition(grouping.group(for: "request2", session: first) == old)
        let new = grouping.group(for: "request4", session: third)
        precondition(new != old && new != replacement)
        precondition(grouping.group(for: "request5", session: third) == new)
        precondition(grouping.group(for: "request6", session: "invalid") != grouping.group(for: "request7", session: "invalid"))
        precondition(grouping.group(for: "request2", session: nil, pendingOperation: "start-2") != replacement)
        let now = 1000.0
        precondition(SteelBrowserGrouping.mayReplace(previousStatus: nil, previousExpiry: nil, incomingStatus: "live", now: now))
        precondition(SteelBrowserGrouping.mayReplace(previousStatus: "live", previousExpiry: 2000, incomingStatus: "live", now: now))
        precondition(!SteelBrowserGrouping.mayReplace(previousStatus: "live", previousExpiry: 900, incomingStatus: "live", now: now))
        precondition(!SteelBrowserGrouping.mayReplace(previousStatus: "ended", previousExpiry: 3000, incomingStatus: "live", now: now))
        precondition(!SteelBrowserGrouping.mayReplace(previousStatus: "expired", previousExpiry: 3000, incomingStatus: "live", now: now))
        precondition(SteelBrowserGrouping.mayReplace(previousStatus: "live", previousExpiry: 3000, incomingStatus: "ended", now: now))
        print("Browser grouping: 40 calls, tabs and follow-up turns share UUID only; stopped/expired sessions are never resurrected")
    }
}
