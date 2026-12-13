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

    /// Scrolls the tracked scroll view to the very bottom. The down arrow uses
    /// this instead of `ScrollViewProxy.scrollTo`, because the proxy ignores or
    /// overrides a scroll issued while the scroll view is still coasting after
    /// a flick. Returns `false` when the scroll view is not attached yet, so
    /// the caller can fall back to the proxy.
    @discardableResult
    func scrollToBottomAnimated(duration: TimeInterval = 0.45) -> Bool {
        guard let scrollView else { return false }

        stopDeceleration(scrollView)

        let target = CGPoint(
            x: scrollView.contentOffset.x,
            y: bottomOffset(of: scrollView)
        )
        guard abs(scrollView.contentOffset.y - target.y) > 0.5 else { return true }

        // Animating the offset through a UIView block keeps the movement
        // smooth and lets the user grab the list mid-flight.
        UIView.animate(
            withDuration: duration,
            delay: 0,
            options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]
        ) {
            scrollView.setContentOffset(target, animated: false)
        }
        return true
    }

    private func stopDeceleration(_ scrollView: UIScrollView) {
        guard scrollView.isDecelerating else { return }
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        scrollView.isScrollEnabled = false
        scrollView.isScrollEnabled = true
    }

    private func bottomOffset(of scrollView: UIScrollView) -> CGFloat {
        let maximum = scrollView.contentSize.height
            + scrollView.adjustedContentInset.bottom
            - scrollView.bounds.height
        return max(-scrollView.adjustedContentInset.top, maximum)
    }

    var distanceToBottom: CGFloat {
        guard let scrollView else { return 0 }
        return scrollView.contentSize.height
            - (scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom)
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
