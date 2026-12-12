import SwiftUI
import UIKit

/// Live state of the chat scroll view, readable from anywhere on the main
/// thread. Typing checks it to stay still while the reader scrolls.
enum ChatScrollActivity {
    private static weak var scrollView: UIScrollView?

    static func track(_ view: UIScrollView) {
        scrollView = view
    }

    static var isScrolling: Bool {
        guard let scrollView else { return false }
        return scrollView.isTracking
            || scrollView.isDragging
            || scrollView.isDecelerating
    }
}

/// Tracks the chat scroll view without taking over its delegate. The state is
/// updated only while the user is actually dragging or the scroll view is
/// decelerating, so growing text never pretends the reader scrolled away.
final class ChatScrollState: ObservableObject {
    @Published private(set) var isFollowingBottom = true

    private static let bottomThreshold: CGFloat = 28

    private weak var scrollView: UIScrollView?
    private var settlePending = false

    var isUserInteracting: Bool {
        ChatScrollActivity.isScrolling
    }

    func track(_ scrollView: UIScrollView) {
        guard self.scrollView !== scrollView else { return }
        self.scrollView = scrollView
        if !isFollowingBottom {
            DispatchQueue.main.async { [weak self] in
                self?.isFollowingBottom = true
            }
        }
    }

    func scheduleUpdate() {
        if ChatScrollActivity.isScrolling {
            updateFollowing()
        }
        scheduleSettle()
    }

    func follow() {
        if !isFollowingBottom {
            isFollowingBottom = true
        }
    }

    /// Offset stops changing before the deceleration flag drops. Re-check once
    /// the scroll view is idle so the arrow and follow mode match the position
    /// the reader actually left the chat in.
    private func scheduleSettle() {
        guard !settlePending else { return }
        settlePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            guard let self else { return }
            self.settlePending = false
            if ChatScrollActivity.isScrolling {
                self.scheduleSettle()
            } else {
                self.updateFollowing()
            }
        }
    }

    private func updateFollowing() {
        guard let scrollView else { return }

        let distance = scrollView.contentSize.height
            - (scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom)
        let nearBottom = distance <= Self.bottomThreshold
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

            // Keep the shared tracker on the scroll view of the chat that is
            // actually on screen, even when this instance is already attached.
            ChatScrollActivity.track(scrollView)

            guard attachedScrollView !== scrollView else { return }
            observations.forEach { $0.invalidate() }
            attachedScrollView = scrollView
            state.track(scrollView)

            observations = [
                scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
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
