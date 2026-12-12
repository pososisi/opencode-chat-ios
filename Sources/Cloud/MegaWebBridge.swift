import Foundation
import UIKit
import WebKit

enum MegaBridgeError: LocalizedError {
    case unavailable
    case timeout
    case cancelled
    case message(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "MEGA-модуль недоступен в этой сборке."
        case .timeout:
            return "MEGA не ответила вовремя. Проверьте сеть и попробуйте снова."
        case .cancelled:
            return "Операция с MEGA отменена."
        case .message(let text):
            return text
        }
    }

    /// `true` when the WebView lost its logged-in megajs session, so the next
    /// operation has to sign in again before it can talk to MEGA.
    var isSessionFailure: Bool {
        switch self {
        case .cancelled, .unavailable, .timeout:
            // A timed-out call may have left megajs waiting forever, so the
            // next operation signs in again instead of reusing that session.
            return true
        case .message(let text):
            return text.contains("перезапущ") || text.contains("нет активной сессии")
        }
    }
}

@MainActor
final class MegaWebBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?

        init(target: WKScriptMessageHandler) {
            self.target = target
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(userContentController, didReceive: message)
        }
    }

    private var webView: WKWebView?
    private var hostView: UIView?
    private var isReady = false
    private var readyContinuations: [CheckedContinuation<Void, Error>] = []
    private var readyTimeout: Task<Void, Never>?
    private var pending: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var timeouts: [String: Task<Void, Never>] = [:]

    func call(
        method: String,
        arguments: [Any] = [],
        timeout: TimeInterval = 60
    ) async throws -> [String: Any] {
        try await prepare()

        guard let webView else {
            throw MegaBridgeError.unavailable
        }

        let id = UUID().uuidString
        let argsData = try JSONSerialization.data(withJSONObject: arguments)
        let argsString = String(data: argsData, encoding: .utf8) ?? "[]"
        let script = "window.megaCall(\(quoted(id)), \(quoted(method)), \(quoted(argsString))); true;"
        let nanoseconds = UInt64(max(timeout, 1) * 1_000_000_000)

        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            timeouts[id] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: nanoseconds)
                DispatchQueue.main.async {
                    guard let self, self.pending[id] != nil else { return }
                    // Drop only this call. The WebView (and the logged-in
                    // session) stays alive so the next attempt can retry
                    // instead of having to sign in to MEGA again.
                    self.finish(id: id, result: .failure(MegaBridgeError.timeout))
                }
            }

            webView.evaluateJavaScript(script) { [weak self] _, error in
                guard let error else { return }
                DispatchQueue.main.async {
                    guard let self, self.pending[id] != nil else { return }
                    self.finish(
                        id: id,
                        result: .failure(MegaBridgeError.message(error.localizedDescription))
                    )
                }
            }
        }
    }

    func cancelAll() {
        reset(reason: .cancelled)
    }

    private func prepare() async throws {
        if isReady { return }
        if webView == nil {
            try makeWebView()
        } else if hostView?.window == nil, let webView {
            // The bridge was created before a window was available. Without a
            // window WebKit suspends the page and login never finishes.
            attachToWindow(webView)
        }
        if isReady { return }

        try await withCheckedThrowingContinuation { continuation in
            readyContinuations.append(continuation)
        }
    }

    private func makeWebView() throws {
        guard let htmlURL = Bundle.main.url(forResource: "mega-bridge", withExtension: "html") else {
            throw MegaBridgeError.unavailable
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let userContent = WKUserContentController()
        userContent.add(WeakHandler(target: self), name: "mega")
        config.userContentController = userContent

        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        webView = view
        attachToWindow(view)

        if let html = try? String(contentsOf: htmlURL, encoding: .utf8),
           let scriptURL = Bundle.main.url(forResource: "megajs.browser", withExtension: "js"),
           let script = try? String(contentsOf: scriptURL, encoding: .utf8) {
            let inline = html.replacingOccurrences(
                of: "<script src=\"megajs.browser.js\"></script>",
                with: "<script>\(script)</script>"
            )
            view.loadHTMLString(inline, baseURL: URL(string: "https://mega.nz/"))
        } else {
            view.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
        }

        readyTimeout?.cancel()
        readyTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            DispatchQueue.main.async {
                guard let self, !self.isReady else { return }
                self.reset(reason: .timeout)
            }
        }
    }

    /// A WKWebView that is not in a window may be throttled or suspended by
    /// WebKit, so megajs never finishes `storage.ready` and the Swift 40 s
    /// timeout fires. Keep the bridge in a tiny, transparent host view.
    private func attachToWindow(_ view: WKWebView) {
        if let hostView, hostView.window != nil { return }
        hostView?.removeFromSuperview()
        hostView = nil

        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first else {
            return
        }

        let container = UIView(frame: CGRect(x: 0, y: 0, width: 2, height: 2))
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false
        container.alpha = 0.01
        container.clipsToBounds = true

        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
        window.addSubview(container)
        hostView = container
    }

    private func finish(id: String, result: Result<[String: Any], Error>) {
        timeouts[id]?.cancel()
        timeouts[id] = nil

        guard let continuation = pending.removeValue(forKey: id) else { return }
        continuation.resume(with: result)
    }

    private func reset(reason: MegaBridgeError = .message("MEGA-сессия перезапущена. Попробуйте ещё раз.")) {
        readyTimeout?.cancel()
        readyTimeout = nil

        let ready = readyContinuations
        readyContinuations = []
        ready.forEach { $0.resume(throwing: reason) }

        let outstanding = pending
        pending = [:]
        for (id, continuation) in outstanding {
            timeouts[id]?.cancel()
            timeouts[id] = nil
            continuation.resume(throwing: reason)
        }

        webView?.stopLoading()
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView = nil
        hostView?.removeFromSuperview()
        hostView = nil
        isReady = false
    }

    private func quoted(_ value: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let id = body["id"] as? String,
              let ok = body["ok"] as? Bool
        else { return }

        if ok, let result = body["result"] as? [String: Any] {
            finish(id: id, result: .success(result))
        } else {
            let text = body["error"] as? String ?? "Ошибка MEGA"
            finish(id: id, result: .failure(MegaBridgeError.message(text)))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isReady = true
        readyTimeout?.cancel()
        readyTimeout = nil
        let continuations = readyContinuations
        readyContinuations = []
        continuations.forEach { $0.resume() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reset(reason: .message(error.localizedDescription))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reset(reason: .message(error.localizedDescription))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reset(reason: .message("MEGA-модуль перезапустился. Попробуйте ещё раз."))
    }
}
