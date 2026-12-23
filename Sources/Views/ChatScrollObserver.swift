import SwiftUI
import UIKit

/// Tracks the chat scroll view without taking over its delegate. The state is
/// updated only while the user is actually dragging or the scroll view is
/// decelerating, so growing text never pretends the reader scrolled away.
final class ChatScrollState: ObservableObject {
    @Published private(set) var isFollowingBottom = true
    @Published var isTextSelectionActive = false
    @Published private(set) var isInteracting = false

    static var usesNativeAnchoring: Bool {
        if #available(iOS 18.0, *) { return true }
        return false
    }

    private weak var scrollView: UIScrollView?
    private weak var bottomAnchor: UIView?
    private var updateScheduled = false
    private var pendingBottom: DispatchWorkItem?
    private var pendingAnimated = false
    private var pendingExplicit = false
    private var needsFollowJump = false
    private var fallbackScroll: ((Bool) -> Void)?

    var isUserInteracting: Bool {
        guard let scrollView else { return false }
        return scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
    }

    func track(_ scrollView: UIScrollView) {
        self.scrollView = scrollView
        // Keep the reader's intent when SwiftUI rebuilds the backing scroll
        // view; a refresh isn't a new conversation.
        scrollView.showsVerticalScrollIndicator = false
    }

    func attachBottomAnchor(_ view: UIView, in scrollView: UIScrollView) {
        bottomAnchor = view
        if self.scrollView !== scrollView {
            self.scrollView = scrollView
        }
    }

    func scheduleUpdate() {
        guard !updateScheduled, isUserInteracting || isInteracting else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateScheduled = false
            self.updateFollowing()
        }
    }


    /// One trailing layout pass at most, even when many messages, tool
    /// cards and the composer update on the same stream tick.
    func requestBottom(animated: Bool = false, explicit: Bool = false,
                       fallback: ((Bool) -> Void)? = nil) {
        let shouldJump = explicit || needsFollowJump
        guard ChatScrollPolicy.shouldRequestScroll(nativeAnchoring: Self.usesNativeAnchoring, explicit: shouldJump,
                                                   following: isFollowingBottom, interacting: isUserInteracting,
                                                   selectingText: isTextSelectionActive) else { return }
        needsFollowJump = false
        if let fallback { fallbackScroll = fallback }
        pendingAnimated = pendingAnimated || (explicit && animated)
        pendingExplicit = pendingExplicit || shouldJump
        if pendingBottom != nil { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingBottom = nil
            let animate = self.pendingAnimated
            let forced = self.pendingExplicit
            self.pendingAnimated = false
            self.pendingExplicit = false
            let fallback = self.fallbackScroll
            self.fallbackScroll = nil
            guard self.isFollowingBottom, !self.isUserInteracting,
                  !self.isTextSelectionActive else { return }
            if !self.scrollToBottom(animated: animate),
               forced || !Self.usesNativeAnchoring {
                fallback?(animate)
            }
        }
        pendingBottom = work
        DispatchQueue.main.async(execute: work)
    }

    /// Keyboard/composer resizing may change only the viewport, not message
    /// text. The stored follow callback uses the same guard and coalescer.
    func layoutChanged() {
        guard !Self.usesNativeAnchoring, bottomAnchor != nil else { return }
        requestBottom()
    }

    private func cancelPendingBottom() {
        pendingBottom?.cancel()
        pendingBottom = nil
        pendingAnimated = false
        pendingExplicit = false
        fallbackScroll = nil
    }

    func reset() {
        cancelPendingBottom()
        needsFollowJump = false
        isTextSelectionActive = false
        isInteracting = false
        isFollowingBottom = true
    }

    func follow() {
        if !isFollowingBottom {
            needsFollowJump = true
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
        let rect = anchor.convert(anchor.bounds, to: scrollView)
        guard rect.height > 0 else { return false }
        let viewportBottom = scrollView.contentOffset.y
            + scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        let viewportTop = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        if rect.maxY <= viewportBottom + 1, rect.minY >= viewportTop - 1 { return true }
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
        guard let scrollView else { return }
        let interacting = scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
        if isInteracting != interacting { isInteracting = interacting }
        guard interacting else { return }

        let distance = scrollView.contentSize.height
            - (scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom)
        // A little hysteresis prevents the jump button from flickering while
        // a reader springs at the lower edge or keyboard insets change.
        let nearBottom = ChatScrollPolicy.shouldFollow(distance: distance, wasFollowing: isFollowingBottom)
        if nearBottom != isFollowingBottom {
            isFollowingBottom = nearBottom
            if !nearBottom {
                cancelPendingBottom()
                needsFollowJump = false
            }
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

    final class Coordinator: NSObject {
        private let state: ChatScrollState
        private var retryScheduled = false
        private var observations: [NSKeyValueObservation] = []
        private weak var attachedScrollView: UIScrollView?
        private var settling = false

        init(state: ChatScrollState) {
            self.state = state
        }

        func attach(to view: UIView, attempt: Int) {
            guard let scrollView = enclosingScrollView(of: view) else {
                guard attempt < 20, !retryScheduled else { return }
                retryScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak view] in
                    guard let self else { return }
                    self.retryScheduled = false
                    guard let view else { return }
                    self.attach(to: view, attempt: attempt + 1)
                }
                return
            }

            guard attachedScrollView !== scrollView else { return }
            observations.forEach { $0.invalidate() }
            attachedScrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panChanged))
            attachedScrollView = scrollView
            scrollView.panGestureRecognizer.addTarget(self, action: #selector(panChanged))
            state.track(scrollView)

            observations = [
                scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                    self?.state.scheduleUpdate()
                }
            ]
            if !ChatScrollState.usesNativeAnchoring {
                observations.append(contentsOf: [
                scrollView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                    DispatchQueue.main.async { self?.state.layoutChanged() }
                },
                scrollView.observe(\.bounds, options: [.old, .new]) { [weak self] _, change in
                    // Bounds origin changes on every scroll; only viewport
                    // dimensions affect the target after a keyboard resize.
                    guard let old = change.oldValue, let new = change.newValue,
                          old.size != new.size else { return }
                    DispatchQueue.main.async { self?.state.layoutChanged() }
                }
                ])
            }
        }

        @objc private func panChanged() {
            state.scheduleUpdate()
            if let scrollView = attachedScrollView,
               [UIGestureRecognizer.State.ended, .cancelled, .failed].contains(scrollView.panGestureRecognizer.state) {
                checkSettled()
            }
        }

        private func checkSettled() {
            guard !settling else { return }
            settling = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self else { return }
                self.settling = false
                self.state.scheduleUpdate()
                if self.state.isUserInteracting { self.checkSettled() }
            }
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
        private var retryScheduled = false

        init(state: ChatScrollState) {
            self.state = state
        }

        func attach(to view: UIView, attempt: Int) {
            guard let scrollView = enclosingScrollView(of: view) else {
                guard attempt < 20, !retryScheduled else { return }
                retryScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak view] in
                    guard let self else { return }
                    self.retryScheduled = false
                    guard let view else { return }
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

private struct ChatBottomAnchoring: ViewModifier {
    @ObservedObject var state: ChatScrollState

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.top, for: .alignment)
                .defaultScrollAnchor(
                    ChatScrollPolicy.nativeBottomAnchor(following: state.isFollowingBottom,
                                                        interacting: state.isInteracting,
                                                        selectingText: state.isTextSelectionActive) ? .bottom : nil,
                    for: .sizeChanges
                )
        } else {
            content
        }
    }
}

extension View {
    func chatBottomAnchoring(_ state: ChatScrollState) -> some View {
        modifier(ChatBottomAnchoring(state: state))
    }
}
