import SwiftUI
import UIKit

/// Tracks the chat scroll view without taking over its delegate. The state is
/// updated only while the user is actually dragging or the scroll view is
/// decelerating, so growing text never pretends the reader scrolled away.
final class ChatScrollState: ObservableObject {
    @Published private(set) var isFollowingBottom = true

    private weak var scrollView: UIScrollView?
    private weak var bottomAnchor: UIView?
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

    func attachBottomAnchor(_ view: UIView, in scrollView: UIScrollView) {
        bottomAnchor = view
        if self.scrollView !== scrollView {
            self.scrollView = scrollView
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

    /// Scrolls the tracked scroll view to its true end. The target is the
    /// actual bottom-anchor view, not `contentSize`: a 1×1 rect at the end of
    /// a SwiftUI list can sit past the real content because of safe-area
    /// padding, which used to leave a blank strip and made the chat jump up
    /// and back on open. `scrollRectToVisible` only moves the minimum needed
    /// to reveal the anchor and UIKit clamps the result.
    @discardableResult
    func scrollToBottom(animated: Bool) -> Bool {
        guard let scrollView,
              let anchor = bottomAnchor,
              anchor.isDescendant(of: scrollView)
        else { return false }
        scrollView.layoutIfNeeded()

        let rect = anchor.convert(anchor.bounds, to: scrollView)
        let target = CGRect(
            x: rect.minX,
            y: rect.minY,
            width: max(1, rect.width),
            height: max(1, rect.height)
        )
        scrollView.scrollRectToVisible(target, animated: animated)
        return true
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

struct ChatBottomAnchor: UIViewRepresentable {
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

            if attachedScrollView !== scrollView {
                attachedScrollView = scrollView
            }
            state.attachBottomAnchor(view, in: scrollView)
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
