import Foundation

enum ChatScrollPolicy {
    static func shouldFollow(distance: CGFloat, wasFollowing: Bool) -> Bool {
        distance <= (wasFollowing ? 132 : 60)
    }

    static func nativeBottomAnchor(following: Bool, interacting: Bool, selectingText: Bool) -> Bool {
        following && !interacting && !selectingText
    }

    static func shouldRequestScroll(nativeAnchoring: Bool, explicit: Bool, following: Bool,
                                    interacting: Bool, selectingText: Bool) -> Bool {
        following && !interacting && !selectingText && (!nativeAnchoring || explicit)
    }
}
