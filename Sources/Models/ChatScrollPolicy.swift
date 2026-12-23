import Foundation

enum ChatScrollPolicy {
    static func shouldFollow(distance: CGFloat, wasFollowing: Bool) -> Bool {
        distance <= (wasFollowing ? 132 : 60)
    }

    static func shouldRequestScroll(following: Bool, interacting: Bool, selectingText: Bool) -> Bool {
        following && !interacting && !selectingText
    }

    /// The first short exchange must remain at the top; only an overflowing
    /// transcript may be scrolled to its bottom. Insets account for the header
    /// and composer (including keyboard changes). UIKit coordinates are
    /// content coordinates, not a bottom-anchor view converted during layout.
    static func followedOffset(contentHeight: CGFloat, viewportHeight: CGFloat,
                               topInset: CGFloat, bottomInset: CGFloat) -> CGFloat {
        let top = -topInset
        return max(top, contentHeight - viewportHeight + bottomInset)
    }

    static func remainingDistance(contentHeight: CGFloat, viewportHeight: CGFloat,
                                  topInset: CGFloat, bottomInset: CGFloat,
                                  currentOffset: CGFloat) -> CGFloat {
        followedOffset(contentHeight: contentHeight, viewportHeight: viewportHeight,
                       topInset: topInset, bottomInset: bottomInset) - currentOffset
    }
}
