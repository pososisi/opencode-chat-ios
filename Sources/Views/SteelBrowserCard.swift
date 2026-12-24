import SwiftUI
import WebKit

struct SteelBrowserSession: Equatable, Identifiable {
    let id: String
    let status: String
    let expiresAt: Double
    let createdAt: Double

    init?(_ data: CodexJSON) {
        guard let id = data["sessionId"] as? String, UUID(uuidString: id) != nil,
              let status = data["status"] as? String, ["live", "ended", "expired"].contains(status),
              let expiresAt = data["expiresAt"] as? Double else { return nil }
        self.id = id
        self.status = status
        self.expiresAt = expiresAt
        self.createdAt = data["createdAt"] as? Double ?? expiresAt - 300000
    }

    static func parse(_ value: JSONValue?, depth: Int = 0) -> Self? {
        guard depth < 4, let value else { return nil }
        switch value {
        case .string(let text):
            guard text.utf8.count < 50000, let json = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) else { return nil }
            return parse(json, depth: depth + 1)
        case .object(let fields):
            if let id = fields["sessionId"]?.stringValue, let status = fields["status"]?.stringValue,
               let time = fields["expiresAt"]?.stringValue.flatMap(Double.init),
               let session = Self(["sessionId": id, "status": status, "expiresAt": time]) {
                return session
            }
            for key in ["content", "text", "output", "result"] {
                if let session = parse(fields[key], depth: depth + 1) { return session }
            }
            return nil
        case .array(let items):
            for item in items.prefix(8) {
                if let session = parse(item, depth: depth + 1) { return session }
            }
            return nil
        default: return nil
        }
    }

    static func viewerURL(_ value: String, id: String) -> URL? {
        guard UUID(uuidString: id) != nil,
              let url = URL(string: value), url.scheme == "https", url.host == "api.steel.dev",
              url.port == nil, url.user == nil, url.password == nil,
              url.path.hasPrefix("/v1/sessions/" + id + "/player/"),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "interactive" }
        items.append(URLQueryItem(name: "interactive", value: "false"))
        components.queryItems = items
        return components.url
    }

    var dashboard: URL? { URL(string: "https://app.steel.dev/sessions/" + id) }
    var live: Bool { status == "live" && expiresAt > Date().timeIntervalSince1970 * 1000 }
}

struct SteelBrowserCard: View {
    let session: SteelBrowserSession
    let api: CodexGateway?
    let threadID: String
    @EnvironmentObject private var store: AppStore
    @State private var viewer: URL?
    @State private var loading = false
    @State private var stopped = false
    @State private var expired = false
    @State private var unavailable = false

    private var title: String { CatalogLanguage.text("Браузер Steel", "Steel browser", "Браузер Steel") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChatIntegrationHeader(title: title, symbol: "safari", status: session.live && !stopped && !expired ? .running : .complete)
            if session.live && !stopped && !expired {
                if let viewer {
                    SteelLiveView(url: viewer, id: session.id)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .allowsHitTesting(false)
                    Button {
                        self.viewer = nil
                    } label: {
                        Label(CatalogLanguage.text("Свернуть", "Collapse", "Згорнути"), systemImage: "chevron.up")
                    }.buttonStyle(.plain)
                } else {
                    Button {
                        Task { await show() }
                    } label: {
                        Label(CatalogLanguage.text("Смотреть браузер", "Watch browser", "Дивитися браузер"), systemImage: "play.rectangle")
                    }.buttonStyle(.borderedProminent).disabled(loading)
                }
                if api != nil {
                    Button(role: .destructive) { Task { await stop() } } label: {
                        Label(CatalogLanguage.text("Остановить браузер", "Stop browser", "Зупинити браузер"), systemImage: "stop.circle")
                    }.buttonStyle(.bordered).disabled(loading)
                }
                if loading { ProgressView().controlSize(.small) }
            }
            if unavailable {
                Text(verbatim: CatalogLanguage.text("Прямой просмотр недоступен. Откройте сессию в Steel.", "Live view unavailable. Open the session in Steel.", "Прямий перегляд недоступний. Відкрийте сесію в Steel."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let url = session.dashboard {
                Link(destination: url) {
                    Label(CatalogLanguage.text("Открыть в Steel", "Open in Steel", "Відкрити у Steel"), systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.medium))
                }
            }
        }
        .padding(14)
        .chatIntegrationSurface()
        .task(id: session.id) {
            let remaining = max(0, min(300, (session.expiresAt - Date().timeIntervalSince1970 * 1000) / 1000))
            do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
            catch { return }
            expired = true
            viewer = nil
        }
        .onChange(of: session.status) { value in if value != "live" { viewer = nil } }
        .onDisappear { viewer = nil }
    }

    @MainActor private func show() async {
        guard !loading, session.live else { return }
        loading = true
        defer { loading = false }
        unavailable = false
        do {
            if let api {
                let data = try await api.call("integration/browserView", ["threadId": threadID, "sessionId": session.id])
                guard data["status"] as? String == "live", let value = data["debugUrl"] as? String,
                      let url = SteelBrowserSession.viewerURL(value, id: session.id) else { unavailable = true; return }
                viewer = url
            } else {
                viewer = try await store.steelBrowserView(sessionID: session.id)
            }
        } catch { unavailable = true }
    }

    @MainActor private func stop() async {
        guard let api, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let result = try await api.call("integration/browserStop", ["threadId": threadID, "sessionId": session.id, "confirmed": true])
            guard result["status"] as? String == "ended" else { unavailable = true; return }
            stopped = true
            viewer = nil
        } catch { unavailable = true }
    }
}

private struct SteelLiveView: UIViewRepresentable {
    let url: URL
    let id: String

    func makeCoordinator() -> Coordinator { Coordinator(id: id) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.scrollView.isScrollEnabled = false
        web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.stopLoading()
        web.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let id: String
        init(id: String) { self.id = id }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard navigationAction.targetFrame?.isMainFrame == true else {
                decisionHandler(navigationAction.targetFrame == nil ? .cancel : .allow)
                return
            }
            let value = navigationAction.request.url?.absoluteString ?? ""
            decisionHandler(SteelBrowserSession.viewerURL(value, id: id) == nil ? .cancel : .allow)
        }
    }
}
