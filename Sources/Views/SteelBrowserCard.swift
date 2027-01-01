import SwiftUI
import WebKit

struct SteelBrowserSession: Equatable, Identifiable {
    let id: String
    let status: String
    let expiresAt: Double
    let createdAt: Double
    let controller: String
    let handoffReason: String

    init?(_ data: CodexJSON) {
        guard let id = data["sessionId"] as? String, UUID(uuidString: id) != nil,
              let status = data["status"] as? String, ["live", "ended", "expired"].contains(status),
              let expiresAt = data["expiresAt"] as? Double, expiresAt.isFinite, expiresAt > 0 else { return nil }
        self.id = id
        self.status = status
        self.expiresAt = expiresAt
        let created = data["createdAt"] as? Double ?? expiresAt - 300000
        self.createdAt = created.isFinite ? created : expiresAt - 300000
        self.controller = data["controller"] as? String ?? "agent"
        self.handoffReason = data["handoffReason"] as? String ?? ""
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
                                   "createdAt": fields["createdAt"]?.stringValue.flatMap(Double.init) ?? time - 300000,
                                   "controller": fields["controller"]?.stringValue ?? "agent",
                                   "handoffReason": fields["handoffReason"]?.stringValue ?? ""]) {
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
              (url.path == "/v1/sessions/" + id + "/player" || url.path.hasPrefix("/v1/sessions/" + id + "/player/")),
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

@MainActor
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
    @State private var viewFailure: String?
    @State private var expanded = false
    @State private var requestGeneration = UUID()
    @State private var controlGeneration = UUID()
    @State private var controller = "agent"
    @State private var handoffReason = ""
    @State private var controlAvailable = false
    @State private var openCodeControlSupported: Bool?
    @State private var ownerLease = UUID().uuidString.lowercased()
    @State private var attemptedTakeover = false
    @State private var controlError = false
    @State private var controlBusy = false
    @State private var keyboardVisible = false
    @State private var addressPrompt = false
    @State private var addressDraft = ""
    @StateObject private var manual = SteelManualBrowser()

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
                if controller == "requested" {
                    VStack(alignment: .leading, spacing: 7) {
                        Label(CatalogLanguage.text("Агент просит вмешаться", "Agent requests your help", "Агент просить втрутитися"), systemImage: "hand.raised.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.accent)
                        if !handoffReason.isEmpty { Text(verbatim: handoffReason).font(.footnote).foregroundStyle(.secondary) }
                        Button {
                            Task { expanded = true; await show(fullScreen: true); await takeControl() }
                        } label: {
                            Text(verbatim: CatalogLanguage.text("Взять управление на себя", "Take control", "Взяти керування на себе"))
                        }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(loading || controlBusy)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else if controller == "owner" {
                    Text(verbatim: CatalogLanguage.text("Управление у пользователя", "User has control", "Керує користувач"))
                        .font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.accent)
                }
                if let viewer, let session, !expanded {
                    Button {
                        expanded = true
                    } label: {
                        SteelLiveView(url: viewer, id: session.id, onFailure: { [viewerRevision] reason in
                            guard self.viewerRevision == viewerRevision else { return }
                            viewFailure = reason; unavailable = true
                        })
                            .id(viewerRevision)
                            .frame(height: 340)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .allowsHitTesting(false)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption.weight(.semibold)).accentActionForeground().padding(9)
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
                    }.buttonStyle(.plain).accentActionForeground(minimumContrast: 4.5)
                } else if !expanded {
                    Button {
                        Task { await show(fullScreen: true) }
                    } label: {
                        Label(CatalogLanguage.text("Смотреть браузер", "Watch browser", "Дивитися браузер"), systemImage: "play.rectangle")
                    }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(loading)
                }
                if api != nil {
                    Button(role: .destructive) { Task { await stop() } } label: {
                        Label(CatalogLanguage.text("Остановить браузер", "Stop browser", "Зупинити браузер"), systemImage: "stop.circle")
                    }.buttonStyle(.bordered).disabled(loading)
                }
                if loading { ProgressView().controlSize(.small) }
            }
            if unavailable && live {
                Text(verbatim: viewFailure ?? CatalogLanguage.text("Прямой просмотр недоступен. Попробуйте ещё раз.", "Live view unavailable. Try again.", "Прямий перегляд недоступний. Спробуйте ще раз."))
                    .font(.caption).foregroundStyle(.secondary)
                Button(CatalogLanguage.text("Повторить", "Retry", "Повторити")) {
                    Task { await show(fullScreen: true) }
                }.disabled(loading)
            }
        }
        .padding(14)
        .chatIntegrationSurface()
        .fullScreenCover(isPresented: $expanded, onDismiss: {
            keyboardVisible = false
            controlGeneration = UUID(); controlBusy = false
            // Closing the surface cancels unsent input and acknowledges a
            // held-button release before detaching. Keep the owner lease.
            Task {
                let released = await manual.finish()
                if !released && live && !expanded {
                    controlError = true
                    viewFailure = CatalogLanguage.text("Не удалось подтвердить отпускание кнопки. Повторите подключение.", "Mouse release could not be confirmed. Reconnect controls.", "Не вдалося підтвердити відпускання кнопки. Повторіть підключення.")
                }
            }
        }) { fullScreenViewer }
        .task(id: expiryKey + ":control") {
            guard let session, live else { return }
            controller = session.controller; handoffReason = session.handoffReason
            if let lease = SteelOwnerLeaseRegistry.lease(for:session.id) {
                ownerLease = lease; attemptedTakeover = true
            }
            while !Task.isCancelled && live {
                await refreshControl()
                do { try await Task.sleep(nanoseconds: 1_700_000_000) } catch { return }
            }
        }
        .task(id: expiryKey) {
            guard let session, !stopped, !expired else { return }
            guard session.status == "live" else { terminateSession(session.status); return }
            let remaining = max(0, min(300, (session.expiresAt - Date().timeIntervalSince1970 * 1000) / 1000))
            do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
            catch { return }
            guard !Task.isCancelled, self.session?.id == session.id else { return }
            terminateSession("expired")
        }
        .onChange(of: SteelBrowserGrouping.canonicalSession(session?.id)) { _ in
            requestGeneration = UUID(); controlGeneration = UUID()
            loading = false
            stopped = false
            expired = false
            unavailable = false
            viewFailure = nil
            viewer = nil; viewerRevision = UUID()
            expanded = false
            manual.disconnect()
            controller = session?.controller ?? "agent"
            handoffReason = session?.handoffReason ?? ""
            ownerLease = UUID().uuidString.lowercased()
            attemptedTakeover = false; controlError = false; controlBusy = false; controlAvailable = false; openCodeControlSupported = nil
        }
        .onChange(of: session?.controller) { value in
            if let value, !controlBusy, !attemptedTakeover { controller = value; handoffReason = session?.handoffReason ?? "" }
        }
        .onChange(of: session?.status) { value in
            if let value, value != "live" { terminateSession(value) }
        }
        .onDisappear {
            if !expanded {
                viewer = nil; viewerRevision = UUID(); requestGeneration = UUID(); controlGeneration = UUID(); loading = false; controlBusy = false
                Task { _ = await manual.finish() }
            }
        }
    }

    private var ownerMode: Bool { controller == "owner" }
    private var fullScreenViewer: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                circleButton("xmark", label: CatalogLanguage.text("Закрыть", "Close", "Закрити")) { expanded = false }
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    Text(verbatim: CatalogLanguage.text("Окно браузера", "Browser window", "Вікно браузера")).font(.headline)
                    Text(verbatim: live ? (ownerMode
                        ? (attemptedTakeover ? CatalogLanguage.text("Вы управляете браузером", "You control the browser", "Ви керуєте браузером") : CatalogLanguage.text("Управление у пользователя", "User has control", "Керує користувач"))
                        : controller == "requested"
                            ? CatalogLanguage.text("Агент ожидает вас", "Agent is waiting for you", "Агент чекає на вас")
                            : CatalogLanguage.text("Агент управляет браузером", "Agent controls the browser", "Агент керує браузером"))
                        : CatalogLanguage.text("Сессия завершена", "Session ended", "Сесію завершено"))
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                circleButton("chevron.down", label: CatalogLanguage.text("Свернуть", "Collapse", "Згорнути")) { expanded = false }
            }.padding(.horizontal, 14).padding(.vertical, 10)
            if ownerMode && manual.connected {
                manualChrome.disabled(controlBusy || manual.changingTab || manual.dialog != nil)
            }
            ZStack {
                Color.black
                if live, ownerMode, let image = manual.image, manual.connected {
                    SteelManualSurface(image: image, viewport: manual.viewport, browser: manual)
                        .allowsHitTesting(!controlBusy && manual.inputReady)
                } else if live, let viewer, let session {
                    SteelLiveView(url: viewer, id: session.id, onFailure: { [viewerRevision] reason in
                            guard self.viewerRevision == viewerRevision else { return }
                            viewFailure = reason; unavailable = true
                        })
                        .id(viewerRevision).allowsHitTesting(false)
                }
                if live && ownerMode && attemptedTakeover && (!manual.connected || manual.image == nil) && !controlError && !manual.failed {
                    VStack(spacing: 9) {
                        ProgressView().tint(.white)
                        Text(verbatim: CatalogLanguage.text("Подключаем управление…", "Connecting controls…", "Підключаємо керування…")).font(.footnote)
                    }.foregroundStyle(.white).padding(15).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15))
                } else if live && ownerMode && manual.connected && !manual.inputReady && !manual.failed {
                    VStack(spacing: 9) {
                        ProgressView().tint(.white)
                        Text(verbatim: CatalogLanguage.text("Проверяем размер браузера…", "Checking browser viewport…", "Перевіряємо розмір браузера…")).font(.footnote)
                    }.foregroundStyle(.white).padding(15).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 15))
                } else if loading || controlBusy {
                    ProgressView().tint(.white).padding(18)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                } else if unavailable || !live || controlError || manual.failed {
                    VStack(spacing: 10) {
                        Image(systemName: live ? "wifi.exclamationmark" : "checkmark.circle").font(.largeTitle)
                        Text(verbatim: live ? (controlError && api == nil && openCodeControlSupported == false
                            ? CatalogLanguage.text("Для старой сессии доступен только просмотр. Обновите Steel в интеграциях и откройте новый браузер после завершения этой сессии.", "An older session supports viewing only. Update Steel in integrations and open a new browser after this session ends.", "Для старого сеансу доступний лише перегляд. Оновіть Steel в інтеграціях і відкрийте новий браузер після завершення цього сеансу.")
                            : (viewFailure ?? CatalogLanguage.text("Подключение недоступно", "Connection unavailable", "Підключення недоступне"))) :
                             CatalogLanguage.text("Браузер завершил работу", "Browser finished", "Браузер завершив роботу"))
                        if live {
                            Button(CatalogLanguage.text("Повторить", "Retry", "Повторити")) {
                                Task { if attemptedTakeover { await takeControl() } else { await show(fullScreen: true) } }
                            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                        }
                    }.foregroundStyle(.white).padding(24).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
                if ownerMode, let dialog = manual.dialog {
                    VStack(spacing: 10) {
                        Text(verbatim: dialog).font(.subheadline).lineLimit(8)
                        HStack {
                            Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати")) { manual.answerDialog(accept:false) }
                            Button("OK") { manual.answerDialog(accept:true) }
                        }.buttonStyle(.borderedProminent).disabled(controlBusy)
                    }.padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius:16))
                }
                if live && controller == "requested" && !handoffReason.isEmpty {
                    VStack {
                        Text(verbatim: handoffReason).font(.subheadline.weight(.medium))
                            .padding(12).frame(maxWidth: .infinity)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        Spacer()
                    }.padding(12)
                }
            }
            if live {
                HStack(spacing: 8) {
                    if ownerMode && attemptedTakeover {
                        Button {
                            Task { await returnControl() }
                        } label: {
                            Text(verbatim: CatalogLanguage.text("Вернуть управление", "Return control", "Повернути керування"))
                                .font(.headline).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 50)
                        }.buttonStyle(SteelControlPillButtonStyle()).disabled(controlBusy || manual.changingTab || manual.dialog != nil)
                        HStack(spacing: 14) {
                            Button { keyboardVisible.toggle() } label: { Image(systemName: "keyboard").font(.title3.weight(.semibold)) }
                                .accessibilityLabel(CatalogLanguage.text("Клавиатура", "Keyboard", "Клавіатура"))
                            Button { manual.copySelection() } label: { Image(systemName: "document.on.document").font(.title3.weight(.semibold)) }
                                .accessibilityLabel(CatalogLanguage.text("Скопировать", "Copy", "Скопіювати"))
                            Button { manual.paste() } label: { Image(systemName: "clipboard").font(.title3.weight(.semibold)) }
                                .accessibilityLabel(CatalogLanguage.text("Вставить", "Paste", "Вставити"))
                        }.buttonStyle(.plain).accentActionForeground().padding(.horizontal, 14).frame(minHeight:50)
                            .background(.regularMaterial, in: Capsule()).disabled(!manual.connected || manual.image == nil || controlBusy)
                    } else {
                        Button {
                            Task { await takeControl() }
                        } label: {
                            Text(verbatim: CatalogLanguage.text("Взять управление на себя", "Take control", "Взяти керування на себе"))
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                        }.buttonStyle(SteelControlPillButtonStyle())
                            .disabled(controlBusy || loading)
                    }
                }.padding(.horizontal, 12).padding(.vertical, 8)
                SteelRemoteKeyboard(visible: $keyboardVisible, browser: manual).frame(width: 1, height: 1)
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .tint(AppTheme.accent)
        .alert(CatalogLanguage.text("Адрес", "Address", "Адреса"), isPresented: $addressPrompt) {
            TextField("https://", text: $addressDraft).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(CatalogLanguage.text("Перейти", "Go", "Перейти")) { manual.navigate(addressDraft) }
            Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        }
        .onAppear { if ownerMode && attemptedTakeover { Task { await takeControl() } } }
    }

    private func circleButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.headline).accentActionForeground().frame(width: 44, height: 44)
            .background(.regularMaterial, in: Circle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    private var manualChrome: some View {
        HStack(spacing: 12) {
            Button { manual.back() } label: { Image(systemName: "arrow.left").accentActionForeground() }
            Button { manual.reload() } label: { Image(systemName: "arrow.clockwise").accentActionForeground() }
            Button {
                keyboardVisible = false; addressDraft = manual.activeURL; addressPrompt = true
            } label: {
                Text(verbatim: manual.activeURL.isEmpty ? "about:blank" : manual.activeURL)
                    .lineLimit(1).truncationMode(.middle).font(.caption)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(8)
                    .background(.thinMaterial,in:Capsule())
            }
            Menu {
                ForEach(manual.tabs) { tab in
                    Button { Task { await manual.switchTab(tab.id) } } label: {
                        if manual.activeTab == tab.id { Label(tab.title.isEmpty ? tab.url : tab.title, systemImage: "checkmark") }
                        else { Text(verbatim: tab.title.isEmpty ? tab.url : tab.title) }
                    }
                }
                Button { Task { await manual.newTab() } } label: {
                    Label(CatalogLanguage.text("Новая вкладка", "New tab", "Нова вкладка"), systemImage: "plus")
                }
            } label: { Image(systemName: "square.on.square").accentActionForeground() }
        }.buttonStyle(.plain).font(.subheadline.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 8)
            .background(.thinMaterial)
    }

    @MainActor private func terminateSession(_ status: String) {
        if status == "expired" { expired = true } else { stopped = true }
        if let id = session?.id { SteelOwnerLeaseRegistry.clear(id) }
        requestGeneration = UUID(); controlGeneration = UUID(); viewerRevision = UUID()
        controlBusy = false; loading = false; keyboardVisible = false
        controlAvailable = false; attemptedTakeover = false
        viewer = nil; manual.disconnect()
    }

    @MainActor private func applyControl(_ result: CodexJSON) {
        if let mode = result["controller"] as? String { controller = mode }
        if let reason = result["handoffReason"] as? String { handoffReason = reason }
        if let available = result["canControl"] as? Bool { controlAvailable = available }
        if api == nil, result["status"] as? String == "live" {
            openCodeControlSupported = result["controlProtocol"] as? Int == 1
        }
        if controller != "owner" && manual.connected { keyboardVisible = false; manual.disconnect() }
    }

    @MainActor private func refreshControl() async {
        guard live, let session, !controlBusy else { return }
        let id = session.id, generation = requestGeneration, controlStamp = controlGeneration
        do {
            let result: CodexJSON
            if let api {
                result = try await api.call("integration/browserControlState", ["threadId":threadID,"sessionId":id], allowWakeRetry:false)
            } else {
                result = try await store.steelBrowserControlState(sessionID:id)
            }
            guard self.session?.id == id, requestGeneration == generation, controlGeneration == controlStamp,
                  live, !controlBusy else { return }
            if let status = result["status"] as? String, ["ended","expired"].contains(status) {
                terminateSession(status); return
            }
            applyControl(result)
            if api == nil, unavailable, !loading, !manual.connected, expanded, viewer == nil,
                      let link = result["debugUrl"] as? String, let recovered = SteelBrowserSession.viewerURL(link, id: id) {
                // The existing browser can publish its viewer after the first preview failed.
                // Read-only recovery never requests ownership or creates another session.
                viewer = recovered; viewerRevision = UUID(); unavailable = false; viewFailure = nil
            }
        } catch {
            // Old gateways continue to provide the read-only player. Do not
            // create a second browser or silently bypass control.
        }
    }

    @MainActor private func takeControl() async {
        guard live, let session, !controlBusy else { return }
        let id = session.id, lease = SteelOwnerLeaseRegistry.lease(for:session.id) ?? ownerLease
        ownerLease = lease
        SteelOwnerLeaseRegistry.save(lease, session:id, expiresAt:session.expiresAt)
        attemptedTakeover = true; controlBusy = true; controlError = false
        viewFailure = nil
        let stamp = UUID(); controlGeneration = stamp
        defer { if controlGeneration == stamp { controlBusy = false } }
        do {
            for _ in 0..<20 {
                guard controlGeneration == stamp, self.session?.id == id, ownerLease == lease, live, expanded else { throw CancellationError() }
                let result: CodexJSON
                if let api {
                    result = try await api.call("integration/browserControl", ["threadId":threadID,"sessionId":id,
                        "action":"take","lease":lease,"confirmed":true], allowWakeRetry:false)
                } else {
                    result = try await store.steelBrowserControl(sessionID:id, action:"take", ownerLease:lease)
                }
                guard controlGeneration == stamp, self.session?.id == id, ownerLease == lease, live, expanded else { throw CancellationError() }
                if let status = result["status"] as? String, ["ended","expired"].contains(status) {
                    terminateSession(status); return
                }
                applyControl(result)
                if result["busy"] as? Bool == true { try await Task.sleep(nanoseconds:500_000_000); continue }
                guard controller == "owner", let link = result["controlURL"] as? String,
                      let url = SteelManualBrowser.controlURL(link, sessionID:id) else { throw GatewayError("Browser control unavailable") }
                await manual.connect(to:url, preferredURL:result["pageURL"] as? String ?? "")
                guard controlGeneration == stamp, expanded, live, self.session?.id == id, ownerLease == lease else { return }
                if manual.connected {
                    controlError = false; unavailable = false; viewFailure = nil
                    viewer = nil; viewerRevision = UUID()
                    return
                }
                throw GatewayError("Browser control unavailable")
            }
            throw GatewayError("Browser is still busy")
        } catch {
            if controlGeneration == stamp, self.session?.id == id, live, expanded {
                controlError = true
                viewFailure = CatalogLanguage.text("Не удалось подключить управление Steel. Повторите попытку или верните управление.", "Could not connect Steel controls. Retry or return control.", "Не вдалося під'єднати керування Steel. Повторіть спробу або поверніть керування.")
                controlBusy = false
                await refreshControl()
            }
        }
    }

    @MainActor private func returnControl() async {
        guard live, let session, attemptedTakeover, !controlBusy, !manual.changingTab, manual.dialog == nil else { return }
        let id = session.id, lease = ownerLease
        controlBusy = true; keyboardVisible = false
        let stamp = UUID(); controlGeneration = stamp
        defer { if controlGeneration == stamp { controlBusy = false } }
        let released = await manual.finish()
        guard controlGeneration == stamp, live, self.session?.id == id, ownerLease == lease else { return }
        guard released else {
            controlError = true
            viewFailure = CatalogLanguage.text("Не удалось отпустить кнопку. Переподключите управление перед возвратом агенту.", "Mouse release unconfirmed. Reconnect controls before returning to the agent.", "Не вдалося відпустити кнопку. Перепідключіть керування перед поверненням агенту.")
            return
        }
        do {
            let result: CodexJSON
            if let api {
                result = try await api.call("integration/browserControl", ["threadId":threadID,"sessionId":id,
                    "action":"return","lease":lease,"confirmed":true], allowWakeRetry:false)
            } else {
                result = try await store.steelBrowserControl(sessionID:id, action:"return", ownerLease:lease)
            }
            guard controlGeneration == stamp, live, self.session?.id == id, ownerLease == lease,
                  result["controller"] as? String == "agent" else { return }
            controller = "agent"; handoffReason = ""; attemptedTakeover = false; controlError = false
            SteelOwnerLeaseRegistry.clear(id)
            await show(fullScreen:true)
        } catch { if controlGeneration == stamp { controlError = true } }
    }

    @MainActor private func show(fullScreen: Bool) async {
        guard !loading, live, let session else { return }
        let generation = UUID(), controlStamp = controlGeneration
        requestGeneration = generation
        loading = true
        defer { if requestGeneration == generation { loading = false } }
        unavailable = false
        viewFailure = nil
        viewer = nil
        viewerRevision = UUID()
        if fullScreen { expanded = true }
        do {
            let url: URL
            if let api {
                let data = try await api.call("integration/browserView", ["threadId": threadID, "sessionId": session.id])
                guard requestGeneration == generation, self.session?.id == session.id, live else { return }
                if let returned = SteelBrowserSession(data), returned.status != "live" {
                    terminateSession(returned.status); return
                }
                if controlGeneration == controlStamp && !controlBusy { applyControl(data) }
                guard data["status"] as? String == "live", let value = data["debugUrl"] as? String,
                      let checked = SteelBrowserSession.viewerURL(value, id: session.id) else {
                    viewFailure = CatalogLanguage.text("Steel не вернул ссылку просмотра.", "Steel did not return a viewer link.", "Steel не повернув посилання перегляду.")
                    unavailable = true; return
                }
                url = checked
            } else {
                let data = try await store.steelBrowserControlState(sessionID: session.id)
                guard requestGeneration == generation, self.session?.id == session.id, live else { return }
                if let status = data["status"] as? String, ["ended","expired"].contains(status) {
                    terminateSession(status); return
                }
                if controlGeneration == controlStamp && !controlBusy { applyControl(data) }
                guard let value = data["debugUrl"] as? String, let checked = SteelBrowserSession.viewerURL(value, id:session.id) else {
                    viewFailure = CatalogLanguage.text("Steel не вернул ссылку просмотра.", "Steel did not return a viewer link.", "Steel не повернув посилання перегляду.")
                    unavailable = true; return
                }
                url = checked
            }
            guard requestGeneration == generation, self.session?.id == session.id, live,
                  controlGeneration == controlStamp, !manual.connected else { return }
            viewer = url
            viewerRevision = UUID()
        } catch {
            if requestGeneration == generation {
                viewFailure = api == nil
                    ? CatalogLanguage.text("Не удалось прочитать запись сессии OpenCode. Проверьте подключение или обновите браузер в интеграциях.", "Could not read the OpenCode session record. Check the connection or update the browser integration.", "Не вдалося прочитати запис сесії OpenCode. Перевірте підключення або оновіть браузер в інтеграціях.")
                    : CatalogLanguage.text("Не удалось получить ссылку с сервера.", "Could not obtain the viewer link from the server.", "Не вдалося отримати посилання із сервера.")
                unavailable = true
            }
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
            terminateSession("ended")
        } catch { if requestGeneration == generation { unavailable = true } }
    }
}

// Keep the existing browser material, contrast ink and size; animate the
// entire pill only during a native Button press, not during keyboard/scroll.
private struct SteelControlPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        let label = configuration.label
            .accentActionForeground(minimumContrast: 4.5)
            .padding(.horizontal, 12)
            .contentShape(Capsule())
        if #available(iOS 26.0, *), enabled, !reduceMotion, !reduceTransparency {
            label.glassEffect(.regular.interactive(), in: Capsule())
                .background(.regularMaterial, in: Capsule())
        } else {
            label.background(.regularMaterial, in: Capsule())
                .opacity(pressed ? 0.88 : 1)
                .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
                .animation(reduceMotion || !enabled ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: configuration.isPressed)
        }
    }
}

private struct SteelLiveView: UIViewRepresentable {
    let url: URL
    let id: String
    let onFailure: (String) -> Void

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
        let onFailure: (String) -> Void
        init(id: String, onFailure: @escaping (String) -> Void) { self.id = id; self.onFailure = onFailure }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { onFailure(CatalogLanguage.text("Ошибка загрузки окна Steel", "Steel viewer failed to load", "Помилка завантаження вікна Steel") + " (\((error as NSError).code))") }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { onFailure(CatalogLanguage.text("Ошибка загрузки окна Steel", "Steel viewer failed to load", "Помилка завантаження вікна Steel") + " (\((error as NSError).code))") }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            onFailure(CatalogLanguage.text("Окно браузера остановлено системой.", "Browser window stopped by the system.", "Вікно браузера зупинено системою."))
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if navigationResponse.isForMainFrame, let response = navigationResponse.response as? HTTPURLResponse,
               !(200..<400).contains(response.statusCode) {
                onFailure("Steel HTTP \(response.statusCode)")
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard navigationAction.targetFrame?.isMainFrame == true else {
                decisionHandler(navigationAction.targetFrame == nil ? .cancel : .allow)
                return
            }
            let value = navigationAction.request.url?.absoluteString ?? ""
            guard SteelBrowserSession.viewerURL(value, id: id) != nil else {
                onFailure(CatalogLanguage.text("Заблокирован недопустимый адрес окна Steel.", "An invalid Steel viewer address was blocked.", "Заблоковано неприпустиму адресу вікна Steel."))
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
