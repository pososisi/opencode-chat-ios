import SwiftUI
import UIKit

/// Tracks the chat scroll view without taking over its delegate. The state is
/// updated only while the user is actually dragging or the scroll view is
/// decelerating, so growing text never pretends the reader scrolled away.
final class ChatScrollState: ObservableObject {
    @Published private(set) var isFollowingBottom = true

    private weak var scrollView: UIScrollView?
    private var updateScheduled = false

    var isUserInteracting: Bool {
        guard let scrollView else { return false }
        return scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
    }

    func track(_ scrollView: UIScrollView) {
        self.scrollView = scrollView
        if !isFollowingBottom {
            DispatchQueue.main.async { [weak self] in
                self?.isFollowingBottom = true
            }
        }
    }

    func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateScheduled = false
            self.updateFollowing()
        }
    }

    func follow() {
        if !isFollowingBottom {
            isFollowingBottom = true
        }
    }

    /// Stops UIKit's inertia so a programmatic scroll is not overridden by the
    /// deceleration that is still running. Both steps are needed: setting the
    /// offset alone is not always enough, and toggling `isScrollEnabled`
    /// cancels the coasting on every iOS version.
    func cancelInertia() {
        guard let scrollView else { return }
        stopDeceleration(scrollView)
    }

    private func stopDeceleration(_ scrollView: UIScrollView) {
        guard scrollView.isDecelerating else { return }
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        scrollView.isScrollEnabled = false
        scrollView.isScrollEnabled = true
    }

    var distanceToBottom: CGFloat {
        guard let scrollView else { return 0 }
        return scrollView.contentSize.height
            - (scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom)
    }

    var isTracking: Bool { scrollView != nil }

    /// Scrolls the tracked scroll view to its true end. `scrollRectToVisible`
    /// is used instead of a hand-computed content offset: UIKit clamps the
    /// target itself, so the list can never be sent past the content and
    /// leave an empty strip under the chat.
    @discardableResult
    func scrollToBottom(animated: Bool) -> Bool {
        guard let scrollView else { return false }
        scrollView.layoutIfNeeded()

        let end = CGRect(
            x: 0,
            y: max(0, scrollView.contentSize.height - 1),
            width: 1,
            height: 1
        )
        scrollView.scrollRectToVisible(end, animated: animated)
        return true
    }

    /// Pulls the viewport back if it ended up below the content, which used to
    /// show as a blank strip under the last message after jumping to the end.
    func clampToContent() {
        guard let scrollView, !isUserInteracting else { return }
        let minY = -scrollView.adjustedContentInset.top
        let maxY = max(
            minY,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        )
        let clamped = min(max(scrollView.contentOffset.y, minY), maxY)
        guard abs(clamped - scrollView.contentOffset.y) > 0.5 else { return }
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: clamped), animated: false)
    }

    private func updateFollowing() {
        guard let scrollView,
              scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
        else { return }

        let distance = scrollView.contentSize.height
            - (scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom)
        let nearBottom = distance <= 100
        if nearBottom != isFollowingBottom {
            isFollowingBottom = nearBottom
        }
    }
}

/// A zero-sized probe placed inside the scroll content. It finds the enclosing
/// `UIScrollView` and watches its offset, never replacing SwiftUI's delegate.
struct ChatScrollObserver: UIViewRepresentable {
    let state: ChatScrollState

    func makeCoordinator() -> Coordinator {
        Coordinator(state: state)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        context.coordinator.attach(to: view, attempt: 0)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.attach(to: uiView, attempt: 0)
    }

    final class Coordinator {
        private let state: ChatScrollState
        private var observations: [NSKeyValueObservation] = []
        private weak var attachedScrollView: UIScrollView?

        init(state: ChatScrollState) {
            self.state = state
        }

        func attach(to view: UIView, attempt: Int) {
            guard let scrollView = enclosingScrollView(of: view) else {
                guard attempt < 20 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.attach(to: view, attempt: attempt + 1)
                }
                return
            }

            guard attachedScrollView !== scrollView else { return }
            observations.forEach { $0.invalidate() }
            attachedScrollView = scrollView
            state.track(scrollView)

            observations = [
                scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                    self?.state.scheduleUpdate()
                },
                scrollView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                    self?.state.scheduleUpdate()
                }
            ]
        }

        private func enclosingScrollView(of view: UIView) -> UIScrollView? {
            var candidate: UIView? = view
            while let current = candidate {
                if let scrollView = current as? UIScrollView {
                    return scrollView
                }
                candidate = current.superview
            }
            return nil
        }
    }
}
