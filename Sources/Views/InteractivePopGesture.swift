import SwiftUI
import UIKit

/// Keeps the edge-swipe back gesture alive when the navigation bar is hidden.
struct InteractivePopGesture: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        PopGestureHost()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    private final class PopGestureHost: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            install()
        }

        private func install() {
            guard let navigation = navigationController,
                  let gesture = navigation.interactivePopGestureRecognizer
            else { return }

            gesture.delegate = self
            gesture.isEnabled = true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
