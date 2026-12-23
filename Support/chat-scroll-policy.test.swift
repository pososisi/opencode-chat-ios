import Foundation

@main struct ChatScrollPolicyTests {
    static func main() {
        precondition(ChatScrollPolicy.shouldFollow(distance: 130, wasFollowing: true))
        precondition(!ChatScrollPolicy.shouldFollow(distance: 133, wasFollowing: true))
        precondition(!ChatScrollPolicy.shouldFollow(distance: 80, wasFollowing: false))
        precondition(ChatScrollPolicy.shouldFollow(distance: 59, wasFollowing: false))
        precondition(ChatScrollPolicy.nativeBottomAnchor(following: true, interacting: false, selectingText: false))
        precondition(!ChatScrollPolicy.nativeBottomAnchor(following: false, interacting: false, selectingText: false))
        precondition(!ChatScrollPolicy.nativeBottomAnchor(following: true, interacting: true, selectingText: false))
        precondition(!ChatScrollPolicy.nativeBottomAnchor(following: true, interacting: false, selectingText: true))
        precondition(!ChatScrollPolicy.shouldRequestScroll(nativeAnchoring: true, explicit: false,
                                                          following: true, interacting: false, selectingText: false))
        precondition(ChatScrollPolicy.shouldRequestScroll(nativeAnchoring: true, explicit: true,
                                                         following: true, interacting: false, selectingText: false))
        precondition(ChatScrollPolicy.shouldRequestScroll(nativeAnchoring: false, explicit: false,
                                                         following: true, interacting: false, selectingText: false))
        precondition(!ChatScrollPolicy.shouldRequestScroll(nativeAnchoring: false, explicit: true,
                                                          following: true, interacting: true, selectingText: false))
        precondition(!ChatScrollPolicy.shouldRequestScroll(nativeAnchoring: true, explicit: true,
                                                          following: true, interacting: false, selectingText: true))
        print("Chat anchoring policy checks passed.")
    }
}
