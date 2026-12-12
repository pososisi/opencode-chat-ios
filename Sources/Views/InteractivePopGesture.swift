import SwiftUI
import UIKit

/// Keeps the native edge-swipe back gesture alive when the navigation bar is
/// hidden. SwiftUI disables `interactivePopGestureRecognizer` in that case and
/// may disable it again after the screen appears, so the gesture is re-armed on
/// every layout/update instead of only once.
struct InteractivePopGesture: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        PopGestureHost()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        (uiViewController as? PopGestureHost)?.installIfNeeded()
    }

    private final class PopGestureHost: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            installIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            installIfNeeded()
            // Hiding the navigation bar is applied by SwiftUI around the same
            // time; re-arm once after that layout settles.
            DispatchQueue.main.async { [weak self] in
                self?.installIfNeeded()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.installIfNeeded()
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            installIfNeeded()
        }

        func installIfNeeded() {
            guard let navigation = enclosingNavigationController(),
                  let gesture = navigation.interactivePopGestureRecognizer
            else { return }

            if gesture.delegate !== self {
                gesture.delegate = self
            }
            if !gesture.isEnabled {
                gesture.isEnabled = true
            }
        }

        /// `navigationController` is nil while the representable is still being
        /// attached, so walk the parent chain as well.
        private func enclosingNavigationController() -> UINavigationController? {
            if let navigationController { return navigationController }
            var current = parent
            while let controller = current {
                if let navigation = controller as? UINavigationController {
                    return navigation
                }
                if let navigation = controller.navigationController {
                    return navigation
                }
                current = controller.parent
            }
            return nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let navigation = enclosingNavigationController() else { return false }
            return navigation.viewControllers.count > 1
        }
    }
}
