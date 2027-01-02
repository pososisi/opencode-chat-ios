import SwiftUI
import UIKit

/// A live source thumbnail opens a native zoomable viewer. The source scroll
/// position is left untouched while the owner pans, zooms or dismisses it.
struct InteractiveImagePreview: View {
    let image: UIImage
    var maxHeight: CGFloat = 300
    var shareURL: URL? = nil
    var squareThumbnailSize: CGFloat? = nil
    // A small display rendition can avoid expanding the full image while
    // scrolling; the native zoom viewer still uses the original image.
    var thumbnailImage: UIImage? = nil

    var body: some View {
        Group {
            if let size = squareThumbnailSize {
                Image(uiImage: thumbnailImage ?? image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
            } else {
                Image(uiImage: thumbnailImage ?? image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: maxHeight)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
        .overlay { PreviewThumbnailControl(image: image, shareURL: shareURL) }
    }
}

private struct PreviewThumbnailControl: UIViewRepresentable {
    let image: UIImage
    let shareURL: URL?
    func makeUIView(context: Context) -> PreviewSourceControl { PreviewSourceControl(frame: .zero) }
    func updateUIView(_ uiView: PreviewSourceControl, context: Context) {
        uiView.previewImage = image
        uiView.shareURL = shareURL
        uiView.accessibilityLabel = CatalogLanguage.text("Открыть изображение", "Open image", "Відкрити зображення")
    }
}

private final class PreviewSourceControl: UIControl {
    var previewImage: UIImage?
    var shareURL: URL?
    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        addTarget(self, action: #selector(showPreview), for: .touchUpInside)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func showPreview() {
        guard let previewImage, window != nil else { return }
        var responder: UIResponder? = self
        var presenter: UIViewController?
        while let current = responder {
            if let controller = current as? UIViewController { presenter = controller; break }
            responder = current.next
        }
        guard let presenter, presenter.presentedViewController == nil else { return }
        let viewer = ImagePreviewController(image: previewImage, source: self, shareURL: shareURL)
        viewer.modalPresentationStyle = .overFullScreen
        viewer.modalPresentationCapturesStatusBarAppearance = true
        presenter.present(viewer, animated: false)
    }

    override func accessibilityActivate() -> Bool {
        showPreview()
        return true
    }
}

private final class ImagePreviewController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private let image: UIImage
    private weak var source: UIView?
    private let shareURL: URL?
    private let backdrop = UIView()
    private let scroll = UIScrollView()
    private let picture = UIImageView()
    private let chrome = UIStackView()
    private var previousSize = CGSize.zero
    private var shown = false
    private var closing = false
    private var dragging = false
    private var transitionInProgress = false

    init(image: UIImage, source: UIView, shareURL: URL?) {
        self.image = image
        self.source = source
        self.shareURL = shareURL
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityViewIsModal = true
        backdrop.backgroundColor = .black
        backdrop.alpha = 0
        view.addSubview(backdrop)

        scroll.delegate = self
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 4
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.bouncesZoom = true
        scroll.panGestureRecognizer.isEnabled = false
        scroll.alpha = 0
        view.addSubview(scroll)
        picture.image = image
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = true
        picture.accessibilityTraits = .image
        picture.accessibilityLabel = CatalogLanguage.text("Изображение", "Image", "Зображення")
        picture.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: CatalogLanguage.text("Увеличить", "Zoom in", "Збільшити"), target: self, selector: #selector(accessibleZoomIn)),
            UIAccessibilityCustomAction(name: CatalogLanguage.text("Уменьшить", "Zoom out", "Зменшити"), target: self, selector: #selector(accessibleZoomOut))
        ]
        scroll.addSubview(picture)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        scroll.addGestureRecognizer(pan)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoomTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)

        chrome.axis = .horizontal
        chrome.alignment = .center
        chrome.spacing = 12
        chrome.translatesAutoresizingMaskIntoConstraints = false
        if shareURL != nil {
            chrome.addArrangedSubview(button("square.and.arrow.up", label: CatalogLanguage.text("Поделиться", "Share", "Поділитися"), selector: #selector(shareImage)))
        }
        chrome.addArrangedSubview(button("xmark", label: CatalogLanguage.text("Закрыть", "Close", "Закрити"), selector: #selector(closePreview)))
        chrome.alpha = 0
        view.addSubview(chrome)
        NSLayoutConstraint.activate([
            chrome.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            chrome.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16)
        ])
    }

    private func button(_ icon: String, label: String, selector: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)), for: .normal)
        button.tintColor = UIColor(AccentActionForeground.color(darkSurface: true))
        button.backgroundColor = UIColor(white: 0.13, alpha: 0.9)
        button.layer.cornerRadius = 22
        button.accessibilityLabel = label
        button.addTarget(self, action: selector, for: .touchUpInside)
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return button
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdrop.frame = view.bounds
        guard previousSize != view.bounds.size, !closing, !dragging else { return }
        previousSize = view.bounds.size
        scroll.transform = .identity
        scroll.frame = view.bounds
        scroll.setZoomScale(1, animated: false)
        let fit = fittedRect(in: scroll.bounds)
        picture.frame = CGRect(origin: .zero, size: fit.size)
        scroll.contentSize = fit.size
        centerContents()
    }

    private func fittedRect(in bounds: CGRect) -> CGRect {
        guard image.size.width > 0, image.size.height > 0 else { return bounds }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    private func sourceFrame() -> CGRect? {
        guard let source, let window = source.window, window === view.window else { return nil }
        let rect = source.convert(source.bounds, to: view)
        guard rect.width > 0, rect.height > 0, rect.intersects(view.bounds) else { return nil }
        return fittedRect(in: rect)
    }

    private func transitionImage(frame: CGRect) -> UIImageView {
        let overlay = UIImageView(image: image)
        overlay.contentMode = .scaleAspectFit
        overlay.clipsToBounds = true
        overlay.frame = frame
        overlay.isAccessibilityElement = false
        view.insertSubview(overlay, belowSubview: chrome)
        return overlay
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !shown else { return }
        shown = true
        let reduced = UIAccessibility.isReduceMotionEnabled
        transitionInProgress = true
        guard !reduced, let origin = sourceFrame() else {
            UIView.animate(withDuration: reduced ? 0.12 : 0.20, animations: {
                self.backdrop.alpha = 1; self.scroll.alpha = 1; self.chrome.alpha = 1
            }, completion: { _ in self.transitionInProgress = false })
            return
        }
        let overlay = transitionImage(frame: origin)
        overlay.layer.cornerRadius = 14
        UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.90, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
            overlay.frame = self.fittedRect(in: self.view.bounds)
            overlay.layer.cornerRadius = 0
            self.backdrop.alpha = 1
            self.chrome.alpha = 1
        }, completion: { _ in
            self.scroll.alpha = 1
            overlay.removeFromSuperview()
            self.transitionInProgress = false
        })
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContents()
        let canPan = scrollView.zoomScale > 1.01
        if scrollView.panGestureRecognizer.isEnabled != canPan { scrollView.panGestureRecognizer.isEnabled = canPan }
    }

    private func centerContents() {
        let x = max(0, (scroll.bounds.width - scroll.contentSize.width) / 2)
        let y = max(0, (scroll.bounds.height - scroll.contentSize.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if scroll.zoomScale <= 1.001 { scroll.contentOffset = CGPoint(x: -x, y: -y) }
    }

    @objc private func zoomTap(_ gesture: UITapGestureRecognizer) {
        guard !dragging, !closing, !transitionInProgress else { return }
        if scroll.zoomScale > 1.01 {
            scroll.setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled)
            return
        }
        let point = gesture.location(in: picture)
        let scale: CGFloat = 2.5
        let rect = CGRect(x: point.x - scroll.bounds.width / scale / 2,
                          y: point.y - scroll.bounds.height / scale / 2,
                          width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
        scroll.zoom(to: rect, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    @objc private func accessibleZoomIn(_ action: UIAccessibilityCustomAction) -> Bool {
        guard !closing, !transitionInProgress else { return false }
        scroll.setZoomScale(min(scroll.maximumZoomScale, scroll.zoomScale + 1), animated: !UIAccessibility.isReduceMotionEnabled)
        return true
    }
    @objc private func accessibleZoomOut(_ action: UIAccessibilityCustomAction) -> Bool {
        guard !closing, !transitionInProgress else { return false }
        scroll.setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled)
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard !closing, !transitionInProgress, scroll.zoomScale <= 1.01,
              let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: view)
        return velocity.y > 0 && velocity.y > abs(velocity.x) * 1.3
    }

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        let moved = pan.translation(in: view)
        switch pan.state {
        case .began:
            dragging = true
        case .changed:
            guard dragging else { return }
            let y = max(0, moved.y)
            let progress = min(y / max(view.bounds.height * 0.65, 1), 1)
            let scale = UIAccessibility.isReduceMotionEnabled ? 1 : 1 - progress * 0.32
            scroll.transform = CGAffineTransform(translationX: moved.x * 0.25, y: y).scaledBy(x: scale, y: scale)
            backdrop.alpha = 1 - 0.88 * progress
            chrome.alpha = 1 - progress
        case .ended:
            guard dragging else { return }
            dragging = false
            let distance = max(0, moved.y)
            let eligible = distance > min(view.bounds.height * 0.23, 170)
                || (distance > 45 && pan.velocity(in: view).y > 950)
            if eligible { finishClose() } else { restore() }
        case .cancelled, .failed:
            dragging = false
            restore()
        default: break
        }
    }

    private func restore() {
        guard !closing else { return }
        transitionInProgress = true
        let reduced = UIAccessibility.isReduceMotionEnabled
        UIView.animate(withDuration: reduced ? 0.12 : 0.32, delay: 0, usingSpringWithDamping: reduced ? 1 : 0.80, initialSpringVelocity: 0, options: [.beginFromCurrentState], animations: {
            self.scroll.transform = .identity
            self.backdrop.alpha = 1
            self.chrome.alpha = 1
        }, completion: { _ in self.transitionInProgress = false })
    }

    @objc private func closePreview() { finishClose() }
    override func accessibilityPerformEscape() -> Bool { finishClose(); return true }

    private func finishClose() {
        guard !closing, !transitionInProgress else { return }
        closing = true
        let reduced = UIAccessibility.isReduceMotionEnabled
        let completion: (Bool) -> Void = { _ in self.dismiss(animated: false) }
        if !reduced, scroll.zoomScale <= 1.01, let target = sourceFrame() {
            let overlay = transitionImage(frame: picture.convert(picture.bounds, to: view))
            scroll.alpha = 0
            UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseOut, .beginFromCurrentState], animations: {
                overlay.frame = target
                overlay.layer.cornerRadius = 14
                self.backdrop.alpha = 0
                self.chrome.alpha = 0
            }, completion: completion)
        } else {
            UIView.animate(withDuration: 0.16, animations: {
                self.scroll.alpha = 0; self.backdrop.alpha = 0; self.chrome.alpha = 0
            }, completion: completion)
        }
    }

    @objc private func shareImage() {
        guard let shareURL, !closing, !transitionInProgress else { return }
        let activity = UIActivityViewController(activityItems: [shareURL], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = chrome
        activity.popoverPresentationController?.sourceRect = chrome.bounds
        present(activity, animated: true)
    }
}
