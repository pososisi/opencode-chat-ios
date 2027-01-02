import SwiftUI
import UIKit

/// A read-only indicator inside the application's own window. The label
/// changes locally; no SwiftUI store, root or chat view receives timer ticks.
struct AppMemoryCounter: UIViewRepresentable {
    func makeUIView(context: Context) -> AppMemoryCounterProbe {
        AppMemoryCounterProbe(frame: .zero)
    }

    func updateUIView(_ view: AppMemoryCounterProbe, context: Context) {
        view.updateVisibility()
    }

    static func dismantleUIView(_ view: AppMemoryCounterProbe, coordinator: ()) {
        view.detach()
    }
}

final class AppMemoryCounterProbe: UIView {
    private let label = UILabel()
    private weak var installedWindow: UIWindow?
    private var timer: Timer?
    private let sampleQueue = DispatchQueue(label: "openedchat.ram-counter", qos: .utility)
    private var sampleGate = AppMemorySamplingGate()
    private var suspended = true
    private var detached = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        label.isUserInteractionEnabled = false
        label.isAccessibilityElement = false
        label.text = "RAM —"
        label.font = .monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.isHidden = true

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(suspend(_:)), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(suspend(_:)), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(suspend(_:)), name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(suspend(_:)), name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(activate(_:)), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(activate(_:)), name: UIScene.didActivateNotification, object: nil)
        center.addObserver(self, selector: #selector(geometryChanged(_:)), name: UIDevice.orientationDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if installedWindow !== window {
            stopSampling()
            label.removeFromSuperview()
            installedWindow = window
            if let window { window.addSubview(label) }
            suspended = UIApplication.shared.applicationState != .active
                || window?.windowScene?.activationState != .foregroundActive
        }
        updateVisibility()
        DispatchQueue.main.async { [weak self] in self?.updateVisibility() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateVisibility()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateVisibility()
    }

    private func belongsToScene(_ notification: Notification) -> Bool {
        guard let scene = notification.object as? UIScene else { return true }
        return scene === installedWindow?.windowScene
    }

    @objc private func suspend(_ notification: Notification) {
        guard belongsToScene(notification) else { return }
        suspended = true
        updateVisibility()
    }

    @objc private func activate(_ notification: Notification) {
        guard belongsToScene(notification) else { return }
        suspended = false
        updateVisibility()
        DispatchQueue.main.async { [weak self] in self?.updateVisibility() }
    }

    @objc private func geometryChanged(_ notification: Notification) {
        updateVisibility()
        DispatchQueue.main.async { [weak self] in self?.updateVisibility() }
    }

    func updateVisibility() {
        guard !detached, let window = installedWindow, let scene = window.windowScene,
              !suspended, UIApplication.shared.applicationState == .active,
              scene.activationState == .foregroundActive,
              UIDevice.current.userInterfaceIdiom == .phone,
              scene.interfaceOrientation == .portrait,
              window.bounds.width < window.bounds.height,
              scene.statusBarManager?.isStatusBarHidden == false else {
            stopSampling()
            label.isHidden = true
            return
        }

        // Public UIKit does not expose the clock bounds. Stay entirely in the
        // lower part of the ordinary tall portrait safe area, away from both
        // the center cutout/Live Activity and the navigation controls below.
        // Skip short/irregular status bars rather than cover other controls.
        let top = window.safeAreaInsets.top
        let width = window.bounds.width
        guard (44...66).contains(top), (320...460).contains(width) else {
            stopSampling()
            label.isHidden = true
            return
        }
        let size = CGSize(width: 86, height: 11)
        label.frame = CGRect(x: width * 0.18 - size.width / 2,
                             y: top - size.height - 1,
                             width: size.width, height: size.height)
        label.isHidden = false
        startSamplingIfNeeded()
    }

    private func startSamplingIfNeeded() {
        guard timer == nil else { return }
        sampleGate.start()
        // The lightweight timer also fires while scrolling. Only the label
        // changes on the main thread; the Mach query runs on a utility queue.
        let timer = Timer(timeInterval: 1.5, target: self, selector: #selector(timerFired(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 0.25
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        sampleMemory() // immediate fresh result on launch or foreground return
    }

    @objc private func timerFired(_ timer: Timer) {
        guard self.timer === timer else { return }
        sampleMemory()
    }

    private func sampleMemory() {
        guard let generation = sampleGate.begin() else { return }
        sampleQueue.async { [weak self] in
            let next = AppMemoryFootprint.displayedMegabytes(bytes: AppMemoryFootprint.bytes())
            let measuredAt = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // A pending sample can outlive deactivation or a long UI
                // stall. Never publish a stale result in the next foreground.
                switch self.sampleGate.finish(generation: generation,
                                              age: ProcessInfo.processInfo.systemUptime - measuredAt) {
                case .publish:
                    if self.label.text != next { self.label.text = next }
                case .resample:
                    self.sampleMemory()
                case .discard:
                    break
                }
            }
        }
    }

    private func stopSampling() {
        timer?.invalidate()
        timer = nil
        sampleGate.stop()
        if label.text != "RAM —" { label.text = "RAM —" }
    }

    func detach() {
        detached = true
        stopSampling()
        label.isHidden = true
        label.removeFromSuperview()
        installedWindow = nil
        NotificationCenter.default.removeObserver(self)
    }
}
