import SwiftUI
import UIKit

/// Tracks the chat scroll view without taking over its delegate. The state is
/// updated only while the user is actually dragging or the scroll view is
/// decelerating, so growing text never pretends the reader scrolled away.
final class ChatScrollState: ObservableObject {
    @Published private(set) var isFollowingBottom = true
    @Published var isTextSelectionActive = false
    @Published private(set) var isInteracting = false


    private weak var scrollView: UIScrollView?
    private weak var bottomAnchor: UIView?
    private var updateScheduled = false
    private var pendingBottom: DispatchWorkItem?
    private var pendingAnimated = false
    private var pendingExplicit = false
    private var needsFollowJump = false
    private var manuallyPaused = false
    private var panOffset: CGFloat?
    private var returningToBottom = false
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
        if #unavailable(iOS 16.4) {
            // Native pull-to-refresh remains reachable for empty/short chat
            // transcripts on systems without the SwiftUI bounce modifier.
            scrollView.alwaysBounceVertical = true
        }
        // iOS 16 predates scrollClipDisabled. The UIKit-backed transcript
        // can still paint below its floating safe-area controls.
        if #unavailable(iOS 17.0) {
            scrollView.clipsToBounds = false
        }
    }

    func attachBottomAnchor(_ view: UIView, in scrollView: UIScrollView) {
        guard bottomAnchor !== view || self.scrollView !== scrollView else { return }
        bottomAnchor = view
        self.scrollView = scrollView
        layoutChanged()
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
        guard ChatScrollPolicy.shouldRequestScroll(following: isFollowingBottom,
                                                   interacting: isUserInteracting,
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
            // Do not use an unconstrained SwiftUI bottom scroll for short
            // content. UIKit will apply the clamped offset after attachment.
            if !self.scrollToBottom(animated: animate), forced {
                fallback?(animate)
            }
        }
        pendingBottom = work
        DispatchQueue.main.async(execute: work)
    }

    /// Keyboard/composer resizing may change only the viewport, not message
    /// text. The stored follow callback uses the same guard and coalescer.
    func layoutChanged() {
        guard scrollView != nil else { return }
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
        manuallyPaused = false
        panOffset = nil
        returningToBottom = false
    }

    func follow() {
        manuallyPaused = false
        returningToBottom = false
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
        return distance(toBottomOf: scrollView)
    }

    var isTracking: Bool { scrollView != nil }

    /// Only clamp using finalized scroll geometry; anchoring a short
    /// transcript to an arbitrary bottom view can make the first user bubble
    /// disappear under the header when loading or the keyboard closes.
    @discardableResult
    func scrollToBottom(animated: Bool) -> Bool {
        guard let scrollView, scrollView.bounds.height > 0,
              scrollView.contentSize.height > 0 else { return false }
        let inset = scrollView.adjustedContentInset
        let target = ChatScrollPolicy.followedOffset(contentHeight: scrollView.contentSize.height,
                                                      viewportHeight: scrollView.bounds.height,
                                                      topInset: inset.top, bottomInset: inset.bottom)
        guard abs(target - scrollView.contentOffset.y) > 1 else { return true }
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target), animated: animated)
        return true
    }

    private func distance(toBottomOf scrollView: UIScrollView) -> CGFloat {
        let inset = scrollView.adjustedContentInset
        return ChatScrollPolicy.remainingDistance(contentHeight: scrollView.contentSize.height,
                                                   viewportHeight: scrollView.bounds.height,
                                                   topInset: inset.top, bottomInset: inset.bottom,
                                                   currentOffset: scrollView.contentOffset.y)
    }

    func userPan(_ recognizer: UIPanGestureRecognizer) {
        guard let scrollView else { return }
        switch recognizer.state {
        case .began:
            cancelPendingBottom()
            panOffset = scrollView.contentOffset.y
            returningToBottom = false
            if !isInteracting { isInteracting = true }
        case .changed:
            let offset = scrollView.contentOffset.y
            let delta = offset - (panOffset ?? offset)
            panOffset = offset
            // Earlier messages win even if the drag started just a few
            // points from the bottom. Only a deliberate return near the
            // actual end re-enables following.
            let inset = scrollView.adjustedContentInset
            let overflowing = scrollView.contentSize.height + inset.top + inset.bottom > scrollView.bounds.height + 1
            if overflowing && delta < -1 {
                manuallyPaused = true
                returningToBottom = false
                if isFollowingBottom { isFollowingBottom = false }
                needsFollowJump = false
                if pendingBottom != nil { cancelPendingBottom() }
            } else if delta > 0.5 {
                returningToBottom = true
                if distanceToBottom <= 12 {
                    manuallyPaused = false
                    if !isFollowingBottom { isFollowingBottom = true }
                }
            }
        case .ended, .cancelled, .failed:
            panOffset = nil
        default: break
        }
    }

    private func updateFollowing() {
        guard let scrollView else { return }
        let interacting = scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
        if isInteracting != interacting { isInteracting = interacting }
        if manuallyPaused && returningToBottom && distanceToBottom <= 12 {
            manuallyPaused = false
            returningToBottom = false
            if !isFollowingBottom { isFollowingBottom = true }
        }
        guard interacting else {
            // A layout change may have occurred during the drag. Resume only
            // when the reader is still following the end.
            layoutChanged()
            return
        }

        let distance = distance(toBottomOf: scrollView)
        // A little hysteresis prevents the jump button from flickering while
        // a reader springs at the lower edge or keyboard insets change.
        if manuallyPaused { return }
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

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject {
        private let state: ChatScrollState
        private var retryScheduled = false
        private var detached = false
        private var observations: [NSKeyValueObservation] = []
        private weak var attachedScrollView: UIScrollView?
        private var settling = false

        init(state: ChatScrollState) {
            self.state = state
        }

        func detach() {
            detached = true
            observations.forEach { $0.invalidate() }
            observations.removeAll()
            attachedScrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panChanged))
            attachedScrollView = nil
        }

        func attach(to view: UIView, attempt: Int) {
            guard !detached else { return }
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
            observations.append(contentsOf: [
                scrollView.observe(\.contentSize, options: [.old, .new]) { [weak self] _, change in
                    guard change.oldValue != change.newValue else { return }
                    self?.state.layoutChanged()
                },
                scrollView.observe(\.bounds, options: [.old, .new]) { [weak self] _, change in
                    // Bounds origin changes on every scroll; only viewport
                    // dimensions affect the target after a keyboard resize.
                    guard let old = change.oldValue, let new = change.newValue,
                          old.size != new.size else { return }
                    self?.state.layoutChanged()
                },
                scrollView.observe(\.contentInset, options: [.old, .new]) { [weak self] _, change in
                    guard change.oldValue != change.newValue else { return }
                    self?.state.layoutChanged()
                }
            ])
            state.layoutChanged()
        }

        @objc private func panChanged() {
            if let scrollView = attachedScrollView { state.userPan(scrollView.panGestureRecognizer) }
            state.scheduleUpdate()
            if let scrollView = attachedScrollView,
               [UIGestureRecognizer.State.ended, .cancelled, .failed].contains(scrollView.panGestureRecognizer.state) {
                checkSettled()
            }
        }

        private func checkSettled() {
            guard !detached, !settling else { return }
            settling = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, !self.detached else { return }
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
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            // Existing long histories open at the latest reply. Short
            // content aligns at the top; no native size-change bottom anchor.
            content
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.top, for: .alignment)
        } else {
            content
        }
    }
}

extension View {
    func chatBottomAnchoring(_ state: ChatScrollState) -> some View {
        modifier(ChatBottomAnchoring())
    }
}
