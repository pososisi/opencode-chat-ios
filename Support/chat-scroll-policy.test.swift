import Foundation

@main struct ChatScrollPolicyTests {
    static func main() {
        precondition(ChatScrollPolicy.shouldFollow(distance: 130, wasFollowing: true))
        precondition(!ChatScrollPolicy.shouldFollow(distance: 133, wasFollowing: true))
        precondition(!ChatScrollPolicy.shouldFollow(distance: 80, wasFollowing: false))
        precondition(ChatScrollPolicy.shouldFollow(distance: 59, wasFollowing: false))
        precondition(ChatScrollPolicy.shouldRequestScroll(following: true, interacting: false, selectingText: false))
        precondition(!ChatScrollPolicy.shouldRequestScroll(following: true, interacting: true, selectingText: false))
        precondition(!ChatScrollPolicy.shouldRequestScroll(following: true, interacting: false, selectingText: true))
        precondition(!ChatScrollPolicy.shouldRequestScroll(following: false, interacting: false, selectingText: false))

        // First send replaces the empty state; assistant streaming, closing
        // keyboard and composer changes must never shift a short transcript
        // under the header.
        for contentHeight in [CGFloat(50), CGFloat(120), CGFloat(240)] {
            precondition(ChatScrollPolicy.followedOffset(contentHeight: contentHeight, viewportHeight: 720,
                                                          topInset: 90, bottomInset: 82) == -90)
            precondition(ChatScrollPolicy.followedOffset(contentHeight: contentHeight, viewportHeight: 500,
                                                          topInset: 90, bottomInset: 82) == -90)
        }
        precondition(ChatScrollPolicy.followedOffset(contentHeight: 1400, viewportHeight: 720,
                                                       topInset: 90, bottomInset: 82) == 762)
        precondition(ChatScrollPolicy.followedOffset(contentHeight: 1400, viewportHeight: 500,
                                                       topInset: 90, bottomInset: 82) == 982)
        precondition(ChatScrollPolicy.remainingDistance(contentHeight: 120, viewportHeight: 720,
                                                          topInset: 90, bottomInset: 82, currentOffset: -90) == 0)
        print("Chat anchoring policy checks passed.")
    }
}
