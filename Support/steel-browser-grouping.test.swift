import Foundation

@main struct Test {
    static func main() {
        let first = "12345678-1234-1234-1234-123456789abc"
        let second = "12345678-1234-1234-1234-123456789abd"
        let third = "12345678-1234-1234-1234-123456789abe"
        var grouping = SteelBrowserGrouping()
        let pending = grouping.group(for: "request1", session: nil)
        for _ in 0..<40 { precondition(grouping.group(for: "request1", session: first) == pending) }
        // Same browser, later message, another tab.
        precondition(grouping.group(for: "request2", session: first) == pending)
        // Retry start during one request does not insert a new card.
        precondition(grouping.group(for: "request2", session: second) == pending)
        precondition(grouping.group(for: "request3", session: second) == pending)
        // A genuinely new request/browser gets its own historical card.
        let new = grouping.group(for: "request4", session: third)
        precondition(new != pending)
        precondition(grouping.group(for: "request5", session: third) == new)
        let invalid = grouping.group(for: "request6", session: "invalid")
        precondition(grouping.group(for: "request7", session: "invalid") != invalid)
        print("Browser grouping: 40 tool calls, tabs, resumed session, retry and new browser")
    }
}
