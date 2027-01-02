import SwiftUI
import WebKit

struct SteelBrowserSession: Equatable, Identifiable {
    let id: String
    let status: String
    let expiresAt: Double
    let createdAt: Double
    let controller: String
    let handoffReason: String
    let buttonLabel: String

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
        self.buttonLabel = Self.cleanButtonLabel(data["buttonLabel"] as? String)
    }

    static func cleanButtonLabel(_ value: String?) -> String {
        guard let value else { return "" }
        let cleaned = value.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined()
        return String(cleaned.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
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
                                   "handoffReason": fields["handoffReason"]?.stringValue ?? "",
                                   "buttonLabel": fields["buttonLabel"]?.stringValue ?? ""]) {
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewer: URL?
    @State private var previewURL: URL?
    @State private var buttonLabel = ""
    @State private var previewFailed = false
    @State private var cardVisible = false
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
    @StateObject private var visibleFrameSource = SteelVisibleFrameSource()
    @State private var frozenPage: SteelFrozenPage?

    private var session: SteelBrowserSession? { activity.session }
    private var live: Bool { session?.live == true && !stopped && !expired }
    private var status: ChatIntegrationStatus {
        if stopped || expired { return .complete }
        return activity.displayStatus
    }
    private var title: String { CatalogLanguage.text("Браузер Steel", "Steel browser", "Браузер Steel") }
    private var expiryKey: String { (session?.id ?? "") + ":" + String(session?.expiresAt ?? 0) }

    private func openBrowser() {
        guard live, !expanded, !loading else { return }
        // The card already obtained this exact read-only link through the
        // authenticated control-state call. Open immediately, without another
        // proxy round trip. Polling still verifies status/expiry, and Retry
        // obtains a fresh link if the cached player fails.
        if let previewURL, !previewFailed {
            unavailable = false; viewFailure = nil
            viewer = previewURL; viewerRevision = UUID(); expanded = true
        } else {
            Task { await show(fullScreen: true) }
        }
    }

    private var cardContents: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChatIntegrationHeader(title: title, symbol: "safari", status: status)
            if live {
                if controller == "requested" {
                    Label(CatalogLanguage.text("Агент просит вмешаться", "Agent requests your help", "Агент просить втрутитися"), systemImage: "hand.raised.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.accent)
                    if !handoffReason.isEmpty {
                        Text(verbatim: handoffReason).font(.footnote).foregroundStyle(.secondary)
                    }
                } else if controller == "owner" {
                    Text(verbatim: CatalogLanguage.text("Управление у пользователя", "User has control", "Керує користувач"))
                        .font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.accent)
                }
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(0.045))
                    if let previewURL, let session, cardVisible, !expanded, scenePhase == .active, !previewFailed {
                        // The existing read-only viewer, on this card only.
                        // No new browser, controller lease or screenshot upload.
                        SteelLiveView(url: previewURL, id: session.id, onFailure: { _ in
                            guard self.previewURL == previewURL else { return }
                            previewFailed = true
                        })
                        .id(previewURL)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    } else {
                        Image(systemName: "safari").font(.largeTitle.weight(.light))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold)).accentActionForeground().padding(9)
                        .background(.ultraThinMaterial, in: Circle()).padding(8)
                }
                .frame(height: 156)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
                if loading { ProgressView().controlSize(.small) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if live {
                Button(action: openBrowser) { cardContents }
                    .buttonStyle(.plain)
                    .disabled(loading)
                    .accessibilityLabel(title)
                    .accessibilityHint(CatalogLanguage.text("Открыть браузер", "Open browser", "Відкрити браузер"))
                if !buttonLabel.isEmpty {
                    // Agent-chosen text is plain text, never a command or link.
                    // This is intentionally the exact same action as the card.
                    Button(action: openBrowser) {
                        Text(verbatim: buttonLabel)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(loading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .accessibilityHint(CatalogLanguage.text("Открыть браузер", "Open browser", "Відкрити браузер"))
                }
            } else {
                cardContents
            }
        }
        .chatIntegrationSurface()
        .modifier(SteelCardVisibility(visible: $cardVisible))
        .fullScreenCover(isPresented: $expanded, onDismiss: {
            frozenPage = nil; keyboardVisible = false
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
            controller = session.controller; handoffReason = session.handoffReason; buttonLabel = session.buttonLabel
            if let lease = SteelOwnerLeaseRegistry.lease(for:session.id) {
                ownerLease = lease; attemptedTakeover = true
            }
        }
        .task(id: expiryKey + ":poll:" + String(cardVisible || expanded) + ":" + String(scenePhase == .active)) {
            // LazyVStack may retain rows long after they scroll out of sight.
            // Neither their video decoder nor signed status loop should keep
            // competing with the active chat or browser on those rows.
            guard live, (cardVisible || expanded), scenePhase == .active else { return }
            while !Task.isCancelled && live {
                await refreshControl()
                // Passive cards need not make signed status calls as often as
                // a requested handoff or a currently controlled browser.
                let delay: UInt64 = (controller == "owner" || controller == "requested") ? 1_700_000_000 : 5_000_000_000
                do { try await Task.sleep(nanoseconds: delay) } catch { return }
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
            viewer = nil; viewerRevision = UUID(); previewURL = nil; previewFailed = false
            buttonLabel = session?.buttonLabel ?? ""
            frozenPage = nil; expanded = false
            manual.disconnect()
            controller = session?.controller ?? "agent"
            handoffReason = session?.handoffReason ?? ""
            ownerLease = UUID().uuidString.lowercased()
            attemptedTakeover = false; controlError = false; controlBusy = false; controlAvailable = false; openCodeControlSupported = nil
        }
        .onChange(of: session?.controller) { value in
            if let value, !controlBusy, !attemptedTakeover { controller = value; handoffReason = session?.handoffReason ?? "" }
        }
        .onChange(of: session?.buttonLabel) { value in
            if let value { buttonLabel = value }
        }
        .onChange(of: session?.status) { value in
            if let value, value != "live" { terminateSession(value) }
        }
        .onDisappear {
            if !expanded {
                frozenPage = nil
                viewer = nil; viewerRevision = UUID(); requestGeneration = UUID(); controlGeneration = UUID(); loading = false; controlBusy = false
                Task { _ = await manual.finish() }
            }
        }
    }

    private var ownerMode: Bool { controller == "owner" }
    private var chromeAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.2) }

    private func freezeVisiblePage() {
        guard live, ownerMode, attemptedTakeover, manual.connected, manual.inputReady,
              !manual.changingTab, !controlBusy, manual.dialog == nil,
              let snapshot = visibleFrameSource.freeze() else { return }
        keyboardVisible = false
        // Freeze the frame already displayed on this phone. The capture is
        // independent of the remote clipboard and never transmitted.
        frozenPage = snapshot
    }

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
                .animation(chromeAnimation, value: controller)
                Spacer(minLength: 0)
                circleButton("chevron.down", label: CatalogLanguage.text("Свернуть", "Collapse", "Згорнути")) { expanded = false }
            }.padding(.horizontal, 14).padding(.vertical, 10)
            Group {
                if ownerMode && manual.connected {
                    manualChrome.disabled(controlBusy || manual.changingTab || manual.dialog != nil)
                        .disabled(frozenPage != nil)
                        .transition(.opacity)
                }
            }.animation(chromeAnimation, value: ownerMode && manual.connected)
            ZStack {
                // Let the adaptive app surface fill any unused viewport area.
                // The website itself retains its exact aspect and touch frame.
                Color.clear
                if live, ownerMode, let image = manual.image, manual.connected {
                    SteelManualSurface(image: image, viewport: manual.viewport, browser: manual, visibleFrameSource: visibleFrameSource)
                        .allowsHitTesting(!controlBusy && manual.inputReady && frozenPage == nil)
                        .accessibilityHidden(frozenPage != nil)
                } else if live, let viewer, let session, !(ownerMode && attemptedTakeover && controlBusy) {
                    SteelLiveView(url: viewer, id: session.id, onFailure: { [viewerRevision] reason in
                            guard self.viewerRevision == viewerRevision else { return }
                            viewFailure = reason; unavailable = true
                        })
                        .id(viewerRevision).allowsHitTesting(false)
                }
                Group {
                    if live && ownerMode && attemptedTakeover && (!manual.connected || manual.image == nil) && !controlError && !manual.failed {
                        VStack(spacing: 9) {
                            ProgressView().tint(AppTheme.accent)
                            Text(verbatim: CatalogLanguage.text("Подключаем управление…", "Connecting controls…", "Підключаємо керування…")).font(.footnote)
                        }.foregroundStyle(AppTheme.primaryInk).padding(15).background(SteelPanelBackground(cornerRadius: 15))
                            .transition(.opacity)
                    } else if live && ownerMode && manual.connected && !manual.inputReady && !manual.failed {
                        VStack(spacing: 9) {
                            ProgressView().tint(AppTheme.accent)
                            Text(verbatim: CatalogLanguage.text("Проверяем размер браузера…", "Checking browser viewport…", "Перевіряємо розмір браузера…")).font(.footnote)
                        }.foregroundStyle(AppTheme.primaryInk).padding(15).background(SteelPanelBackground(cornerRadius: 15))
                            .transition(.opacity)
                    } else if loading || controlBusy {
                        ProgressView().tint(AppTheme.accent).padding(18)
                            .background(SteelPanelBackground(cornerRadius: 14))
                            .transition(.opacity)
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
                        }.foregroundStyle(AppTheme.primaryInk).multilineTextAlignment(.center)
                            .padding(24).background(SteelPanelBackground(cornerRadius: 18)).padding(16)
                            .transition(.opacity)
                    }
                }
                .animation(chromeAnimation, value: loading)
                .animation(chromeAnimation, value: controlBusy)
                .animation(chromeAnimation, value: manual.connected)
                .animation(chromeAnimation, value: manual.inputReady)
                .animation(chromeAnimation, value: unavailable || controlError || manual.failed || !live)
                Group {
                    if ownerMode, let dialog = manual.dialog {
                        VStack(spacing: 10) {
                            Text(verbatim: dialog).font(.subheadline).lineLimit(8)
                            HStack {
                                Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати")) { manual.answerDialog(accept:false) }
                                Button("OK") { manual.answerDialog(accept:true) }
                            }.buttonStyle(.borderedProminent).disabled(controlBusy)
                        }.padding(18).background(SteelPanelBackground(cornerRadius: 16))
                            .transition(.opacity)
                    }
                    if live && controller == "requested" && !handoffReason.isEmpty {
                        VStack {
                            Text(verbatim: handoffReason).font(.subheadline.weight(.medium))
                                .padding(12).frame(maxWidth: .infinity)
                                .background(SteelPanelBackground(cornerRadius: 14))
                            Spacer()
                        }.padding(12).transition(.opacity)
                    }
                }
                .animation(chromeAnimation, value: manual.dialog)
                .animation(chromeAnimation, value: controller)
                if let frozenPage {
                    SteelFrozenTextOverlay(page: frozenPage) { self.frozenPage = nil }
                        .id(frozenPage.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .zIndex(1)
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
                        HStack(spacing: 2) {
                            Button { keyboardVisible.toggle() } label: {
                                Image(systemName: keyboardVisible ? "keyboard.chevron.compact.down" : "keyboard")
                                    .font(.title3.weight(.semibold))
                                    .scaleEffect(keyboardVisible && !reduceMotion ? 1.04 : 1)
                                    .animation(chromeAnimation, value: keyboardVisible)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                                .accessibilityLabel(CatalogLanguage.text("Клавиатура", "Keyboard", "Клавіатура"))
                            Button { freezeVisiblePage() } label: {
                                Image(systemName: "text.viewfinder").font(.title3.weight(.semibold))
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                                .disabled(!manual.inputReady || manual.changingTab || manual.dialog != nil)
                                .accessibilityLabel(CatalogLanguage.text("Скопировать текст с экрана", "Copy text from screen", "Скопіювати текст з екрана"))
                            Button { manual.paste() } label: {
                                Image(systemName: "clipboard").font(.title3.weight(.semibold))
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                                .accessibilityLabel(CatalogLanguage.text("Вставить", "Paste", "Вставити"))
                        }.buttonStyle(.plain).accentActionForeground().padding(.horizontal, 6).frame(minHeight:50)
                            .background(GlassPillBackground()).disabled(!manual.connected || manual.image == nil || controlBusy)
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
                    .disabled(frozenPage != nil)
                    .accessibilityHidden(frozenPage != nil)
                    .animation(chromeAnimation, value: ownerMode && attemptedTakeover)
                SteelRemoteKeyboard(visible: $keyboardVisible, browser: manual).frame(width: 1, height: 1)
            }
        }
        .background { AppBackdrop().ignoresSafeArea() }
        .tint(AppTheme.accent)
        .onChange(of: controller) { _ in frozenPage = nil }
        .onChange(of: manual.activeTab) { _ in frozenPage = nil }
        .onChange(of: manual.changingTab) { if $0 { frozenPage = nil } }
        .onChange(of: manual.connected) { if !$0 { frozenPage = nil } }
        .onChange(of: manual.dialog) { if $0 != nil { frozenPage = nil } }
        .onChange(of: live) { if !$0 { frozenPage = nil } }
        .onChange(of: scenePhase) { if $0 != .active { frozenPage = nil; keyboardVisible = false } }
        .onDisappear { frozenPage = nil }
        .alert(CatalogLanguage.text("Адрес", "Address", "Адреса"), isPresented: $addressPrompt) {
            TextField("https://", text: $addressDraft).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(CatalogLanguage.text("Перейти", "Go", "Перейти")) { manual.navigate(addressDraft) }
            Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        }
        .onAppear { if ownerMode && attemptedTakeover { Task { await takeControl() } } }
    }

    private func circleButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.headline).accentActionForeground().frame(width: 44, height: 44)
            .modifier(InteractiveGlassPillSurface()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    private var manualChrome: some View {
        HStack(spacing: 8) {
            circleButton("arrow.left", label: CatalogLanguage.text("Назад", "Back", "Назад")) { manual.back() }
            circleButton("arrow.clockwise", label: CatalogLanguage.text("Перезагрузить страницу", "Reload page", "Перезавантажити сторінку")) { manual.reload() }
            Button {
                keyboardVisible = false; addressDraft = manual.activeURL; addressPrompt = true
            } label: {
                Text(verbatim: manual.activeURL.isEmpty ? "about:blank" : manual.activeURL)
                    .lineLimit(1).truncationMode(.middle).font(.caption)
                    .foregroundStyle(AppTheme.primaryInk)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 12)
                    .modifier(InteractiveGlassPillSurface())
            }
            browserTabMenu
        }.buttonStyle(.plain).font(.subheadline.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var browserTabMenu: some View {
        let id = session?.id
        let lease = ownerLease
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        for tab in manual.tabs {
            tree.item("browser.tab." + tab.id, tab.title.isEmpty ? tab.url : tab.title, checked: manual.activeTab == tab.id) {
                guard manual.tabs.contains(where: { $0.id == tab.id }) else { return }
                Task { await manual.switchTab(tab.id) }
            }
        }
        tree.item("browser.newtab", CatalogLanguage.text("Новая вкладка", "New tab", "Нова вкладка"), symbol: "plus") {
            Task { await manual.newTab() }
        }
        return PersistentNativeMenu(scope: (id ?? "") + "|" + lease, tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && session?.id == id && ownerLease == lease && live && ownerMode && manual.connected && !controlBusy
        }, accessibilityTitle: CatalogLanguage.text("Вкладки", "Tabs", "Вкладки"), enabled: live && ownerMode && manual.connected && !controlBusy) {
            Image(systemName: "square.on.square").accentActionForeground()
                .frame(width: 44, height: 44)
                .background(GlassPillBackground())
        }
    }

    @MainActor private func terminateSession(_ status: String) {
        if status == "expired" { expired = true } else { stopped = true }
        if let id = session?.id { SteelOwnerLeaseRegistry.clear(id) }
        requestGeneration = UUID(); controlGeneration = UUID(); viewerRevision = UUID()
        controlBusy = false; loading = false; keyboardVisible = false
        controlAvailable = false; attemptedTakeover = false
        viewer = nil; previewURL = nil; previewFailed = false; buttonLabel = ""; manual.disconnect()
    }

    @MainActor private func applyControl(_ result: CodexJSON) {
        if let mode = result["controller"] as? String, controller != mode { controller = mode }
        if let reason = result["handoffReason"] as? String, handoffReason != reason { handoffReason = reason }
        if let label = result["buttonLabel"] as? String {
            let cleaned = SteelBrowserSession.cleanButtonLabel(label)
            if buttonLabel != cleaned { buttonLabel = cleaned }
        }
        if let available = result["canControl"] as? Bool, controlAvailable != available { controlAvailable = available }
        if api == nil, result["status"] as? String == "live" {
            let supported = result["controlProtocol"] as? Int == 1
            if openCodeControlSupported != supported { openCodeControlSupported = supported }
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
            guard !Task.isCancelled, self.session?.id == id, requestGeneration == generation, controlGeneration == controlStamp,
                  live, !controlBusy else { return }
            if let status = result["status"] as? String, ["ended","expired"].contains(status) {
                terminateSession(status); return
            }
            applyControl(result)
            if let link = result["debugUrl"] as? String,
               let checked = SteelBrowserSession.viewerURL(link, id: id), checked != previewURL {
                previewURL = checked; previewFailed = false
            }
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
                await manual.connect(to:url, sessionID:id, preferredTargetID:result["targetID"] as? String, preferredURL:result["pageURL"] as? String ?? "")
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
        let returnedTarget = manual.controlTargetHint
        let returnedURL = manual.controlPageHint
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
                    "action":"return","lease":lease,"confirmed":true,
                    "targetID":returnedTarget ?? "", "pageURL":returnedURL], allowWakeRetry:false)
            } else {
                result = try await store.steelBrowserControl(sessionID:id, action:"return", ownerLease:lease,
                        targetID:returnedTarget, pageURL:returnedURL)
            }
            guard controlGeneration == stamp, live, self.session?.id == id, ownerLease == lease,
                  result["controller"] as? String == "agent" else { return }
            controller = "agent"; handoffReason = ""; attemptedTakeover = false; controlError = false
            SteelOwnerLeaseRegistry.clear(id)
            manual.clearSelection()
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
            previewURL = url; previewFailed = false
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


}

/// True viewport visibility on iOS 18+; earlier OS versions use the existing
/// lazy row lifecycle. No geometry preferences or per-scroll layout callbacks.
private struct SteelCardVisibility: ViewModifier {
    @Binding var visible: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollVisibilityChange(threshold: 0.05) { isVisible in
                if visible != isVisible { visible = isVisible }
            }.onDisappear { visible = false }
        } else {
            content.onAppear { visible = true }.onDisappear { visible = false }
        }
    }
}

// Keep the existing browser material, contrast ink and size; animate the
// entire pill only during a native Button press, not during keyboard/scroll.
/// Status overlays can sit on a moving website frame; use a static adaptive
/// surface instead of re-sampling the browser image with material every frame.
private struct SteelPanelBackground: View {
    let cornerRadius: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(Color(uiColor: .secondarySystemBackground))
            .overlay(shape.strokeBorder(AppTheme.glassStroke, lineWidth: 0.6))
    }
}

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
        } else {
            label.background(GlassPillBackground())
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
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.underPageBackgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.navigationDelegate = nil
        web.stopLoading()
        // stopLoading alone does not terminate a JavaScript/video session in
        // the already loaded document. Navigate locally before releasing it.
        web.loadHTMLString("", baseURL: nil)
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
