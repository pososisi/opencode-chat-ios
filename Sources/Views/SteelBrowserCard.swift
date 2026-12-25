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
        guard depth < 8, let value else { return nil }
        switch value {
        case .string(let text):
            guard text.utf8.count < 50000, let json = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) else { return nil }
            return parse(json, depth: depth + 1)
        case .object(let fields):
            if let id = fields["sessionId"]?.stringValue, let status = fields["status"]?.stringValue,
               let time = fields["expiresAt"]?.stringValue.flatMap(Double.init),
               let session = Self(["sessionId": id, "status": status, "expiresAt": time,
                                   "createdAt": fields["createdAt"]?.stringValue.flatMap(Double.init) ?? time - 300000]) {
                return session
            }
            for key in ["content", "contentItems", "text", "output", "result", "structuredContent"] {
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

    var live: Bool { status == "live" && expiresAt > Date().timeIntervalSince1970 * 1000 }
}

/// One transcript entry for a browser operation, not one entry per tab or command.
struct SteelBrowserActivity: Equatable, Identifiable {
    let id: String
    var session: SteelBrowserSession?
    var status: ChatIntegrationStatus

    static func isTool(_ name: String) -> Bool {
        name == "opened_browser" || name.hasSuffix("__opened_browser") ||
            (name.contains("opened_search_steel") && name.hasSuffix("opened_browser"))
    }

    static func toolStatus(_ status: String?) -> ChatIntegrationStatus {
        switch status {
        case "running", "inProgress", "streaming", "pending": return .running
        case "failed", "error": return .failed
        case "completed": return .complete
        default: return .checking
        }
    }

    /// Keep the live browser visible across incremental tool results. A failed
    /// click is not a failed browser session; its details remain in Processes.
    var displayStatus: ChatIntegrationStatus {
        guard let session else { return status }
        return session.live ? .running : .complete
    }
}

struct SteelBrowserCard: View {
    let activity: SteelBrowserActivity
    let api: CodexGateway?
    let threadID: String
    @EnvironmentObject private var store: AppStore
    @State private var viewer: URL?
    @State private var viewerRevision = UUID()
    @State private var loading = false
    @State private var stopped = false
    @State private var expired = false
    @State private var unavailable = false
    @State private var expanded = false
    @State private var requestGeneration = UUID()

    private var session: SteelBrowserSession? { activity.session }
    private var live: Bool { session?.live == true && !stopped && !expired }
    private var status: ChatIntegrationStatus {
        if stopped || expired { return .complete }
        return activity.displayStatus
    }
    private var title: String { CatalogLanguage.text("Браузер Steel", "Steel browser", "Браузер Steel") }
    private var expiryKey: String { (session?.id ?? "") + ":" + String(session?.expiresAt ?? 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChatIntegrationHeader(title: title, symbol: "safari", status: status)
            if live {
                if let viewer, let session, !expanded {
                    Button {
                        expanded = true
                    } label: {
                        SteelLiveView(url: viewer, id: session.id, onFailure: { unavailable = true })
                            .id(viewerRevision)
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .allowsHitTesting(false)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption.weight(.semibold)).padding(9)
                                    .background(.ultraThinMaterial, in: Circle()).padding(8)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(CatalogLanguage.text("На весь экран", "Full screen", "На весь екран"))
                    HStack {
                        Button { self.viewer = nil } label: {
                            Label(CatalogLanguage.text("Свернуть", "Collapse", "Згорнути"), systemImage: "chevron.up")
                        }
                        Spacer()
                        Button { expanded = true } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                        }
                        .accessibilityLabel(CatalogLanguage.text("На весь экран", "Full screen", "На весь екран"))
                    }.buttonStyle(.plain)
                } else if !expanded {
                    Button {
                        Task { await show(fullScreen: true) }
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
            if unavailable && live {
                Text(verbatim: CatalogLanguage.text("Прямой просмотр недоступен. Попробуйте ещё раз.", "Live view unavailable. Try again.", "Прямий перегляд недоступний. Спробуйте ще раз."))
                    .font(.caption).foregroundStyle(.secondary)
                Button(CatalogLanguage.text("Повторить", "Retry", "Повторити")) {
                    Task { await show(fullScreen: true) }
                }.disabled(loading)
            }
        }
        .padding(14)
        .chatIntegrationSurface()
        .fullScreenCover(isPresented: $expanded) { fullScreenViewer }
        .task(id: expiryKey) {
            guard let session else { return }
            let remaining = max(0, min(300, (session.expiresAt - Date().timeIntervalSince1970 * 1000) / 1000))
            do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
            catch { return }
            expired = true
            viewer = nil
        }
        .onChange(of: session?.id) { _ in
            requestGeneration = UUID()
            loading = false
            stopped = false
            expired = false
            unavailable = false
            viewer = nil
            expanded = false
        }
        .onChange(of: session?.status) { value in
            if value != "live" { viewer = nil; requestGeneration = UUID(); loading = false }
        }
        .onDisappear {
            if !expanded { viewer = nil; requestGeneration = UUID(); loading = false }
        }
    }

    private var fullScreenViewer: some View {
        VStack(spacing: 0) {
            HStack {
                Button { expanded = false } label: {
                    Image(systemName: "xmark").font(.headline).padding(12)
                }.accessibilityLabel(CatalogLanguage.text("Закрыть", "Close", "Закрити"))
                Spacer()
                VStack(spacing: 3) {
                    Text(verbatim: title).font(.headline)
                    Text(verbatim: live ? CatalogLanguage.text("Прямой эфир · только просмотр", "Live · view only", "Прямий ефір · лише перегляд") :
                         CatalogLanguage.text("Сессия завершена", "Session ended", "Сесію завершено"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { Task { await show(fullScreen: true) } } label: {
                    Image(systemName: "arrow.clockwise").font(.headline).padding(12)
                }.disabled(!live || loading)
                .accessibilityLabel(CatalogLanguage.text("Обновить просмотр", "Refresh view", "Оновити перегляд"))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            ZStack {
                Color.black
                if live, let viewer, let session {
                    SteelLiveView(url: viewer, id: session.id, onFailure: { unavailable = true })
                        .id(viewerRevision)
                        .allowsHitTesting(false)
                }
                if loading {
                    ProgressView().tint(.white).padding(18)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                } else if unavailable || !live {
                    VStack(spacing: 12) {
                        Image(systemName: live ? "wifi.exclamationmark" : "checkmark.circle").font(.largeTitle)
                        Text(verbatim: live ? CatalogLanguage.text("Просмотр недоступен", "View unavailable", "Перегляд недоступний") :
                             CatalogLanguage.text("Браузер завершил работу", "Browser finished", "Браузер завершив роботу"))
                        if live {
                            Button(CatalogLanguage.text("Повторить", "Retry", "Повторити")) {
                                Task { await show(fullScreen: true) }
                            }.buttonStyle(.borderedProminent)
                        }
                    }.foregroundStyle(.white).padding(24)
                }
            }
            if api != nil && live {
                Button(role: .destructive) { Task { await stop() } } label: {
                    Label(CatalogLanguage.text("Остановить браузер", "Stop browser", "Зупинити браузер"), systemImage: "stop.circle")
                }
                .buttonStyle(.bordered).disabled(loading).padding(10)
            }
        }
        .background { AppBackdrop().ignoresSafeArea() }
        .tint(AppTheme.accent)
    }

    @MainActor private func show(fullScreen: Bool) async {
        guard !loading, live, let session else { return }
        let generation = UUID()
        requestGeneration = generation
        loading = true
        defer { if requestGeneration == generation { loading = false } }
        unavailable = false
        if fullScreen { expanded = true }
        do {
            let url: URL
            if let api {
                let data = try await api.call("integration/browserView", ["threadId": threadID, "sessionId": session.id])
                guard requestGeneration == generation else { return }
                if let returned = SteelBrowserSession(data), returned.status != "live" {
                    stopped = true; viewer = nil; return
                }
                guard data["status"] as? String == "live", let value = data["debugUrl"] as? String,
                      let checked = SteelBrowserSession.viewerURL(value, id: session.id) else { unavailable = true; return }
                url = checked
            } else {
                url = try await store.steelBrowserView(sessionID: session.id)
            }
            guard requestGeneration == generation, self.session?.id == session.id, live else { return }
            viewer = url
            viewerRevision = UUID()
        } catch {
            if requestGeneration == generation { unavailable = true }
        }
    }

    @MainActor private func stop() async {
        guard let api, let session, live, !loading else { return }
        let generation = requestGeneration
        loading = true
        defer { if requestGeneration == generation { loading = false } }
        do {
            let result = try await api.call("integration/browserStop", ["threadId": threadID, "sessionId": session.id, "confirmed": true])
            guard requestGeneration == generation, self.session?.id == session.id else { return }
            guard result["status"] as? String == "ended" else { unavailable = true; return }
            stopped = true
            viewer = nil
        } catch { if requestGeneration == generation { unavailable = true } }
    }
}

private struct SteelLiveView: UIViewRepresentable {
    let url: URL
    let id: String
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(id: id, onFailure: onFailure) }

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
        web.navigationDelegate = nil
        web.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let id: String
        let onFailure: () -> Void
        init(id: String, onFailure: @escaping () -> Void) { self.id = id; self.onFailure = onFailure }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { onFailure() }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { onFailure() }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onFailure() }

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
